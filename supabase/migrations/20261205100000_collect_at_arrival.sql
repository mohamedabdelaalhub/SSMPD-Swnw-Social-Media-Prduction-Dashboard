-- «التحصيل عند الوصول» + «تحصيل الفرق» (owner 2026-12-04: «محتاج أن التحصيل يكون عند وصول المريض و يفتح تحصيل تانى لما المريض
-- ينهى الإجراء عشان لو عمل خدمة تانى فى العيادة»; mockup docs/ui-references/mockups/collect-at-arrival.html; answers (أ) «لا خلاص خليه
-- يكتب السبب اجباري» · (ب) «خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ» · (ج) إيصال واحد مجمّع · (د) الأسباب مناسبة). راجعت قرارات المالك.
-- Builds on 20261204090000 (prepaid credit is used by itself at «تنفيذ»), so money taken at arrival is patient credit (2150) through the
-- normal «تسجيل تحصيل» (collect with no invoice) and nothing is executed early. Nothing here moves money.
--   * clinic_reception.visit_to_collect(visit): what is still to collect on a visit = the patient share of its not-executed services
--     (price × qty × (1 − discount) × (1 − contract coverage); package lines 0) + what is still due on its invoices − the patient's
--     free credit (credit_free). Never below 0.
--   * clinic_reception.arrival_pay_later: «هيدفع بعدين» with a MANDATORY reason (after_consult / insurance_pending / in_a_hurry /
--     other + text), one per visit, who + when.
--   * public.clinic_reception_arrival(workspace, action, payload):
--       due       {visit_id | appointment_id}   lines + credit + amount to collect + the pay-later row     (reception «view»)
--       board     {appointment_ids: [...]}      per appointment: waiting / pay_later (+reason) / paid       (reception «view»)
--       pay_later {visit_id, reason_code, reason_text?}   reason mandatory; «other» needs text ≥ 3         (reception «execute» or «book»)
--   * ONE visit paper (owner: إيصال واحد مجمّع): public.clinic_reception_invoice_print (rename-wrap; previous body kept as
--     clinic_reception.invoice_print_before_arrival) also lists the money that reached the visit through the patient's CREDIT (the
--     arrival / «دفع مقدّم» collection — its allocation has no payment_id, so the old list skipped it): the patient's receipts with
--     credit from the visit's opening on, up to the credit used on the visit's invoices, each with its receipt no + «دفعة عند الوصول
--     (مدفوع مقدّم)»; credit older than the visit shows as one «من رصيد سابق» line. Payments stay separate records in their own shifts.
-- Rollback: supabase/rollbacks/20261205100000_collect_at_arrival.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null or to_regclass('clinic_reception.order_quotes') is null then
    raise exception 'طبّق 20261204090000 (الدفع قبل أو بعد الخدمة) الأول'; end if;
  if to_regclass('clinic_reception.arrival_pay_later') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the patient share of one not-executed order (before its invoice exists)
create function clinic_reception.order_patient_estimate(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when o.status <> 'ordered' or o.entitlement_id is not null then 0
              else round(o.price * o.quantity * (1 - coalesce(o.discount, 0) / 100)
                         * (1 - coalesce((select (q.snapshot->>'coverage')::numeric from clinic_reception.order_quotes q where q.order_id = o.id), 0) / 100), 2) end
    from clinic_reception.orders o where o.id = p_order
$$;
revoke all on function clinic_reception.order_patient_estimate(uuid) from public, anon, authenticated;

create function clinic_reception.visit_to_collect(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(
      coalesce((select sum(clinic_reception.order_patient_estimate(o.id)) from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'), 0)
    + coalesce((select sum(greatest(clinic_reception.due(i.id), 0)) from clinic_reception.invoices i where i.visit_id = v.id), 0)
    - clinic_reception.credit_free(v.workspace_id, v.patient_id), 2))
    from clinic_reception.visits v where v.id = p_visit
$$;
revoke all on function clinic_reception.visit_to_collect(uuid) from public, anon, authenticated;

create table clinic_reception.arrival_pay_later(
  visit_id uuid primary key references clinic_reception.visits(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  reason_code text not null check (reason_code in ('after_consult', 'insurance_pending', 'in_a_hurry', 'other')),
  reason_text text check (reason_text is null or length(reason_text) <= 300),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  check (reason_code <> 'other' or length(btrim(coalesce(reason_text, ''))) >= 3)
);
alter table clinic_reception.arrival_pay_later enable row level security;
revoke all on clinic_reception.arrival_pay_later from public, anon, authenticated;

create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; vis clinic_reception.visits%rowtype; rc text; rt text; ids uuid[];
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action in ('due', 'board') then me := clinic_reception.access(p_workspace, 'view');
  elsif p_action = 'pay_later' then me := clinic_reception.follow_up_can_change(p_workspace);
  else raise exception 'إجراء غير معروف'; end if;

  if p_action = 'board' then
    begin
      select array_agg(x::uuid) into ids from jsonb_array_elements_text(coalesce(p_payload->'appointment_ids', '[]'::jsonb)) x;
    exception when others then ids := null; end;
    if ids is null then return jsonb_build_object('rows', '[]'::jsonb); end if;
    return jsonb_build_object('rows', coalesce((
      select jsonb_agg(jsonb_build_object('appointment_id', v.appointment_id, 'visit_id', v.id, 'to_collect', t.amount,
               'state', case when t.amount <= 0 then 'paid' when p.visit_id is not null then 'pay_later' else 'waiting' end,
               'reason_code', p.reason_code, 'reason_text', p.reason_text))
        from clinic_reception.visits v
        cross join lateral (select clinic_reception.visit_to_collect(v.id) amount) t
        left join clinic_reception.arrival_pay_later p on p.visit_id = v.id
       where v.workspace_id = p_workspace and v.appointment_id = any(ids[1:300]) and v.status = 'open'), '[]'::jsonb));
  end if;

  if nullif(p_payload->>'visit_id', '') is not null then
    select * into vis from clinic_reception.visits where id = (p_payload->>'visit_id')::uuid and workspace_id = p_workspace;
  else
    select * into vis from clinic_reception.visits where appointment_id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace;
  end if;

  if p_action = 'due' then
    if vis.id is null then return jsonb_build_object('visit_id', null, 'to_collect', 0); end if;
    return jsonb_build_object('visit_id', vis.id, 'appointment_id', vis.appointment_id, 'patient_id', vis.patient_id, 'visit_no', vis.visit_no,
      'visit_status', vis.status, 'patient_name', (select name from clinic_reception.patients where id = vis.patient_id),
      'file_no', (select file_no from clinic_reception.patients where id = vis.patient_id),
      'lines', coalesce((select jsonb_agg(jsonb_build_object('order_id', o.id, 'name', coalesce(o.snapshot->>'name', s.name), 'status', o.status,
                 'gross', round(o.price * o.quantity, 2), 'discount', o.discount,
                 'patient', case when o.status = 'ordered' then clinic_reception.order_patient_estimate(o.id)
                                 else coalesce((select i.amount - i.payer_amount from clinic_reception.invoices i where i.order_id = o.id), 0) end,
                 'covered', o.entitlement_id is not null or exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id))
               order by o.created_at)
          from clinic_reception.orders o left join clinic_reception.services s on s.id = o.service_id
         where o.visit_id = vis.id and o.status <> 'cancelled'), '[]'::jsonb),
      'paid', coalesce((select sum(a.amount) from clinic_reception.allocations a join clinic_reception.invoices i on i.id = a.invoice_id where i.visit_id = vis.id), 0),
      'credit', clinic_reception.credit_free(p_workspace, vis.patient_id),
      'to_collect', clinic_reception.visit_to_collect(vis.id),
      'invoice_ids', coalesce((select jsonb_agg(i.id order by i.created_at, i.id) from clinic_reception.invoices i
                                where i.visit_id = vis.id and clinic_reception.due(i.id) > 0 and i.package_id is null), '[]'::jsonb),
      'pay_later', (select jsonb_build_object('reason_code', p.reason_code, 'reason_text', p.reason_text, 'created_at', p.created_at)
                      from clinic_reception.arrival_pay_later p where p.visit_id = vis.id));
  end if;

  -- pay_later
  if vis.id is null then raise exception 'الزيارة غير موجودة'; end if;
  rc := nullif(p_payload->>'reason_code', '');
  rt := left(nullif(btrim(p_payload->>'reason_text'), ''), 300);
  if rc is null or rc not in ('after_consult', 'insurance_pending', 'in_a_hurry', 'other') then raise exception 'اختار سبب «هيدفع بعدين»'; end if;
  if rc = 'other' and length(coalesce(rt, '')) < 3 then raise exception 'اكتب السبب'; end if;
  insert into clinic_reception.arrival_pay_later(visit_id, workspace_id, reason_code, reason_text, created_by)
    values (vis.id, p_workspace, rc, rt, me)
    on conflict (visit_id) do update set reason_code = excluded.reason_code, reason_text = excluded.reason_text,
      created_by = excluded.created_by, created_at = now();
  return jsonb_build_object('visit_id', vis.id, 'ok', true);
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
-- ONE visit paper: add the credit-funded money (arrival / prepaid) to the payments list (only where the visit print exists)
do $wrap$ begin
  if to_regprocedure('public.clinic_reception_invoice_print(uuid,uuid)') is null then return; end if;
  alter function public.clinic_reception_invoice_print(uuid, uuid) rename to invoice_print_before_arrival;
  alter function public.invoice_print_before_arrival(uuid, uuid) set schema clinic_reception;
  execute $sql$
create function public.clinic_reception_invoice_print(p_workspace uuid, p_visit uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; vis clinic_reception.visits%rowtype; used numeric; left_ numeric; add jsonb := '[]'::jsonb; y record; amt numeric;
begin
  r := clinic_reception.invoice_print_before_arrival(p_workspace, p_visit);   -- access check first
  select * into vis from clinic_reception.visits where id = p_visit and workspace_id = p_workspace;
  if vis.id is null or jsonb_typeof(r) <> 'object' then return r; end if;
  select coalesce(sum(a.amount), 0) into used from clinic_reception.allocations a join clinic_reception.invoices i on i.id = a.invoice_id
   where i.visit_id = vis.id and a.source = 'credit';
  if used <= 0 then return r; end if;
  left_ := used;
  for y in select p.* from clinic_reception.payments p
            where p.workspace_id = p_workspace and p.patient_id = vis.patient_id and p.credit_amount > 0 and p.created_at >= vis.opened_at
            order by p.created_at, p.id loop
    exit when left_ <= 0;
    amt := least(y.credit_amount, left_); left_ := left_ - amt;
    add := add || jsonb_build_array(jsonb_build_object('receipt_no', y.receipt_no, 'method', y.method,
      'reference', case when y.method = 'cash' then null else trim(y.reference) end, 'amount', amt, 'at', y.created_at,
      'proof', y.proof_path is not null, 'kind', 'credit', 'note', 'دفعة عند الوصول (مدفوع مقدّم)'));
  end loop;
  if left_ > 0 then
    add := add || jsonb_build_array(jsonb_build_object('receipt_no', null, 'method', 'credit', 'reference', null, 'amount', left_,
      'at', vis.opened_at, 'proof', false, 'kind', 'credit', 'note', 'من رصيد سابق للمريض'));
  end if;
  return jsonb_set(r, '{payments}', coalesce((select jsonb_agg(x order by x->>'at') from jsonb_array_elements(coalesce(r->'payments', '[]'::jsonb) || add) x), '[]'::jsonb));
end $$
  $sql$;
  revoke all on function clinic_reception.invoice_print_before_arrival(uuid, uuid) from public, anon, authenticated;
  revoke all on function public.clinic_reception_invoice_print(uuid, uuid) from public, anon;
  grant execute on function public.clinic_reception_invoice_print(uuid, uuid) to authenticated;
end $wrap$;
commit;
