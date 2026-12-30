-- Live dry-run of 20261230360000_movement_advance_doctor: ONE transaction that ends in ROLLBACK. Nothing is kept.
-- The migration body and the rollback body are copied verbatim (tests/movement-advance-doctor-sql.cjs checks it).
-- Real movements are only read and only counts are printed: never a name. Everything written is on two invented branches (own workspace, numbering,
-- drawer, cashier, patient and doctors): no real receipt number, visit or shift is touched.
begin isolation level repeatable read;   -- one picture of the data: a receipt taken meanwhile does not look like a difference
set local lock_timeout = '5s';
create temp table _r(n serial, step text, ok boolean, detail text);
create temp table _w(k text primary key, id uuid);
create function pg_temp.mov(p_who uuid, p_from date, p_to date) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin v := public.clinic_finance_shift_movements(null, p_from, p_to, null, null);
  exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
do $$ declare u uuid; g uuid; x record; begin
  for x in select * from (values ('super', 'super_admin'), ('deskA', 'reception'), ('deskB', 'reception')) q(k, r) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'mad-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'mad-' || left(u::text, 8) || '@invalid.test', 'تجربة حركات (rollback) ' || x.k, x.r, true) returning id into g;
    insert into _w values (x.k, g);
  end loop;
end $$;
create temp table _defs as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f';
-- every branch's real movements, the last 28 days, one week at a time
create temp table _st(br uuid, wk int, before_ jsonb, after_ jsonb, ms numeric);
create function pg_temp.real_(p_after boolean) returns void language plpgsql as $f$
declare g record; v jsonb; w int; t0 timestamptz; s uuid := (select id from _w where k = 'super'); d date := (now() at time zone 'Africa/Cairo')::date; begin
  for g in select distinct branch_id br from clinic_finance.registers where branch_id is not null loop
    insert into public.admin_active_branch(admin_id, branch_id) values (s, g.br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    for w in 0..3 loop
      t0 := clock_timestamp(); v := pg_temp.mov(s, d - 7 * w - 6, d - 7 * w);
      if p_after then update _st set after_ = v, ms = extract(epoch from clock_timestamp() - t0) * 1000 where br = g.br and wk = w; else insert into _st(br, wk, before_) values (g.br, w, v); end if;
    end loop;
  end loop; end $f$;
select pg_temp.real_(false);
create temp table _tot as select (select count(*) from clinic_finance.entries) e, (select count(*) from clinic_reception.payments) p, (select count(*) from clinic_reception.journal) j, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) l;

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.movement_advance_doctor(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.statement_visit_people(uuid)') is null or to_regprocedure('clinic_finance.statement_orders_people(uuid[])') is null then
    raise exception 'يلزم تطبيق أسماء كشف الخزينة (20261228110000) أولًا'; end if;
  if to_regprocedure('clinic_finance.movement_people(uuid)') is null or md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> '2716d829e291b767eda80e7541880293' then
    raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
insert into clinic_finance.movement_people_saved_defs values ('movement_people_before_advance', pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure));

-- a receipt kept as the patient's credit → the doctor(s) of what it is tied to by a record; tied to nothing = null, never a guess
create function clinic_finance.movement_advance_doctor(p_payment uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pay clinic_reception.payments%rowtype; ids uuid[]; vis uuid;
begin
  select * into pay from clinic_reception.payments where id = p_payment;
  if pay.id is null or pay.package_id is not null or exists (select 1 from clinic_reception.allocations a where a.payment_id = pay.id) then return null; end if;
  -- used later: the services of the invoices this very receipt paid (all services of the visit when the invoice is for the whole visit)
  select array_agg(distinct od.id) into ids from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id
    join clinic_reception.invoices i on i.id = a.invoice_id and i.workspace_id = pay.workspace_id
    join clinic_reception.orders od on od.id = i.order_id or (i.order_id is null and od.visit_id = i.visit_id and od.status <> 'cancelled')
   where u.payment_id = pay.id;
  if ids is not null then return clinic_finance.statement_orders_people(ids) ->> 'doctor_names'; end if;
  -- not used yet: the visit written on the receipt when it was taken. 'one_visit' and 'same_amount' were worked out from the patient or the amount: left out
  select t.visit_id into vis from clinic_reception.payment_visits t join clinic_reception.visits v on v.id = t.visit_id and v.workspace_id = pay.workspace_id
   where t.payment_id = pay.id and t.how in ('invoice', 'screen');
  if vis is null then return null; end if;
  return clinic_finance.statement_visit_people(vis) ->> 'doctor_names';
end $$;
revoke all on function clinic_finance.movement_advance_doctor(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_finance.movement_advance_doctor(uuid) from service_role; end if; end $$;

-- the same function; only doctor_names asks the helper, and only when the receipt itself has no doctor
create or replace function clinic_finance.movement_people(p_source uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with pay as (select rp.id, rp.patient_id from clinic_reception.payments rp where rp.id = p_source),
  jr as (select j.id, j.dimensions from clinic_reception.journal j where j.id = p_source and not exists (select 1 from pay)),
  inv as (
    select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id
    union
    select nullif(jr.dimensions ->> 'invoice_id', '')::uuid from jr where nullif(jr.dimensions ->> 'invoice_id', '') is not null),
  adv as materialized (select clinic_finance.movement_advance_doctor(pay.id) doc from pay),
  o as (
    select od.id oid, od.provider_id, od.service_id, od.snapshot ->> 'department' dep from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.id = i.order_id
    union
    select od.id, od.provider_id, od.service_id, od.snapshot ->> 'department' from inv join clinic_reception.invoices i on i.id = inv.id
      join clinic_reception.orders od on od.visit_id = i.visit_id where i.order_id is null and od.status <> 'cancelled'
    union
    select null::uuid, nullif(jr.dimensions ->> 'provider_id', '')::uuid, null::uuid, nullif(jr.dimensions ->> 'department', '') from jr
     where not exists (select 1 from inv) and nullif(jr.dimensions ->> 'provider_id', '') is not null)
  select case when exists (select 1 from pay) or exists (select 1 from jr) then jsonb_build_object(
    'patient_name', coalesce((select pt.name from pay join clinic_reception.patients pt on pt.id = pay.patient_id),
                             (select pt.name from jr join clinic_reception.patients pt on pt.id = nullif(jr.dimensions ->> 'patient_id', '')::uuid)),
    'doctor_names', coalesce((select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id), (select adv.doc from adv)),
    'department_names', (select string_agg(distinct coalesce(nullif(o.dep, ''), sv.department, pr.department), '، ') from o
                          left join clinic_reception.services sv on sv.id = o.service_id left join clinic_reception.providers pr on pr.id = o.provider_id),
    'branch', (select string_agg(distinct pr.branch, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id),
    'payer_names', coalesce(
      (select string_agg(distinct nullif(btrim(q.snapshot ->> 'entity_name'), ''), '، ') from o join clinic_reception.order_quotes q on q.order_id = o.oid),
      (select string_agg(distinct nullif(btrim(e.name), ''), '، ') from inv join clinic_reception.claims c on c.invoice_id = inv.id
         join clinic_reception.entities e on e.id = c.entity_id),
      (select string_agg(distinct nullif(btrim(ap.payer_entity_name), ''), '، ') from inv join clinic_reception.invoices i on i.id = inv.id
         join clinic_reception.visits v on v.id = i.visit_id join clinic_reception.appointments ap on ap.id = v.appointment_id
        where ap.payer_kind in ('contract', 'union')))) end
$$;
revoke all on function clinic_finance.movement_people(uuid) from public, anon, authenticated;
do $$ begin
  if md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> 'd8fcc8e4a9d885c2ccc18b64a98b66f5' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- <<< body <<<

select pg_temp.real_(true);
create temp table _chg as select z.sig, b.sig is null fresh, z.d is distinct from b.d body, b.sig is not null and z.g is distinct from b.g rights
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  left join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail)
select '1 one function replaced, one added, nobody''s rights changed', count(*) = 2 and count(*) filter (where fresh and sig = 'clinic_finance.movement_advance_doctor(uuid)') = 1
  and count(*) filter (where body and not fresh and not rights and sig = 'clinic_finance.movement_people(uuid)') = 1, string_agg(sig, ', ') from _chg
union all select '2 the new function cannot be called by a signed-in or an anonymous person', not has_function_privilege('authenticated', 'clinic_finance.movement_advance_doctor(uuid)', 'execute')
  and not has_function_privilege('anon', 'clinic_finance.movement_advance_doctor(uuid)', 'execute'), null;
-- compared as sets, not by position: movements of the same minute-and-second have no fixed order in the report itself
create temp table _b as select s.br, s.wk, x from _st s cross join lateral jsonb_array_elements(s.before_ -> 'movements') x;
create temp table _a as select s.br, s.wk, x from _st s cross join lateral jsonb_array_elements(s.after_ -> 'movements') x;
create temp table _gain as select br, wk, x from _a except all select br, wk, x from _b;   -- the rows that are not letter for letter what they were
insert into _r(step, ok, detail)
select '3 real movements, 28 days, every branch: no error, the same rows', coalesce(bool_and(not before_ ? 'error' and not after_ ? 'error' and before_ - 'movements' = after_ - 'movements'
    and jsonb_array_length(before_ -> 'movements') = jsonb_array_length(after_ -> 'movements')), false),
  concat_ws(' / ', count(distinct br) || ' branches', 'errors ' || count(*) filter (where before_ ? 'error' or after_ ? 'error'), max(after_ ->> 'error'), 'slowest week ms ' || round(max(ms))) from _st
union all select '4 without the doctor the rows are the same set, and every row that had a doctor is still there letter for letter',
  not exists (select br, wk, x - 'doctor_names' from _b except all select br, wk, x - 'doctor_names' from _a) and not exists (select br, wk, x - 'doctor_names' from _a except all select br, wk, x - 'doctor_names' from _b)
  and not exists (select br, wk, x from _b where x ->> 'doctor_names' is not null except all select br, wk, x from _a), (select count(*) from _a) || ' rows'
union all select '5 only a receipt that came in with no invoice gained a doctor', coalesce(bool_and(x ->> 'direction' = 'in' and x ->> 'doctor_names' is not null and not exists (select 1 from clinic_reception.allocations l where l.payment_id = (x ->> 'source_id')::uuid)), true),
  count(*) || ' rows gained a doctor' from _gain;

do $$
declare br uuid[] := array[gen_random_uuid(), gen_random_uuid()]; ws uuid[] := '{}'; who uuid[] := array[(select id from _w where k = 'deskA'), (select id from _w where k = 'deskB')]; g uuid := (select id from _w where k = 'super');
  p uuid[] := array(select gen_random_uuid() from generate_series(1, 8)); m uuid; dr uuid; code text; i int; k int; ref text := 'MAD-' || left(gen_random_uuid()::text, 8); at text := 'branches'; pt uuid[] := '{}'; x uuid; sv uuid; ap uuid;
  d1 uuid[] := '{}'; d2 uuid[] := '{}'; v1 uuid[] := '{}'; v2 uuid[] := '{}'; o2 uuid; n2 uuid; al uuid[] := '{}'; a jsonb; b jsonb; s jsonb; t date := (now() at time zone 'Africa/Cairo')::date;
begin
begin
  -- two invented branches; each has its workspace, drawer, cashier, patient, two doctors, a visit with a booking only and a visit with a paid service
  for i in 1..2 loop
    at := 'branch ' || i; m := gen_random_uuid(); dr := gen_random_uuid();
    insert into public.inventory_branches(id, name) values (br[i], 'MAD ' || br[i]);
    insert into public.branch_settings(branch_id, doc_prefix) values (br[i], 'QZX' || chr(64 + i)) on conflict (branch_id) do update set doc_prefix = excluded.doc_prefix;
    insert into public.admin_branches(admin_id, branch_id) values (who[i], br[i]) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (who[i], br[i]) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    at := 'drawer ' || i;
    for k in 1..2 loop
      code := 'MAD' || i || k || left(replace(gen_random_uuid()::text, '-', ''), 6);
      insert into clinic_finance.accounts(code, name, kind) values (code, 'MAD dry-run (rollback)', 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
      if k = 1 then insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'MAD main ' || m, 0, g, 'main', code, br[i]);
      else insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (dr, 'MAD drawer ' || m, 0, g, 'collection', code, who[i], m, br[i]); end if;
    end loop;
    insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (gen_random_uuid(), dr, who[i], gen_random_uuid(), 0, br[i]);
    at := 'patient and doctors ' || i;
    insert into clinic_reception.workspaces(name, mode, owner_id, branch_id) values (ref || '-' || i, 'trial', who[i], br[i]) returning id into x; ws := ws || x;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws[i], 'ZZ-' || ref, 'مريض تجربة — يتلغي', '', who[i]) returning id into x; pt := pt || x;
    insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws[i], ref || ' طبيب الحجز ' || i, 'قسم', 'فرع') returning id into x; d1 := d1 || x;
    insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws[i], ref || ' طبيب الخدمة ' || i, 'قسم', 'فرع') returning id into x; d2 := d2 || x;
    insert into clinic_reception.services(workspace_id, code, name, department, minutes, price) values (ws[i], ref, 'خدمة', 'قسم', 10, 100) returning id into sv;
    at := 'visits ' || i;   -- the bookings are not 'booked', so no message is prepared
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (ws[i], pt[i], d1[i], sv, now(), now() + interval '10 min', 'completed', who[i]) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (ws[i], ap, pt[i], who[i]) returning id into x; v1 := v1 || x;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (ws[i], pt[i], d1[i], sv, now() + interval '1 hour', now() + interval '70 min', 'completed', who[i]) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (ws[i], ap, pt[i], who[i]) returning id into x; v2 := v2 || x;
    at := 'a service of the second doctor and its invoice ' || i;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws[i], v2[i], sv, d2[i], 100, '{"department":"قسم"}', who[i]) returning id into o2;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws[i], pt[i], v2[i], o2, 'service', 100, ref) returning id into n2;
    insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (ws[i], n2, 'credit', 50) returning id into x; al := al || x;
  end loop;
  at := 'receipts';
  -- first branch: 1 taken for the visit, 2 taken for it and used later on the second doctor's service, 3 tied to nothing, 4 worked out from the patient, 5 written on a visit of the other branch
  -- other branch: 6 taken for its own visit with a service, 7 written on a visit of the first branch, 8 used on an invoice of the first branch
  insert into clinic_reception.payments(id, workspace_id, patient_id, method, shift_id, amount, credit_amount, reference, created_by)
    select p[z], ws[case when z <= 5 then 1 else 2 end], pt[case when z <= 5 then 1 else 2 end], 'cash', null, 10 * z, 10 * z, ref || '-' || z, who[case when z <= 5 then 1 else 2 end] from generate_series(1, 8) z;
  delete from clinic_reception.payment_visits where payment_id = any(p);
  insert into clinic_reception.payment_visits(payment_id, workspace_id, visit_id, how) values (p[1], ws[1], v1[1], 'screen'), (p[2], ws[1], v1[1], 'screen'), (p[4], ws[1], v1[1], 'one_visit'), (p[5], ws[1], v2[2], 'screen'),
    (p[6], ws[2], v2[2], 'screen'), (p[7], ws[2], v1[1], 'screen');
  insert into clinic_reception.credit_uses(allocation_id, payment_id, amount) values (al[1], p[2], 1), (al[1], p[8], 1);
  at := 'read';
  a := pg_temp.mov(who[1], t, t); b := pg_temp.mov(who[2], t, t);
  s := (select jsonb_object_agg(right(z ->> 'reference', 1), coalesce(z -> 'doctor_names', 'null')) from (select jsonb_array_elements(a -> 'movements') z union all select jsonb_array_elements(b -> 'movements')) q where z ->> 'reference' like ref || '-%');
  insert into _r(step, ok, detail) values
    ('6 taken for a visit with no service yet = the doctor of its booking', s ->> '1' = ref || ' طبيب الحجز 1', a ->> 'error'),
    ('7 used later = the doctor of the service it paid, not of the first booking', s ->> '2' = ref || ' طبيب الخدمة 1', null),
    ('8 tied to nothing, or worked out from the patient = «—»', s ? '3' and s ? '4' and s ->> '3' is null and s ->> '4' is null, null),
    ('9 the other branch: taken for a visit with a service = the doctor of the service', s ->> '6' = ref || ' طبيب الخدمة 2', b ->> 'error'),
    ('10 two branches: a link to a visit or an invoice of another branch shows no doctor', s ? '5' and s ? '7' and s ? '8' and s ->> '5' is null and s ->> '7' is null and s ->> '8' is null, null),
    ('11 a cashier sees their own shift only', (select count(*) = 5 and bool_and(z ->> 'reference' like ref || '-%') from jsonb_array_elements(a -> 'movements') z) and (select count(*) = 3 and bool_and(z ->> 'reference' like ref || '-%') from jsonb_array_elements(b -> 'movements') z)
      and jsonb_array_length(a -> 'shifts') = 1 and jsonb_array_length(b -> 'shifts') = 1 and not (a ->> 'manager')::boolean, null),
    ('12 amounts as written', (select sum((z ->> 'amount')::numeric) from jsonb_array_elements(a -> 'movements') z) = 150 and (select sum((z ->> 'amount')::numeric) from jsonb_array_elements(b -> 'movements') z) = 210, null);
exception when others then insert into _r(step, ok, detail) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm); end;
end $$;
insert into _r(step, ok, detail) select '13 no real entry, receipt or journal line was changed', (select count(*) from clinic_finance.entries) = e and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) = l
  and (select count(*) from clinic_reception.payments where reference not like 'MAD-%') = p and (select count(*) from clinic_reception.journal where workspace_id not in (select id from clinic_reception.workspaces where name like 'MAD-%')) = j, null from _tot;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text; begin
  if md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> 'd8fcc8e4a9d885c2ccc18b64a98b66f5' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  select def into strict d from clinic_finance.movement_people_saved_defs where name = 'movement_people_before_advance';
  execute d;
  delete from clinic_finance.movement_people_saved_defs where name = 'movement_people_before_advance';
  if md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> '2716d829e291b767eda80e7541880293' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_finance.movement_advance_doctor(uuid);
-- <<< rollback <<<
insert into _r(step, ok, detail)
select '14 the rollback file puts it back, letter for letter', count(*) = 0, string_agg(coalesce(z.sig, b.sig), ', ')
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  full join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail) select '99 all rows', bool_and(ok is true) and count(*) = 14, count(*) filter (where ok is not true) || ' failed' from _r;
select n, step, ok, detail from _r order by n;
rollback;
