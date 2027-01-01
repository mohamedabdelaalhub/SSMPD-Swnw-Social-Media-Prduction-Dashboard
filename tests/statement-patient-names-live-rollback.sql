-- Live dry-run of 20261228110000_statement_patient_names: ONE transaction that ends in ROLLBACK. Nothing is kept.
-- The migration body and the rollback body are copied verbatim (tests/statement-patient-names-sql.cjs checks it).
-- The real drawers are only read, and only counts are printed: never a name. The writes are on an invented branch with invented people, drawers and patient;
-- a real visit and a real booking are only pointed at, to read their doctor and service.
begin;
set local lock_timeout = '5s';
create temp table _r(n serial, step text, ok boolean, detail text);
create function pg_temp.stmt(p_who uuid, p_reg uuid, p_from date, p_to date, p_off int default 0) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin v := public.clinic_finance_account_statement(null, p_from, p_to, true, p_reg, p_off, 500, null);
  exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create temp table _w(k text primary key, id uuid);
do $$ declare u uuid; g uuid; r text; begin
  foreach r in array array['super_admin', 'financial_manager', 'reception'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'spn-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'spn-' || left(u::text, 8) || '@invalid.test', 'تجربة كشف (rollback) ' || r, r, true) returning id into g;
    insert into _w values (r, g);
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete)
    select id, 'accounting', true, true, true, false from _w where k = 'financial_manager' on conflict do nothing;
end $$;
create temp table _defs as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f';
-- every real drawer, the last 35 days, up to 2,000 rows each, before the change
create temp table _st(reg uuid, off int, before_ jsonb, after_ jsonb, ms numeric);
create function pg_temp.real_(p_after boolean) returns void language plpgsql as $f$
declare g record; v jsonb; o int; t0 timestamptz; s uuid := (select id from _w where k = 'super_admin'); d date := (now() at time zone 'Africa/Cairo')::date; begin
  for g in select id, branch_id from clinic_finance.registers where account_code is not null loop
    insert into public.admin_active_branch(admin_id, branch_id) values (s, g.branch_id) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    foreach o in array array[0, 500, 1000, 1500] loop
      t0 := clock_timestamp(); v := pg_temp.stmt(s, g.id, d - 35, d, o);
      if p_after then update _st set after_ = v, ms = extract(epoch from clock_timestamp() - t0) * 1000 where reg = g.id and off = o; else insert into _st(reg, off, before_) values (g.id, o, v); end if;
      exit when coalesce(jsonb_array_length(v -> 'rows'), 0) < 500;
    end loop;
  end loop; end $f$;
select pg_temp.real_(false);
create temp table _tot as select (select count(*) from clinic_finance.entries) e, (select count(*) from clinic_reception.payments) p, (select count(*) from clinic_reception.journal) j, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) l;

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.statement_entry_patient(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.statement_entry_details(uuid)') is null then raise exception 'طبّق تفاصيل كشف الخزينة (20261201230000) الأول'; end if;
  if to_regclass('clinic_reception.payment_visits') is null or to_regclass('clinic_reception.credit_uses') is null then raise exception 'طبّق كل دفعة لفاتورتها (20261224340000) الأول'; end if;
  if to_regclass('clinic_reception.cancel_refunds') is null then raise exception 'طبّق إلغاء واسترداد الأول'; end if;
end $$;

-- the people of a list of orders (same names, same join as clinic_finance.statement_invoice_people)
create function clinic_finance.statement_orders_people(p_orders uuid[]) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (select od.provider_id, od.service_id, od.snapshot ->> 'department' dep from clinic_reception.orders od where od.id = any(p_orders))
  select jsonb_strip_nulls(jsonb_build_object(
    'doctor_names', (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'service_names', (select string_agg(distinct sv.name, '، ') from o join clinic_reception.services sv on sv.id = o.service_id),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id)))
$$;
revoke all on function clinic_finance.statement_orders_people(uuid[]) from public, anon, authenticated;

-- the people of a visit: its services; none left = what was booked; a visit without a booking = the services that were cancelled
create function clinic_finance.statement_visit_people(p_visit uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ids uuid[]; r jsonb;
begin
  if p_visit is null then return '{}'::jsonb; end if;
  select array_agg(id) into ids from clinic_reception.orders where visit_id = p_visit and status <> 'cancelled';
  if ids is not null then return clinic_finance.statement_orders_people(ids); end if;
  select jsonb_strip_nulls(jsonb_build_object('doctor_names', pr.name, 'service_names', sv.name, 'department_names', coalesce(sv.department, pr.department))) into r
    from clinic_reception.visits v join clinic_reception.appointments ap on ap.id = v.appointment_id
    left join clinic_reception.providers pr on pr.id = ap.provider_id left join clinic_reception.services sv on sv.id = ap.service_id where v.id = p_visit;
  if coalesce(r, '{}'::jsonb) <> '{}'::jsonb then return r; end if;
  select array_agg(id) into ids from clinic_reception.orders where visit_id = p_visit;
  return clinic_finance.statement_orders_people(ids);
end $$;
revoke all on function clinic_finance.statement_visit_people(uuid) from public, anon, authenticated;

-- the people of a receipt: the visit it was taken for, else the invoices it paid (straight, or later from the patient's credit), else nobody: never a guess
create function clinic_finance.statement_payment_people(p_payment uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid; ids uuid[];
begin
  if p_payment is null then return '{}'::jsonb; end if;
  select visit_id into vis from clinic_reception.payment_visits where payment_id = p_payment;
  if vis is not null then return clinic_finance.statement_visit_people(vis); end if;
  with inv as (select a.invoice_id id from clinic_reception.allocations a where a.payment_id = p_payment
               union select a.invoice_id from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id where u.payment_id = p_payment)
  select array_agg(distinct od.id) into ids from inv join clinic_reception.invoices i on i.id = inv.id
    join clinic_reception.orders od on od.id = i.order_id or (i.order_id is null and od.visit_id = i.visit_id and od.status <> 'cancelled');
  return clinic_finance.statement_orders_people(ids);
end $$;
revoke all on function clinic_finance.statement_payment_people(uuid) from public, anon, authenticated;

-- one entry about a patient's money that no invoice names: patient, and doctor / department / service where the money is tied to a visit or a booking.
-- null = the entry is not about a patient (expense, transfer, doctor's payment ...)
create function clinic_finance.statement_entry_patient(p_entry uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare src text; sid uuid; j record; pay uuid; pat text; r jsonb; d jsonb;
  is_id constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
begin
  select source, source_id into src, sid from clinic_finance.entries where id = p_entry;
  -- a deposit of a booking (clinic_finance.advances): the booking has the names
  if src in ('advance_receipt', 'advance_verified', 'advance_opening', 'advance_refund', 'advance_allocation') then
    select jsonb_strip_nulls(jsonb_build_object('patient_name', nullif(btrim(b.customer_name), ''), 'doctor_names', nullif(btrim(b.doctor_name), ''),
             'service_names', nullif(btrim(b.needed_service), ''), 'department_names', nullif(btrim(b.specialty_name), ''))) into r
      from clinic_finance.advances a join public.customer_bookings b on b.id = a.booking_id
     where a.id = case when src in ('advance_refund', 'advance_allocation') then (select u.advance_id from clinic_finance.advance_uses u where u.id = sid) else sid end;
    return nullif(r, '{}'::jsonb);
  end if;
  if src is null or src not like 'reception\_%' then return null; end if;
  select jr.source, jr.source_id, coalesce(jr.dimensions, '{}'::jsonb) dims into j from clinic_reception.journal jr where jr.id = sid;
  if not found then return null; end if;
  d := j.dims;
  pay := case when j.source in ('patient_credit', 'invoice_payment', 'package_payment') then j.source_id when d ->> 'payment_id' ~ is_id then (d ->> 'payment_id')::uuid end;
  select pt.name into pat from clinic_reception.patients pt
   where pt.id = case when d ->> 'patient_id' ~ is_id then (d ->> 'patient_id')::uuid else (select p.patient_id from clinic_reception.payments p where p.id = pay) end;
  if pat is null then return null; end if;
  -- the closest tie first: the services that were cancelled, the service, the visit, then the receipt itself
  if d ->> 'cancel_refund' ~ is_id then
    select clinic_finance.statement_orders_people(x.order_ids) into r from clinic_reception.cancel_refunds x where x.id = (d ->> 'cancel_refund')::uuid; end if;
  if coalesce(r, '{}'::jsonb) = '{}'::jsonb and d ->> 'order_id' ~ is_id then r := clinic_finance.statement_orders_people(array[(d ->> 'order_id')::uuid]); end if;
  if coalesce(r, '{}'::jsonb) = '{}'::jsonb and d ->> 'visit_id' ~ is_id then r := clinic_finance.statement_visit_people((d ->> 'visit_id')::uuid); end if;
  if coalesce(r, '{}'::jsonb) = '{}'::jsonb then r := clinic_finance.statement_payment_people(pay); end if;
  return jsonb_build_object('patient_name', pat) || coalesce(r, '{}'::jsonb);
end $$;
revoke all on function clinic_finance.statement_entry_patient(uuid) from public, anon, authenticated;

-- the statement asks this one: the answer of before, and only what it left empty is filled
alter function clinic_finance.statement_entry_details(uuid) rename to statement_entry_details_invoice;
create function clinic_finance.statement_entry_details(p_entry uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a jsonb := clinic_finance.statement_entry_details_invoice(p_entry); b jsonb; k text;
begin
  if a ->> 'patient_name' is not null and a ->> 'doctor_names' is not null and a ->> 'service_names' is not null and a ->> 'department_names' is not null then return a; end if;
  b := clinic_finance.statement_entry_patient(p_entry);
  if b is null then return a; end if;
  foreach k in array array['patient_name', 'doctor_names', 'service_names', 'department_names'] loop
    if a ->> k is null and b ->> k is not null then a := coalesce(a, '{}'::jsonb) || jsonb_build_object(k, b -> k); end if;
  end loop;
  return a;
end $$;
revoke all on function clinic_finance.statement_entry_details(uuid) from public, anon, authenticated;
-- since 20261216120000 a new function is born with service_role, and the one it replaces may have other rights: they stay exactly what they were
do $rights$
declare g record; o oid := 'clinic_finance.statement_entry_details_invoice(uuid)'::regprocedure; w oid := 'clinic_finance.statement_entry_details(uuid)'::regprocedure;
begin
  for g in select distinct x.grantee from pg_proc p cross join lateral aclexplode(p.proacl) x where p.oid = w and x.grantee <> p.proowner loop
    execute format('revoke all on function clinic_finance.statement_entry_details(uuid) from %s', case when g.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(g.grantee)) end);
  end loop;
  for g in select distinct x.grantee from pg_proc p cross join lateral aclexplode(p.proacl) x where p.oid = o and x.grantee <> p.proowner and x.grantee <> 0 loop
    execute format('grant execute on function clinic_finance.statement_entry_details(uuid) to %I', pg_get_userbyid(g.grantee));
  end loop;
end $rights$;

-- «تحصيلات غير نقدية»: a receipt that paid no invoice yet shows the doctor and service of the visit it was taken for
do $patch$
declare f regprocedure; d text; n int; a text[] := array[$a$(select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names$a$, $a$(select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names$a$];
  b text[] := array[$b$coalesce((select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'doctor_names') doctor_names$b$, $b$coalesce((select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'service_names') service_names$b$];
begin
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a[1] in p.prosrc) > 0 and position(a[2] in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  for i in 1..2 loop
    if (length(d) - length(replace(d, a[i], ''))) / length(a[i]) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
end $patch$;
-- <<< body <<<

select pg_temp.real_(true);
create temp table _chg as select z.sig, b.sig is null fresh, z.d is distinct from b.d body, b.sig is not null and z.g is distinct from b.g rights, b.g was, z.g now_
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  left join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail)
select '1a the helpers: one replaced, five added, nothing else in clinic_finance', count(*) = 6 and count(*) filter (where fresh) = 5 and bool_and(sig in ('clinic_finance.statement_entry_details(uuid)', 'clinic_finance.statement_entry_details_invoice(uuid)',
  'clinic_finance.statement_entry_patient(uuid)', 'clinic_finance.statement_orders_people(uuid[])', 'clinic_finance.statement_payment_people(uuid)', 'clinic_finance.statement_visit_people(uuid)')), string_agg(sig, ', ')
  from _chg where sig like 'clinic_finance.%'
union all select '1b outside clinic_finance: the body of the statement, one signature, not a new one', count(*) = 1 and bool_and(body and not fresh and sig ~ '(^|\.)clinic_finance_account_statement\('), string_agg(sig, ', ')
  from _chg where sig not like 'clinic_finance.%'
union all select '1c nobody''s rights changed on a function that was there', count(*) = 0, string_agg(sig || ' was ' || coalesce(was, 'default') || ' now ' || coalesce(now_, 'default'), '; ') from _chg where rights
union all select '1d a new function cannot be called by a signed-in or an anonymous person', count(*) = 5 and bool_and(not has_function_privilege('authenticated', sig, 'execute') and not has_function_privilege('anon', sig, 'execute')),
  string_agg(sig || ' ' || coalesce(now_, 'default'), '; ') from _chg where fresh;
create temp table _rows as select s.reg, s.off, k.part, a.n, b.x bx, a.x ax from _st s cross join (values ('rows'), ('noncash')) k(part)
  cross join lateral jsonb_array_elements(case k.part when 'rows' then s.after_ -> 'rows' else s.after_ #> '{noncash,rows}' end) with ordinality a(x, n)
  left join lateral (select case k.part when 'rows' then s.before_ -> 'rows' else s.before_ #> '{noncash,rows}' end -> (a.n - 1)::int x) b on true;
insert into _r(step, ok, detail)
select '2 the real drawers, 35 days: balances, totals and counts are the same, letter for letter', coalesce(bool_and(not before_ ? 'error' and not after_ ? 'error' and before_ - 'rows' - 'noncash' = after_ - 'rows' - 'noncash'
  and (before_ -> 'noncash') - 'rows' is not distinct from (after_ -> 'noncash') - 'rows' and jsonb_array_length(before_ -> 'rows') = jsonb_array_length(after_ -> 'rows')), true),
  concat_ws(' / ', count(distinct reg) || ' drawers', 'errors ' || count(*) filter (where before_ ? 'error' or after_ ? 'error'), max(after_ ->> 'error'), 'slowest page ms ' || round(max(ms))) from _st;
insert into _r(step, ok, detail)
select '3 every row is the same but for the names, and no name that was there changed', coalesce(bool_and(ax - q.k = bx - q.k and not exists (select 1 from unnest(q.k) c where bx ->> c is not null and bx ->> c is distinct from ax ->> c)), true), count(*) || ' rows'
  from _rows, (select array['patient_name', 'doctor_names', 'service_names', 'department_names'] k) q;
insert into _r(step, ok, detail)
select '4 only a patient''s money gained a name (reception and booking deposits); an expense or a transfer did not', coalesce(bool_and(part = 'noncash' or ax = bx or ax ->> 'source' ~ '^(reception_|advance_)'), true),
  count(*) filter (where ax is distinct from bx) || ' rows gained something' from _rows;
insert into _r(step, ok, detail)
with t as (select ax ->> 'source' src, count(*) n, count(bx ->> 'patient_name') pb, count(ax ->> 'patient_name') pa, count(bx ->> 'doctor_names') db, count(ax ->> 'doctor_names') da, count(ax ->> 'service_names') sa
             from _rows where part = 'rows' and ax ->> 'source' ~ '^(reception_|advance_)' group by 1)
select '5 no row of a patient''s credit, refund or corrected receipt is without a patient', coalesce(bool_and(src !~ '^reception_(patient_credit|refund|arrival_void|receipt_amount_fix|method_fix|credit_apply|invoice_payment)' or pa = n), true),
  coalesce(string_agg(src || ': ' || n || ' rows, patient ' || pb || '>' || pa || ', doctor ' || db || '>' || da || ', service ' || sa, ' | ' order by src), 'no rows') from t;

do $$
declare br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); dr uuid := gen_random_uuid(); sh uuid := gen_random_uuid(); code text; ac text[] := '{}'; i int; ws uuid; pt uuid; vis uuid; bk uuid; adv uuid; jid uuid; eid uuid; c record;
  a uuid := (select id from _w where k = 'reception'); g uuid := (select id from _w where k = 'super_admin'); fm uuid := (select id from _w where k = 'financial_manager'); t date := (now() at time zone 'Africa/Cairo')::date;
  p uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; v jsonb; doc text; svc text; bdoc text; bname text; at text := 'people'; ref text := 'SPN-' || left(gen_random_uuid()::text, 8); nm constant text := 'مريض تجربة — يتلغي';
begin
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into public.inventory_branches(id, name) values (br, 'SPN ' || br);
  insert into public.admin_branches(admin_id, branch_id) select id, br from _w on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) select id, br from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawer';
  for i in 1..2 loop
    code := 'SPN' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); ac := ac || code;
    insert into clinic_finance.accounts(code, name, kind) values (code, 'SPN dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'SPN main ' || m, 0, g, 'main', ac[2], br);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (dr, 'SPN drawer ' || m, 0, g, 'collection', ac[1], a, m, br);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (sh, dr, a, gen_random_uuid(), 0, br);
  at := 'a real visit with a service, a real booking (only pointed at)';
  select o.visit_id into vis from clinic_reception.orders o join clinic_reception.visits x on x.id = o.visit_id and x.workspace_id = ws where o.status <> 'cancelled' and o.provider_id is not null and o.service_id is not null order by o.created_at desc limit 1;
  select string_agg(distinct pr.name, '، '), string_agg(distinct sv.name, '، ') into doc, svc from clinic_reception.orders o left join clinic_reception.providers pr on pr.id = o.provider_id
    left join clinic_reception.services sv on sv.id = o.service_id where o.visit_id = vis and o.status <> 'cancelled';
  select b.id, btrim(b.doctor_name), btrim(b.customer_name) into bk, bdoc, bname from public.customer_bookings b where nullif(btrim(b.customer_name), '') is not null and nullif(btrim(b.doctor_name), '') is not null order by b.created_at desc limit 1;
  at := 'receipts';
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-' || ref, nm, '', a) returning id into pt;
  insert into clinic_reception.payment_proofs(workspace_id, admin_id, reference, path) values (ws, a, ref || '-3', 'dry-run/' || ref || '-3.jpg');
  -- 1 taken for the visit, 2 tied to nothing, 3 InstaPay for the visit: all kept as credit, no invoice paid
  insert into clinic_reception.payments(id, workspace_id, patient_id, method, shift_id, amount, reference, created_by) values
    (p[1], ws, pt, 'cash', null, 100, ref || '-1', a), (p[2], ws, pt, 'cash', null, 40, ref || '-2', a), (p[3], ws, pt, 'instapay', null, 60, ref || '-3', a);
  delete from clinic_reception.payment_visits where payment_id = any(p);
  insert into clinic_reception.payment_visits(payment_id, workspace_id, visit_id, how) values (p[1], ws, vis, 'screen'), (p[3], ws, vis, 'screen');
  insert into clinic_finance.advances(booking_id, patient_ref, amount, method, shift_id, reference, payload, created_by, token, status) values (bk, ref, 30, 'cash', sh, ref || '-A', '{}', a, gen_random_uuid(), 'received') returning id into adv;
  at := 'entries';   -- the refund and the void are written as money in: a collection drawer may not pay out without its real papers, and the names do not depend on the side
  for c in select * from (values (1, 'patient_credit', p[1], jsonb_build_object('patient_id', pt, 'payment_id', p[1]), 100), (2, 'patient_credit', p[2], jsonb_build_object('patient_id', pt, 'payment_id', p[2]), 40),
      (3, 'refund', gen_random_uuid(), jsonb_build_object('patient_id', pt, 'payment_id', p[1]), 25), (4, 'arrival_void', gen_random_uuid(), jsonb_build_object('patient_id', pt, 'visit_id', vis), 15),
      (5, 'advance_receipt', adv, null, 30), (6, 'shift_expense', gen_random_uuid(), null, -5)) q(k, src, sid, dims, amt) order by k loop
    if c.dims is not null then
      insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id) values (ws, c.src, c.sid, ref, c.dims, a) returning id into jid;
    end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (case when c.dims is null then c.src else 'reception_' || c.src end, case when c.dims is null then c.sid else jid end, ref || '-' || c.k, sh, a) returning id into eid;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (eid, ac[1], greatest(c.amt, 0), greatest(-c.amt, 0)), (eid, '2150', greatest(-c.amt, 0), greatest(c.amt, 0));
  end loop;
  at := 'read';
  v := pg_temp.stmt(fm, dr, t - 1, t);
  insert into _r(step, ok, detail)
  select '6 invented drawer: ' || w.what, coalesce(jsonb_array_length(v -> 'rows') = 6 and case w.k when 1 then x ->> 'patient_name' = nm and x ->> 'doctor_names' = doc and x ->> 'service_names' = svc
      when 2 then x ->> 'patient_name' = nm and x ->> 'doctor_names' is null and x ->> 'service_names' is null when 3 then x ->> 'patient_name' = nm and x ->> 'doctor_names' = doc when 4 then x ->> 'patient_name' = nm and x ->> 'service_names' = svc
      when 5 then x ->> 'patient_name' = bname and x ->> 'doctor_names' = bdoc else x ->> 'patient_name' is null and x ->> 'doctor_names' is null end, false),
    coalesce(v ->> 'error', 'names there: ' || concat_ws(',', case when x ->> 'patient_name' is not null then 'patient' end, case when x ->> 'doctor_names' is not null then 'doctor' end, case when x ->> 'department_names' is not null then 'department' end, case when x ->> 'service_names' is not null then 'service' end))
    from (values (1, 'credit of a visit = patient, doctor, service'), (2, 'credit tied to nothing = patient only'), (3, 'refund = patient and the receipt''s doctor'), (4, 'left before the examination = patient and the visit''s service'),
      (5, 'booking deposit = the booking''s name and doctor'), (6, 'expense = nothing')) w(k, what) left join lateral (select x from jsonb_array_elements(v -> 'rows') x where x ->> 'description' like ref || '-' || w.k || '%' limit 1) z on true order by w.k;
  insert into _r(step, ok, detail) values
    ('7 the balance of the drawer is the plain sum', (v ->> 'closing')::numeric = 205 and (v ->> 'debit')::numeric = 210 and (v ->> 'credit')::numeric = 5, concat_ws(' / ', v ->> 'debit', v ->> 'credit', v ->> 'closing')),
    ('8 InstaPay kept as credit: patient, doctor and service in the non-cash list', (v #>> '{noncash,count}')::int = 1 and v #>> '{noncash,rows,0,patient_name}' = nm and v #>> '{noncash,rows,0,doctor_names}' = doc and v #>> '{noncash,rows,0,service_names}' = svc, v #>> '{noncash,count}'),
    ('9 the receptionist is refused as before', pg_temp.stmt(a, dr, t - 1, t) ? 'error', null);
exception when others then insert into _r(step, ok, detail) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm); end;
end $$;
insert into _r(step, ok, detail) select '10 no real entry, receipt or journal line was changed', (select count(*) from clinic_finance.entries where description not like 'SPN-%') = e and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) = l
  and (select count(*) from clinic_reception.payments where reference not like 'SPN-%') = p and (select count(*) from clinic_reception.journal where description not like 'SPN-%') = j, null from _tot;

-- >>> rollback >>>
drop function clinic_finance.statement_entry_details(uuid);
alter function clinic_finance.statement_entry_details_invoice(uuid) rename to statement_entry_details;
do $patch$
declare f regprocedure; d text; n int; a text[] := array[$a$coalesce((select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'doctor_names') doctor_names$a$, $a$coalesce((select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z), clinic_finance.statement_payment_people(p.id) ->> 'service_names') service_names$a$];
  b text[] := array[$b$(select string_agg(distinct d ->> 'doctor_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) doctor_names$b$, $b$(select string_agg(distinct d ->> 'service_names', '، ') from (select clinic_finance.statement_invoice_people(a.invoice_id) d from clinic_reception.allocations a where a.payment_id = p.id) z) service_names$b$];
begin
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a[1] in p.prosrc) > 0 and position(a[2] in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  for i in 1..2 loop
    if (length(d) - length(replace(d, a[i], ''))) / length(a[i]) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
end $patch$;
drop function clinic_finance.statement_entry_patient(uuid);
drop function clinic_finance.statement_payment_people(uuid);
drop function clinic_finance.statement_visit_people(uuid);
drop function clinic_finance.statement_orders_people(uuid[]);
-- <<< rollback <<<
insert into _r(step, ok, detail)
select '11 the rollback file puts it back, letter for letter', count(*) = 0, string_agg(coalesce(z.sig, b.sig), ', ')
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  full join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail) select '99 all rows', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from _r;
select n, step, ok, detail from _r order by n;
rollback;
