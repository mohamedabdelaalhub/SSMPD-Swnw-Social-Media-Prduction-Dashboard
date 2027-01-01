-- «خدمة اتعملت ولسه ما اتحصّلش منها حاجة»: the desk corrects it directly with a written reason (owner's rule of 2026-12-24, relayed by the
-- main chat: performed + collected + money back = a second person; not performed = no approval; performed and NOT collected = direct
-- correction, and the doctor's fee, the commission and the entity's claim move together with it).
-- Same button, same RPC: «إلغاء واسترداد» on the visit card (20261222110000). What changes:
--   context → quote.direct = true when this service can be cancelled at once; quote.payer_amount = what is reversed from the entity
--   submit  → such a service is cancelled now (written reason ≥ 5 letters) instead of filing a request for the financial manager;
--             everything else keeps its road: with money back → ONE approval, not performed → no approval, package session → approval.
-- Direct only when ALL of these hold (clinic_reception.void_direct_ok):
--   performed inside MY open reception shift · nothing collected on it, no credit note / void before · not a package session ·
--   the doctor was not paid for it yet · no approval case (letter that arrived later) on it ·
--   the entity's claim, if any, is still 'ready': not submitted, nothing paid or cut.
-- Posting (all with source_id = the service_void request, status approved, reviewed_by empty — nobody is named as an approver):
--   service_void_ar      4192 / 1122  the patient's share        service_void_payer   4192 / 1123  the entity's share (new)
--   service_void_doctor  2120 / 5111  the doctor's fee           referral + nurse fees follow through their existing triggers
--   the claim: contractual = amount, status 'settled', snapshot.voided = true → it leaves «ready to submit» with zero to collect
-- After the fact: a row in «للمراجعة النهاردة» (source 'cancel_refund', direct true) until somebody else presses «راجعت».
-- Every changed body is saved before and after in clinic_reception.void_direct_saved_defs.
-- Rollback: supabase/rollbacks/20261224160000_desk_void_unpaid.rollback.sql — Live dry-run: tests/desk-void-unpaid-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_reception.void_direct_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', 'public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)',
      'clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)', 'clinic_reception.correction_request_check()',
      'public.clinic_finance_cancel_refund_review(uuid,text)', 'public.clinic_review_inbox()', 'clinic_reception.due(uuid)',
      'clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
end $$;

create table clinic_reception.void_direct_saved_defs (sig text primary key, def text not null, new_def text not null);
alter table clinic_reception.void_direct_saved_defs enable row level security;
revoke all on clinic_reception.void_direct_saved_defs from public, anon, authenticated;
alter table clinic_reception.cancel_refunds add column direct boolean not null default false, add column payer_amount numeric(14,2) not null default 0;

create function clinic_reception.void_direct_ok(p_order uuid, p_shift uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare hit boolean := false; ok boolean;
begin
  select true into ok
    from clinic_reception.orders o
    join clinic_reception.invoices i on i.order_id = o.id and i.kind = 'service'
    join clinic_reception.shifts s on s.id = p_shift and s.workspace_id = o.workspace_id and s.status = 'open'
    left join clinic_reception.claims c on c.invoice_id = i.id
   where o.id = p_order and o.status = 'completed' and o.entitlement_id is null and i.amount > 0 and i.created_at >= s.opened_at
     and coalesce(i.credit_amount, 0) = 0
     and not exists (select 1 from clinic_reception.allocations a where a.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.requests r where r.workspace_id = o.workspace_id and r.subject_id = i.id
                       and r.kind in ('credit_note', 'service_void') and r.status in ('pending', 'approved'))
     and case when c.id is null then coalesce(i.payer_amount, 0) = 0
              else c.status = 'ready' and c.paid = 0 and c.contractual = 0 and c.allowance = 0 and c.amount = i.payer_amount
                   and not coalesce(c.snapshot ? 'after_service', false) end;
  if not coalesce(ok, false) then return false; end if;
  if to_regclass('clinic_reception.approval_cases') is not null then
    execute 'select exists (select 1 from clinic_reception.approval_cases a where a.order_id = $1)' into hit using p_order;
    if hit then return false; end if;
  end if;
  if to_regclass('clinic_finance.desk_payout_rx') is not null then
    execute 'select exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts d on d.id = x.payout_id
               join clinic_reception.invoices i on i.id = x.rx_invoice_id where i.order_id = $1 and d.status in (''pending'', ''approved''))' into hit using p_order;
    if hit then return false; end if;
  end if;
  return true;
end $$;
revoke all on function clinic_reception.void_direct_ok(uuid, uuid) from public, anon, authenticated;

-- the correction itself. Called only by the submit of «إلغاء واسترداد», after it wrote its own row.
create function clinic_reception.void_direct_apply(p_id uuid, p_actor uuid, p_shift uuid, p_label text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.cancel_refunds%rowtype; o clinic_reception.orders%rowtype; i clinic_reception.invoices%rowtype; cl clinic_reception.claims%rowtype;
  rq uuid; share numeric; fee numeric; dims jsonb;
begin
  select * into x from clinic_reception.cancel_refunds where id = p_id for update;
  if x.request_id is not null or x.amount <> 0 or cardinality(x.order_ids) <> 1 then raise exception 'العملية دي محتاجة اعتماد' using hint = 'not_allowed'; end if;
  select * into o from clinic_reception.orders where id = x.order_ids[1] and workspace_id = x.workspace_id for update;
  select * into i from clinic_reception.invoices where order_id = o.id and kind = 'service' for update;
  select * into cl from clinic_reception.claims where invoice_id = i.id for update;
  if not clinic_reception.void_direct_ok(o.id, p_shift) then
    raise exception 'الخدمة اتغيّرت من وقت ما فتحت الشاشة — راجعها تاني' using hint = 'amount_changed'; end if;
  share := i.amount - coalesce(i.payer_amount, 0);
  update clinic_reception.cancel_refunds set direct = true, payer_amount = coalesce(i.payer_amount, 0) where id = x.id;
  -- the row above is what lets clinic_reception.correction_request_check accept a claim / a zero share; the amount is set there, not here
  insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by)
  values (x.workspace_id, 'service_void', i.id, share, jsonb_build_object('kind', 'service_void', 'subject_id', i.id, 'cancel_refund', x.id, 'direct', true,
            'visit_id', x.visit_id, 'appointment_id', x.appointment_id), p_label, 'كارت الزيارة — خدمة اتعملت وما اتحصّلتش', 'approved', p_actor)
  returning id into rq;
  dims := jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id, 'order_id', o.id, 'request_id', rq);
  if share > 0 then
    perform clinic_reception.post(x.workspace_id, 'service_void_ar', rq, 'إلغاء خدمة مدخلة بالخطأ — غير محصل', '4192', '1122', share, dims);
    update clinic_reception.invoices set credit_amount = credit_amount + share where id = i.id;
  end if;
  if cl.id is not null then
    perform clinic_reception.post(x.workspace_id, 'service_void_payer', rq, 'إلغاء خدمة مدخلة بالخطأ — حصة الجهة', '4192', '1123', cl.amount,
      dims || jsonb_build_object('claim_id', cl.id, 'entity_id', cl.entity_id));
    update clinic_reception.claims set contractual = amount, status = 'settled',
           snapshot = snapshot || jsonb_build_object('voided', true, 'void_request', rq) where id = cl.id;
  end if;
  fee := coalesce(o.doctor_fee, 0);
  if fee > 0 then
    perform clinic_reception.post(x.workspace_id, 'service_void_doctor', rq, 'عكس أتعاب خدمة ملغاة', '2120', '5111', fee, dims || jsonb_build_object('provider_id', o.provider_id));
  end if;
  update clinic_reception.orders set status = 'cancelled' where id = o.id;
  update clinic_reception.cancel_refunds set status = 'done', request_id = rq, done_by = p_actor, done_at = now() where id = x.id;
  return rq;
end $$;
revoke all on function clinic_reception.void_direct_apply(uuid, uuid, uuid, text) from public, anon, authenticated;

-- in-place patches of the bodies as they are today: each anchor must be there exactly once, or nothing is applied
do $patch$
declare g record; d text; old text; k text[]; n int;
begin
  for g in select * from (values
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', array[
      array[$a$note text; blocked text;$a$, $b$note text; dok boolean; blocked text;$b$],
      array[$a$        if exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id) then st := 'blocked';$a$,
            $b$        dok := clinic_reception.void_direct_ok(o.id, rs.id);
        if not dok and exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id) then st := 'blocked';$b$],
      array[$a$elsif req <= 0 then st := 'blocked';$a$, $b$elsif req <= 0 and not dok then st := 'blocked';$b$],
      array[$a$      closes := n_done = 0 and v.status$a$,
            $b$      if n_done = 1 and amt > 0 and exists (select 1 from clinic_reception.claims c join clinic_reception.invoices z on z.id = c.invoice_id where z.order_id = p_orders[1]) then
        blocked := 'عليها مطالبة لجهة، وللمريض فلوس مدفوعة — كلّم الحسابات'; end if;
      closes := n_done = 0 and v.status$b$],
      array[$a$    q := jsonb_build_object('ok', blocked is null,$a$,
            $b$    q := jsonb_build_object('direct', blocked is null and n_done = 1 and n_free = 0 and amt = 0 and clinic_reception.void_direct_ok(p_orders[1], rs.id),
           'payer_amount', case when n_done = 1 then coalesce((select z.payer_amount from clinic_reception.invoices z where z.order_id = p_orders[1] and z.kind = 'service'), 0) else 0 end,
           'ok', blocked is null,$b$]]),
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)', array[
      array[$a$    amt := (q->>'amount')::numeric;$a$,
            $b$    amt := (q->>'amount')::numeric;
    if (q->>'direct')::boolean and length(coalesce(why, '')) < 5 then raise exception 'اكتب إيه الغلطة اللي بتصلّحها' using hint = 'reason'; end if;$b$],
      array[$a$    if x.performed then
$a$, $b$    if x.performed and (q->>'direct')::boolean then
      r := clinic_reception.void_direct_apply(x.id, me, (s->>'shift_id')::uuid, label);
    elsif x.performed then
$b$]]),
    ('clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)', array[
      array[$a$'performed', x.performed, 'settle', x.settle,$a$, $b$'performed', x.performed, 'direct', x.direct, 'settle', x.settle,$b$]]),
    ('clinic_reception.correction_request_check()', array[
      array[$a$  if exists(select 1 from clinic_reception.claims where invoice_id=i.id) then raise$a$,
            $b$  if not exists(select 1 from clinic_reception.cancel_refunds z where z.id::text=new.payload->>'cancel_refund' and z.direct and z.request_id is null and z.order_ids=array[o.id])
     and exists(select 1 from clinic_reception.claims where invoice_id=i.id) then raise$b$],
      array[$a$  if new.amount<=0 then raise exception 'الخدمة دي اتلغت$a$,
            $b$  if new.amount<=0 and not (new.amount=0 and exists(select 1 from clinic_reception.cancel_refunds z where z.id::text=new.payload->>'cancel_refund' and z.direct and z.request_id is null and z.order_ids=array[o.id]))
     then raise exception 'الخدمة دي اتلغت$b$]]),
    ('public.clinic_finance_cancel_refund_review(uuid,text)', array[
      array[$a$if not found or x.performed or x.settle in ('none', 'credit') then$a$, $b$if not found or ((x.performed or x.settle in ('none', 'credit')) and not x.direct) then$b$]])
    ) v(sig, edits)
  loop
    old := pg_get_functiondef(g.sig::regprocedure); d := old;
    for n in 1..array_length(g.edits, 1) loop
      k := array[g.edits[n][1], g.edits[n][2]];
      if (length(d) - length(replace(d, k[1], ''))) / length(k[1]) <> 1 then
        raise exception 'نقطة الربط % في % اتغيّرت (md5 %)', n, g.sig, md5(old); end if;
      d := replace(d, k[1], k[2]);
    end loop;
    execute d;
    insert into clinic_reception.void_direct_saved_defs(sig, def, new_def) values (g.sig, old, pg_get_functiondef(g.sig::regprocedure));
  end loop;
end $patch$;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_void_direct;
revoke all on function clinic_finance.review_inbox_before_void_direct() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- void_direct wrapper
declare r jsonb := clinic_finance.review_inbox_before_void_direct(); me uuid := public.my_admin_id(); y jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then return r; end if;
    select coalesce(jsonb_agg(jsonb_build_object('source', 'cancel_refund', 'kind', 'cancel_refund', 'direct', true, 'id', c.id, 'status', c.status,
             'amount', coalesce(q.amount, 0) + c.payer_amount, 'payer_amount', c.payer_amount, 'settle', c.settle, 'reason_code', c.reason_code, 'reason', c.reason_text,
             'over_cap', false, 'at', c.done_at, 'visit_id', c.visit_id, 'by', a.name, 'mine', me in (c.created_by, coalesce(c.done_by, c.created_by)),
             'late', (c.done_at at time zone 'Africa/Cairo')::date < today, 'actions', '["reviewed"]'::jsonb, 'note_required', false,
             'rpc', 'clinic_finance_cancel_refund_review', 'action', 'reviewed') order by c.done_at), '[]'::jsonb)
      into y from clinic_reception.cancel_refunds c join public.admins a on a.id = c.created_by left join clinic_reception.requests q on q.id = c.request_id
     where c.direct and c.status = 'done' and c.reviewed_at is null;
    if jsonb_array_length(y) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(y) e where not (e->>'mine')::boolean;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || y);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
