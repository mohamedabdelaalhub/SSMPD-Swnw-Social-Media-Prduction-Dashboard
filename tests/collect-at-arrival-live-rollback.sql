-- Live rollback test for 20261205100000_collect_at_arrival.sql («التحصيل عند الوصول» + «تحصيل الفرق»).
-- Run the WHOLE file as postgres, BEFORE the apply (20261204090000 must already be applied). ONE transaction, ends with ROLLBACK —
-- nothing is kept. Acts as Mazen (reception, admin f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) on the live workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3,
-- with his open, not handed-over clinic_finance shift (or one opened with clinic_booking_shift on a register created inside the txn).
-- Two walk-ins (same doctor + service as a recent cash visit). Rows: 0 fixture · 1 'due' after «وصل» = the booked service (P1)
-- · 2 'board' = waiting · 3 'pay_later' refused without a reason, saved with one (P2), board = pay_later · 4 «حصّل» at arrival =
-- collect with no invoice → credit in Mazen's shift, 'due' 0, board paid · 5 «تنفيذ» uses the credit (due 0, no new receipt, nothing
-- executed before) · 6 a service added inside the clinic, executed → 'due' = the difference only · 7 «تحصيل الفرق» (collect on the
-- invoice) → 'due' 0, both receipts listed by clinic_reception_invoice_print (one paper) · 8 rollback body · masa rows. Flags only.
do $$ begin
  if to_regclass('clinic_reception.arrival_pay_later') is not null then raise exception '20261205100000 already applied — dry-run is for before the apply'; end if;
  if to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null then raise exception 'apply 20261204090000 first'; end if;
end $$;

begin;
create temp table ca_live(n serial, step text, expected text, actual text, ok boolean);
create temp table ca_fx(sub uuid, me uuid, w uuid, sh uuid, prov uuid, svc uuid, src text, p1 uuid, p2 uuid, ap1 uuid, v1 uuid, ap2 uuid, v2 uuid, o1 uuid, o2 uuid, ref text);

-- >>> MIGRATION BODY: supabase/migrations/20261205100000_collect_at_arrival.sql (between its begin; / commit;) >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null or to_regclass('clinic_reception.order_quotes') is null then
    raise exception 'طبّق 20261204090000 (الدفع قبل أو بعد الخدمة) الأول'; end if;
  if to_regclass('clinic_reception.arrival_pay_later') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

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

-- <<< END MIGRATION BODY <<<

-- >>> BEGIN masa-auto-service-check (same text in tests/masa-auto-service-live-check.sql; CI: tests/masa-auto-service-guard.cjs) <<<
-- Re-runs the auto picker on the REAL Masa bookings of the last 7 days and compares the department of the picked service with
-- the doctor's own departments (home / provider_departments / scope row). Expected: 0 outside. Reads only.
create function pg_temp.masa_chk_member(p_provider uuid, p_department text, p_code text) returns boolean language sql stable as $f$
  select exists (select 1 from clinic_reception.providers p where p.id = p_provider and p.department = p_department)
      or exists (select 1 from clinic_reception.provider_departments d where d.provider_id = p_provider and d.department = p_department)
      or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = p_provider and sc.service_code = p_code)
$f$;
create temp table masa_chk as
  with pairs as (select e.provider_id, e.needed_service, count(*) n from clinic_reception.external_bookings e
                  where e.source = 'masa' and e.created_at >= now() - interval '7 days' and e.provider_id is not null group by 1, 2)
  select x.provider_id, x.needed_service, x.n, s.department svc_dept, s.code, s.name svc_name, s.is_home, s.placeholder
    from (select pr.provider_id, pr.needed_service, pr.n, clinic_reception.auto_time_service(p.workspace_id, pr.provider_id, pr.needed_service) svc
            from pairs pr join clinic_reception.providers p on p.id = pr.provider_id) x
    left join clinic_reception.services s on s.id = x.svc;
create temp table masa_chk_result(n serial, step text, expected text, actual text, ok boolean);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: Masa bookings of the last 7 days re-picked (once per doctor + Masa text)', '> 0 (info)',
       coalesce(sum(n), 0) || ' bookings / ' || count(*) || ' pairs (' || coalesce(sum(n) filter (where code is null), 0) || ' → wait for staff)', true from masa_chk;
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked service outside the doctor''s departments', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk where code is not null and not pg_temp.masa_chk_member(provider_id, svc_dept, code);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked a home / placeholder / non-consult service for a consult text', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk c
 where c.code is not null and clinic_reception.consult_kind(c.needed_service) is not null
   and (c.is_home or coalesce(c.placeholder, false) or not clinic_reception.consult_pickable(c.svc_name));
-- >>> END masa-auto-service-check <<<
insert into ca_live(step, expected, actual, ok) select 'masa — ' || step, expected, actual, ok from masa_chk_result order by n;

do $$ declare sub uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; sh uuid; g jsonb;
  prov uuid; svc uuid; src text; p1 uuid; p2 uuid; freg uuid; fsh uuid; srcacc text; parentreg uuid; newacc text; ref text := 'CA-ROLLBACK-' || to_char(clock_timestamp(), 'HH24MISSMS'); err text := 'ok';
begin
  select id into me from public.admins where user_id = sub or id = sub order by (id = sub) desc limit 1;
  if me is null or not exists (select 1 from clinic_reception.workspaces where id = w and mode = 'live') then raise exception 'Mazen / live workspace missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select coalesce(user_id, id) from public.admins where id = me), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select coalesce(user_id, id) from public.admins where id = me)::text, true);
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
        insert into ca_live(step, expected, actual, ok) values ('shift guard (unrelated)', 'stubbed in this txn', 'Mazen was locked', true);
      end if;
    exception when others then null; end;
  end if;
  -- a recent cash, non-nursing executed service with a price (doctor + service + source of a real visit)
  select o.provider_id, o.service_id, a.source into prov, svc, src from clinic_reception.orders o
    join clinic_reception.services s on s.id = o.service_id join clinic_reception.visits vi on vi.id = o.visit_id join clinic_reception.appointments a on a.id = vi.appointment_id
   where o.workspace_id = w and o.status = 'completed' and o.price > 0 and not coalesce(s.nursing, false) and s.active and o.entitlement_id is null
     and o.agreement_id is not null and coalesce(a.payer_kind, 'cash') = 'cash' and a.source is not null and a.source not in ('unknown', 'doctor_referral', 'own_patient', 'referral')
     and o.completed_at > now() - interval '30 days'
   order by o.completed_at desc limit 1;
  select x.id into p1 from clinic_reception.patients x where x.workspace_id = w and x.patient_id is not null
     and -clinic_reception.balance(w, '2150', 'patient_id', x.id::text) = 0
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  select x.id into p2 from clinic_reception.patients x where x.workspace_id = w and x.patient_id is not null and x.id <> p1
     and -clinic_reception.balance(w, '2150', 'patient_id', x.id::text) = 0
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  -- Mazen's shift that the SERVER accepts for a new collection: his clinic_finance shift that is open and not handed over
  -- (ended_at is null — the same column the «انتهت الوردية وهي بانتظار التسليم» guard reads) on a collection (not pay-only) register.
  select fs.id into fsh from clinic_finance.shifts fs join clinic_finance.registers r on r.id = fs.register_id
   where fs.cashier_id = me and fs.status = 'open' and fs.ended_at is null and coalesce(r.operation_mode, 'both') <> 'pay'
   order by fs.opened_at desc limit 1;
  if fsh is null then
    -- none: open one the way the reception screen does (clinic_booking_shift 'open') on a collection register assigned to him; if
    -- none is free, a collection register (cloned asset account) is created FOR THIS TRANSACTION ONLY (pattern of
    -- tests/quick-actions-super-admin-live-rollback.sql step 7). His real shifts are not touched.
    begin
      select r.id into freg from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to = me
         and not exists (select 1 from clinic_finance.shifts x where x.register_id = r.id and x.status = 'open' and x.ended_at is null) limit 1;
      if freg is null then
        select r3.account_code, r3.parent_register_id into srcacc, parentreg from clinic_finance.registers r3
         where r3.treasury_kind = 'collection' and r3.account_code is not null order by r3.created_at desc limit 1;
        if srcacc is null then raise exception 'no collection register on live to copy an account from'; end if;
        newacc := srcacc || '9';
        while exists (select 1 from clinic_finance.accounts where code = newacc) loop newacc := newacc || '9'; end loop;
        insert into clinic_finance.accounts select (jsonb_populate_record(null::clinic_finance.accounts, to_jsonb(a) || jsonb_build_object('code', newacc, 'name', 'CA dry-run drawer'))).*
          from clinic_finance.accounts a where a.code = srcacc;
        insert into clinic_finance.account_config select (jsonb_populate_record(null::clinic_finance.account_config, to_jsonb(c) || jsonb_build_object('code', newacc, 'is_system', false))).*
          from clinic_finance.account_config c where c.code = srcacc;
        if to_regclass('clinic_finance.cash_accounts') is not null then
          execute 'insert into clinic_finance.cash_accounts select (jsonb_populate_record(null::clinic_finance.cash_accounts, to_jsonb(x) || jsonb_build_object(''code'', $1))).* from clinic_finance.cash_accounts x where x.code = $2'
            using newacc, srcacc;
        end if;
        insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, assigned_to, account_code, parent_register_id)
          values (ref, 0, me, 'collection', me, newacc, parentreg) returning id into freg;
      end if;
      execute 'set local role authenticated';
      fsh := public.clinic_booking_shift('open', jsonb_build_object('register_id', freg), gen_random_uuid());
      execute 'reset role';
    exception when others then execute 'reset role'; err := 'shift: ' || sqlerrm; end;
  end if;
  if fsh is not null then
    perform clinic_reception.sync_native_links(w);   -- reception mirror of registers / shifts (reception shift id = finance shift id)
    select id into sh from clinic_reception.shifts where workspace_id = w and finance_shift_id = fsh and status = 'open';
    if sh is null and err = 'ok' then err := 'shift: reception mirror of finance shift not found'; end if;
  end if;
  insert into ca_fx(sub, me, w, sh, prov, svc, src, p1, p2, ref) values (sub, me, w, sh, prov, svc, src, p1, p2, ref);
  insert into ca_live(step, expected, actual, ok) values ('0 fixture', 'Mazen + live ws + doctor/service + 2 patients with no credit + open shift',
    err || ' · service ' || (svc is not null) || ' · patients ' || (p1 is not null and p2 is not null) || ' · shift ' || (sh is not null),
    err = 'ok' and svc is not null and p1 is not null and p2 is not null and sh is not null);
end $$;

-- walk-in + arrive for both patients (as Mazen)
do $$ declare f ca_fx; r jsonb; err text := 'ok';
begin select * into f from ca_fx; if f.sh is null or f.svc is null then return; end if;
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p1, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true,
           'source', f.src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid()); f.ap1 := (r->>'id')::uuid;
    r := public.clinic_reception_command(f.w, 'arrive', jsonb_build_object('id', f.ap1, 'encounter_type', 'session'), gen_random_uuid()); f.v1 := (r->>'id')::uuid;
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p2, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true,
           'source', f.src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid()); f.ap2 := (r->>'id')::uuid;
    r := public.clinic_reception_command(f.w, 'arrive', jsonb_build_object('id', f.ap2, 'encounter_type', 'session'), gen_random_uuid()); f.v2 := (r->>'id')::uuid;
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select id into f.o1 from clinic_reception.orders where visit_id = f.v1 and status = 'ordered' order by created_at limit 1;
  select id into f.o2 from clinic_reception.orders where visit_id = f.v2 and status = 'ordered' order by created_at limit 1;
  update ca_fx set ap1 = f.ap1, v1 = f.v1, ap2 = f.ap2, v2 = f.v2, o1 = f.o1, o2 = f.o2;
  insert into ca_live(step, expected, actual, ok) values ('0b walk-in + arrive ×2', 'two open visits, one ordered service each', err || ' · orders ' || (f.o1 is not null and f.o2 is not null), err = 'ok' and f.o1 is not null and f.o2 is not null);
end $$;


-- 1–2) after «وصل»: what to collect = the booked service; board = waiting
do $$ declare f ca_fx; r jsonb; b jsonb; err text := 'ok'; net numeric;
begin select * into f from ca_fx; if f.o1 is null then return; end if;
  select round(price * quantity * (1 - discount / 100), 2) into net from clinic_reception.orders where id = f.o1;
  execute 'set local role authenticated';
  begin r := public.clinic_reception_arrival(f.w, 'due', jsonb_build_object('appointment_id', f.ap1));
        b := public.clinic_reception_arrival(f.w, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(f.ap1, f.ap2)));
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into ca_live(step, expected, actual, ok) values ('1 Mazen ''due'' after «وصل»', 'to_collect = booked service net · 1 line', err || ' · eq ' || coalesce(((r->>'to_collect')::numeric = net)::text, '?') || ' · lines ' || coalesce(jsonb_array_length(r->'lines'), -1),
    err = 'ok' and (r->>'to_collect')::numeric = net and jsonb_array_length(r->'lines') = 1);
  insert into ca_live(step, expected, actual, ok) select '2 Mazen ''board''', 'both waiting', err || ' · ' || string_agg(x->>'state', ','), err = 'ok' and bool_and(x->>'state' = 'waiting') and count(*) = 2
    from jsonb_array_elements(coalesce(b->'rows', '[]'::jsonb)) x;
end $$;

-- 3) «هيدفع بعدين»: reason mandatory (P2)
do $$ declare f ca_fx; e1 text := 'accepted'; err text := 'ok'; b jsonb;
begin select * into f from ca_fx; if f.v2 is null then return; end if;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_arrival(f.w, 'pay_later', jsonb_build_object('visit_id', f.v2)); exception when others then e1 := sqlerrm; end;
  begin perform public.clinic_reception_arrival(f.w, 'pay_later', jsonb_build_object('visit_id', f.v2, 'reason_code', 'insurance_pending'));
        b := public.clinic_reception_arrival(f.w, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(f.ap2)));
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into ca_live(step, expected, actual, ok) values ('3 Mazen «هيدفع بعدين»', 'no reason → refused · with reason → saved · board pay_later',
    left(e1, 40) || ' · ' || err || ' · ' || coalesce(b->'rows'->0->>'state', '?'), e1 like 'اختار سبب%' and err = 'ok' and b->'rows'->0->>'state' = 'pay_later'
      and exists (select 1 from clinic_reception.arrival_pay_later where visit_id = f.v2 and created_by = f.me));
end $$;

-- 4) «حصّل» at arrival = the normal collect with no invoice → credit in Mazen's shift
do $$ declare f ca_fx; err text := 'ok'; amt numeric; pay clinic_reception.payments%rowtype; r jsonb; b jsonb;
begin select * into f from ca_fx; if f.o1 is null then return; end if;
  amt := clinic_reception.visit_to_collect(f.v1);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'collect', jsonb_build_object('patient_id', f.p1, 'amount', amt, 'method', 'cash', 'reference', f.ref || '-ARR', 'shift_id', f.sh), gen_random_uuid());
        r := public.clinic_reception_arrival(f.w, 'due', jsonb_build_object('visit_id', f.v1));
        b := public.clinic_reception_arrival(f.w, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(f.ap1)));
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select * into pay from clinic_reception.payments where workspace_id = f.w and patient_id = f.p1 and reference = f.ref || '-ARR';
  insert into ca_live(step, expected, actual, ok) values ('4 Mazen «حصّل» at arrival', 'credit · Mazen''s shift · due 0 · board paid · nothing executed',
    err || ' · shift ' || coalesce((pay.shift_id = f.sh)::text, '?') || ' · due ' || coalesce(r->>'to_collect', '?') || ' · ' || coalesce(b->'rows'->0->>'state', '?'),
    err = 'ok' and pay.shift_id = f.sh and pay.credit_amount = amt and (r->>'to_collect')::numeric = 0 and b->'rows'->0->>'state' = 'paid'
      and not exists (select 1 from clinic_reception.orders where visit_id = f.v1 and status = 'completed'));
end $$;

-- 5) «تنفيذ» uses the credit by itself
do $$ declare f ca_fx; err text := 'ok'; n0 int; n1 int; inv uuid;
begin select * into f from ca_fx; if f.o1 is null then return; end if;
  select count(*) into n0 from clinic_reception.payments where patient_id = f.p1;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'execute', jsonb_build_object('id', f.o1, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  execute 'set constraints all immediate'; execute 'set constraints all deferred';
  select id into inv from clinic_reception.invoices where order_id = f.o1; select count(*) into n1 from clinic_reception.payments where patient_id = f.p1;
  insert into ca_live(step, expected, actual, ok) values ('5 Mazen «تنفيذ»', 'invoice due 0 (credit) · no new receipt', err || ' · due ' || coalesce(clinic_reception.due(inv)::text, '?') || ' · receipts +' || (n1 - n0),
    err = 'ok' and clinic_reception.due(inv) = 0 and n1 = n0);
end $$;

-- 6–7) a service added inside the clinic → the difference only → «تحصيل الفرق» → one paper
do $$ declare f ca_fx; err text := 'ok'; o3 uuid; diff numeric; r jsonb; inv uuid; pr jsonb; npay int; arr boolean;
begin select * into f from ca_fx; if f.v1 is null then return; end if;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'order_add', jsonb_build_object('visit_id', f.v1, 'service_id', f.svc, 'provider_id', f.prov, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select id into o3 from clinic_reception.orders where visit_id = f.v1 and status = 'ordered' order by created_at desc limit 1;
  if err = 'ok' then execute 'set local role authenticated';
    begin perform public.clinic_reception_command(f.w, 'execute', jsonb_build_object('id', o3, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid());
          r := public.clinic_reception_arrival(f.w, 'due', jsonb_build_object('visit_id', f.v1));
    exception when others then err := sqlerrm; end; execute 'reset role'; end if;
  execute 'set constraints all immediate'; execute 'set constraints all deferred';
  select id into inv from clinic_reception.invoices where order_id = o3; diff := clinic_reception.due(inv);
  insert into ca_live(step, expected, actual, ok) values ('6 service added inside the clinic', '''due'' = the new invoice only', err || ' · due ' || coalesce(r->>'to_collect', '?') || ' / ' || coalesce(diff::text, '?'),
    err = 'ok' and diff > 0 and (r->>'to_collect')::numeric = diff);
  -- the deferred / later payment happens later in real life: age the arrival receipt (2-minute double-click guard)
  update clinic_reception.payments set created_at = created_at - interval '10 minutes' where patient_id = f.p1 and reference = f.ref || '-ARR';
  update clinic_reception.visits set opened_at = opened_at - interval '1 hour' where id = f.v1;   -- the visit opened before that receipt, as in real life
  err := 'ok';
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'collect', jsonb_build_object('patient_id', f.p1, 'invoice_id', inv, 'amount', diff, 'method', 'cash', 'reference', f.ref || '-DIFF', 'shift_id', f.sh), gen_random_uuid());
        r := public.clinic_reception_arrival(f.w, 'due', jsonb_build_object('visit_id', f.v1));
        if to_regprocedure('public.clinic_reception_invoice_print(uuid,uuid)') is not null then pr := public.clinic_reception_invoice_print(f.w, f.v1); end if;
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  npay := coalesce(jsonb_array_length(pr->'payments'), 0);
  arr := exists (select 1 from jsonb_array_elements(coalesce(pr->'payments', '[]'::jsonb)) x where x->>'kind' = 'credit' and x->>'receipt_no' is not null
           and x->>'receipt_no' = (select receipt_no from clinic_reception.payments where patient_id = f.p1 and reference = f.ref || '-ARR'));
  insert into ca_live(step, expected, actual, ok) values ('7 Mazen «تحصيل الفرق» + the one visit paper', 'due 0 · the ONE visit paper lists both receipts (arrival «دفعة عند الوصول» + difference)',
    err || ' · due ' || coalesce(r->>'to_collect', '?') || ' · print ' || (pr is not null) || ' · payments ' || npay || ' · arrival receipt on paper ' || coalesce(arr::text, '?'),
    err = 'ok' and (r->>'to_collect')::numeric = 0 and pr is not null and npay >= 2 and arr);
end $$;

-- >>> ROLLBACK BODY: supabase/rollbacks/20261205100000_collect_at_arrival.rollback.sql (between its begin; / commit;) >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.invoice_print_before_arrival(uuid,uuid)') is null then return; end if;
  drop function public.clinic_reception_invoice_print(uuid, uuid);
  alter function clinic_reception.invoice_print_before_arrival(uuid, uuid) set schema public;
  alter function public.invoice_print_before_arrival(uuid, uuid) rename to clinic_reception_invoice_print;
  revoke all on function public.clinic_reception_invoice_print(uuid, uuid) from public, anon;
  grant execute on function public.clinic_reception_invoice_print(uuid, uuid) to authenticated;
end $$;
drop function public.clinic_reception_arrival(uuid, text, jsonb);
drop table clinic_reception.arrival_pay_later;
drop function clinic_reception.visit_to_collect(uuid);
drop function clinic_reception.order_patient_estimate(uuid);

-- <<< END ROLLBACK BODY <<<
insert into ca_live(step, expected, actual, ok) select '8 rollback body', 'RPC + table gone · visit print restored',
  (to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)') is null)::text || ' · ' || (to_regprocedure('clinic_reception.invoice_print_before_arrival(uuid,uuid)') is null), to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)') is null and to_regclass('clinic_reception.arrival_pay_later') is null
    and to_regprocedure('clinic_reception.invoice_print_before_arrival(uuid,uuid)') is null and to_regprocedure('public.clinic_reception_invoice_print(uuid,uuid)') is not null;

select step, expected, actual, ok from ca_live order by n;
rollback;
