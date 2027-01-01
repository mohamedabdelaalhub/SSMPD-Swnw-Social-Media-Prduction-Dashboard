-- A closed operation reaches the open account
-- A dry run of 20261231300000_operations_to_account.sql on the live server, after 20261231100000, 20261231110000 and 20261231200000 are applied. Invented accounts (@invalid.test) and an invented patient only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint oa_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select a.h everything, b.h outside from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) a, (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.oid::regprocedure::text !~ '^case_file\.(sync|operation_line|from_operations)\('
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) b;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text)') is null or to_regprocedure('hospital.operation_account(uuid, uuid)') is null then raise exception 'طبّق 20261231110000 و20261231200000 الأول'; end if;
  if to_regprocedure('case_file.from_operations(case_file.accounts)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- what the account should hold of the closed operations of its stay: the rows that wait for nothing. Nothing while the operations service is off in this branch.
-- Every kind has a group; one that a later file adds goes to «theatre», so it is seen and never lost. A quantity that is not a number of pieces says its unit in the name.
create function case_file.from_operations(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select r.source, case when r.kind in ('surgeon', 'assistant', 'anaesthetist', 'nurse', 'other') then 'doctors' when r.kind in ('kit', 'extra', 'implant', 'rental') then 'supplies' else 'theatre' end,
      case r.kind when 'surgeon' then 'الجراح · ' when 'assistant' then 'مساعد الجراح · ' when 'anaesthetist' then 'طبيب التخدير · ' when 'nurse' then 'تمريض العمليات · ' when 'other' then 'فريق العمليات · ' when 'rental' then 'منظار مؤجَّر · ' else '' end
        || r.item || case when r.unit = 'دقيقة' then ' · بالدقيقة' else '' end || case when r.is_test and not a.is_test then ' · تجريبي' else '' end,
      '', r.qty, null::numeric, o.in_at, o.closed_by, 'coverage', null::integer
    from hospital.operations o join hospital.branches b on b.branch_id = o.branch_id and b.support_on join hospital.branch_services v on v.branch_id = o.branch_id and v.service = 'operations' and v.is_on
      cross join lateral hospital.operation_account(o.branch_id, o.id) with ordinality r(source, stay_id, kind, item, qty, unit, waits, ready, is_test, n)
   where o.branch_id = a.branch_id and o.stay_id = a.stay_id and o.closed_at is not null and r.ready order by o.in_at, o.id, r.n $$;

-- as in 20261231110000, and at its end the operations
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record; op record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام' else 'أُلغي من مصدره' end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
  -- the closed operations of the stay: each ready row once, through the one door
  for op in select x.* from case_file.from_operations(a) with ordinality x(ref, grp, name, detail, qty, unit_price, at, by_id, bearer, class_id, n)
      where not exists (select 1 from case_file.lines k where k.account_id = a.id and k.source = 'operation' and k.ref = x.ref and k.reverses is null and not k.reversed) order by x.n loop
    perform case_file.operation_line(a.stay_id, op.ref, op.name, op.grp, op.qty, null, op.at, op.by_id);
  end loop;
end $$;

-- as in 20261231110000, but it opens only the account of this stay: sync() calls it now, so it must not start another round
create or replace function case_file.operation_line(p_stay uuid, p_ref text, p_name text, p_group text, p_qty numeric, p_unit_price numeric, p_at timestamptz, p_by uuid, p_withdraw text default null) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; l case_file.lines; b uuid;
begin
  select y.branch_id into b from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id and s.case_on where y.id = p_stay;
  if not found then return null; end if;
  if coalesce(btrim(p_ref), '') = '' then raise exception 'مرجع العملية مطلوب'; end if;
  insert into case_file.accounts(branch_id, stay_id, patient_id, opened_at, is_test)
    select y.branch_id, y.id, y.patient_id, y.started_at, y.is_test or s.setup_mode from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id
     where y.id = p_stay and (y.ended_at is null or y.ended_at >= s.on_since) on conflict (stay_id) do nothing;
  select * into a from case_file.accounts where stay_id = p_stay for update; if not found then return null; end if;
  select * into l from case_file.lines where account_id = a.id and source = 'operation' and ref = p_ref and reverses is null and not reversed;
  if p_withdraw is not null then if l.id is not null then perform case_file.withdraw(a, l.id, p_by, p_withdraw); end if; return l.id; end if;
  if l.id is not null then return l.id; end if;
  perform hospital.pick(p_group, array['theatre', 'supplies', 'drugs', 'doctors', 'medical'], 'مجموعة البند غير معروفة');
  if p_qty is null or p_qty <= 0 or p_unit_price < 0 then raise exception 'العدد أو السعر غير صحيح'; end if;
  insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values (a.branch_id, a.id, 'operation', p_ref, p_group, p_name, p_qty, p_unit_price, round(p_qty * p_unit_price, 2), 'coverage', p_at, p_by) returning * into l;
  return l.id;
end $$;

revoke all on function case_file.from_operations(case_file.accounts) from public, anon, authenticated;
revoke all on function case_file.sync(uuid) from public, anon, authenticated;
revoke all on function case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text) from public, anon, authenticated;
-- grant-decision: case_file.from_operations
-- grant-decision: case_file.sync
-- grant-decision: case_file.operation_line
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing else changed', (select outside from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.oid::regprocedure::text !~ '^case_file\.(sync|operation_line|from_operations)\('
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'inside functions closed to clients', not bool_or(has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p where p.pronamespace in ('case_file'::regnamespace, 'hospital'::regnamespace);
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 3);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'oa-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'oa-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp on conflict do nothing;
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', coalesce((select u from tp where n = p)::text, ''), true), set_config('request.jwt.claims', coalesce(jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, ''), true), set_config('ssmpd.ro', '', true); end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; pic constant jsonb := jsonb_build_object('mime', 'image/jpeg', 'b64', encode(decode('ffd8ffe0', 'hex') || decode(repeat('07', 400), 'hex'), 'base64'));
  me uuid := (select a from tp where n = 2); p uuid; bed int; room int; g int; v uuid; op uuid; f uuid; i uuid; acc uuid; r jsonb; s text; m int; ward int;
begin
  -- an invented patient, added while nobody is signed in, on an invented bed, with an operation that has only its closing left
  perform set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '', true), set_config('ssmpd.ro', '', true);
  insert into public.patients(full_name, phone, age, branch_id) values ('مريض تجربة حساب العملية', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, z) returning id into p;
  select id into ward from inpatient.units where branch_id = z and code = 'emergency';
  insert into inpatient.beds(branch_id, unit_id, name, sort) values (z, ward, 'سرير تجربة حساب العملية', 999) returning id into bed;
  insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (z, p, 'stay', now() - interval '10 hours', now() + interval '1 day', 'د. تجربة', 'direct', 'insurance', true, true, me) returning id into v;
  insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (z, v, bed, now() - interval '10 hours', me);
  update hospital.branches set support_on = true where branch_id = z;
  insert into hospital.branch_services(branch_id, service, is_on, on_at) values (z, 'operations', true, now()) on conflict (branch_id, service) do update set is_on = true;
  insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (z, 'patient_accounts', (select a from tp where n = 1), me), (z, 'theatre_nurse', me, me);
  insert into hospital.op_guide(branch_id, name, category, minutes, updated_by) values (z, 'عملية تجربة الحساب', 'متوسطة', 60, me) returning id into g;
  select id into room from inpatient.beds where branch_id = z and kind = 'operating_room' and active order by id limit 1;
  insert into hospital.operations(branch_id, no, is_test, stay_id, patient_id, guide_id, name, category, room_id, starts_at, ends_at, minutes, surgeon, anaesthetist, anaesthesia, in_at, anaesthesia_at, incision_at, end_at, left_at, recovery_at, back_at, back_unit, created_by)
    values (z, 'تجربة-1', true, v, p, g, 'عملية تجربة الحساب', 'متوسطة', room, timestamptz '2001-01-01 10:00+02', timestamptz '2001-01-01 11:00+02', 60, 'د. تجربة 1', 'د. تجربة 2', 'general',
      now() - interval '5 hours', now() - interval '290 minutes', now() - interval '280 minutes', now() - interval '225 minutes', now() - interval '220 minutes', now() - interval '220 minutes', now() - interval '190 minutes', ward, me) returning id into op;
  insert into hospital.op_team(branch_id, op_id, role, name, by_id) values (z, op, 'surgeon', 'د. تجربة 1', me), (z, op, 'anaesthetist', 'د. تجربة 2', me);
  insert into hospital.op_items(branch_id, op_id, kind, name, qty, used, by_id) values (z, op, 'kit', 'صنف تجربة', 2, 2, me);
  insert into hospital.op_stages(branch_id, op_id, stage, lines, need, gauze, tools, samples, opened_by, done_at) values (z, op, 'in', '["بند"]', '{theatre_anaesthetist}', null, null, null, me, now()), (z, op, 'cut', '["بند"]', '{theatre_surgeon}', 1, 1, null, me, now()), (z, op, 'out', '["بند"]', '{theatre_surgeon}', 1, 1, 'none', me, now());
  f := hospital.file_add(z, 'operations', 'photo', 'ملف تجربة', pic, me);
  insert into hospital.op_forms(branch_id, op_id, kind, who, signs, file_id, by_id) values (z, op, 'surgery', 'patient', '{patient}', f, me), (z, op, 'anaesthesia', 'patient', '{patient}', f, me);

  insert into dry(step, ok, actual) values ('before the closing nothing is ready', not exists (select 1 from hospital.operation_account(z, op) where ready), null);
  perform pg_temp.me(2); r := public.hospital_operations_act(z, 'close', jsonb_build_object('op', op));
  insert into dry(step, ok, actual) values ('the operation closes while the account is off, and nothing is written', (select closed_at is not null from hospital.operations where id = op) and not exists (select 1 from case_file.accounts where stay_id = v), null);
  insert into dry(step, ok, actual) values ('the account is off: the door answers with nothing', case_file.operation_line(v, 'x', 'بند تجربة', 'theatre', 1, null, now(), me) is null, null);
  update case_file.branches set case_on = true where branch_id = z; update hospital.branch_services set is_on = false where branch_id = z and service = 'operations';
  perform pg_temp.me(1); r := public.case_file(z); acc := (select x->>'id' from jsonb_array_elements(r->'files') x where x->>'stay_id' = v::text)::uuid;
  insert into dry(step, ok, actual) values ('the operations service is off: the account opens, without a line of it', acc is not null and not exists (select 1 from case_file.lines where account_id = acc and source = 'operation'), null);
  update hospital.branch_services set is_on = true where branch_id = z and service = 'operations';
  r := public.case_file_one(z, acc); select count(*), string_agg(grp || ' ' || name || ' ' || trim_scale(qty), ' | ' order by id) into m, s from case_file.lines where account_id = acc and source = 'operation';
  insert into dry(step, ok, actual) values ('both on: every ready row arrived', m = 6 and m = (select count(*) from hospital.operation_account(z, op) where ready), s);
  insert into dry(step, ok, actual) select 'without a price, and it does not count', bool_and(amount is null and unit_price is null) and (r #>> '{sums,total}')::numeric = (select coalesce(sum(amount), 0) from case_file.lines where account_id = acc and source <> 'operation') and (r #>> '{sums,unpriced}')::int >= 6, r->>'sums' from case_file.lines where account_id = acc and source = 'operation';
  insert into dry(step, ok, actual) select 'in its group', string_agg(distinct grp, ',' order by grp) = 'doctors,supplies,theatre', string_agg(distinct grp, ',' order by grp) from case_file.lines where account_id = acc and source = 'operation';
  insert into dry(step, ok, actual) values ('the account of a test stay is marked as a test', (select is_test from case_file.accounts where id = acc), null);
  perform public.case_file(z), public.case_file_one(z, acc), case_file.operation_line(v, 'op:' || op || ':room', 'بند تجربة', 'theatre', 1, null, now(), me);
  insert into dry(step, ok, actual) select 'read again and sent again: nothing twice', count(*) = 6 and count(distinct ref) = 6, count(*)::text from case_file.lines where account_id = acc and source = 'operation';
  -- a row that still waited when the operation closed
  insert into hospital.op_items(branch_id, op_id, kind, name, qty, used, lot, supplier, needs_payer, payer_state, signed_at, by_id) values (z, op, 'implant', 'غرسة تجربة', 1, 1, 'تجربة', 'مورد تجربة', true, 'waiting', now(), me) returning id into i;
  perform public.case_file_one(z, acc); insert into dry(step, ok, actual) select 'a row that waits for the payer does not arrive', count(*) = 6, count(*)::text from case_file.lines where account_id = acc and source = 'operation';
  update hospital.op_items set payer_state = 'approved', payer_no = 'تجربة', payer_file = f, payer_by = me, payer_at = now() where id = i; perform public.case_file_one(z, acc), public.case_file_one(z, acc);
  insert into dry(step, ok, actual) select 'it arrives once after the answer', count(*) = 7 and count(*) filter (where ref = 'op:' || op || ':item:' || i and grp = 'supplies' and amount is null) = 1, count(*)::text from case_file.lines where account_id = acc and source = 'operation';
end $$;
-- the way back
-- >>> rollback >>>
set local lock_timeout = '5s';
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام' else 'أُلغي من مصدره' end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
end $$;
create or replace function case_file.operation_line(p_stay uuid, p_ref text, p_name text, p_group text, p_qty numeric, p_unit_price numeric, p_at timestamptz, p_by uuid, p_withdraw text default null) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; l case_file.lines; b uuid;
begin
  select y.branch_id into b from inpatient.stays y join case_file.branches s on s.branch_id = y.branch_id and s.case_on where y.id = p_stay;
  if not found then return null; end if;
  if coalesce(btrim(p_ref), '') = '' then raise exception 'مرجع العملية مطلوب'; end if;
  perform case_file.sync_branch(b);
  select * into a from case_file.accounts where stay_id = p_stay for update; if not found then return null; end if;
  select * into l from case_file.lines where account_id = a.id and source = 'operation' and ref = p_ref and reverses is null and not reversed;
  if p_withdraw is not null then if l.id is not null then perform case_file.withdraw(a, l.id, p_by, p_withdraw); end if; return l.id; end if;
  if l.id is not null then return l.id; end if;
  perform hospital.pick(p_group, array['theatre', 'supplies', 'drugs', 'doctors', 'medical'], 'مجموعة البند غير معروفة');
  if p_qty is null or p_qty <= 0 or p_unit_price < 0 then raise exception 'العدد أو السعر غير صحيح'; end if;
  insert into case_file.lines(branch_id, account_id, source, ref, grp, name, qty, unit_price, amount, bearer, at, by_id) values (a.branch_id, a.id, 'operation', p_ref, p_group, p_name, p_qty, p_unit_price, round(p_qty * p_unit_price, 2), 'coverage', p_at, p_by) returning * into l;
  return l.id;
end $$;
drop function case_file.from_operations(case_file.accounts);
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the way back everything is as before', (select everything from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'the lines that arrived stay', count(*) = 7, count(*)::text from case_file.lines where source = 'operation' and ref like 'op:%' and created_at = now();
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
