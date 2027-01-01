-- The summary of a hospital's support services
-- A dry run of 20261230240000_hospital_summary.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint hospital_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('hospital.summary_card(uuid,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital.access(uuid,text,text[])') is null then raise exception 'طبّق 20261230100000 الأول'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('summary', 'تشغيل المستشفى', 87);
insert into hospital.duties(code, name, services, sort) values ('admin_manager', 'المدير الإداري', '{summary}', 8803), ('medical_manager', 'المدير الطبي', '{summary}', 8701)
  on conflict (code) do update set services = hospital.duties.services || excluded.services;

-- the figures of one service, asked in text so that this function stands without the service's tables. null = that service is not on this server
create function hospital.summary_card(p_branch uuid, p_service text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q text; r jsonb;
begin
  q := case
    when p_service = 'security' and to_regclass('hospital.incidents') is not null then
      $q$ select jsonb_build_object('open', count(*), 'critical', count(*) filter (where severity = 'high')) from hospital.incidents where branch_id = $1 and closed_at is null $q$
    when p_service = 'housekeeping' and to_regprocedure('hospital.clean_list(uuid)') is not null then
      $q$ with l as materialized (select * from hospital.clean_list($1)), p as (select x.key, exists (select 1 from l where l.place_key = x.key and l.done_at is null) busy, exists (select 1 from l where l.place_key = x.key and l.done_at is null and l.kind in ('after_exit', 'after_case')) deep from hospital.clean_places($1) x where x.key like 'b:%')
          select jsonb_build_object('rooms', count(*), 'ready', count(*) filter (where not busy), 'deep', count(*) filter (where deep), 'minutes', (select round(avg(extract(epoch from done_at - asked_at) / 60)) from l where kind = 'after_exit' and hospital.day(done_at) = hospital.day(now()))) from p $q$
    when p_service = 'laundry' and to_regclass('hospital.linen_deliveries') is not null then
      $q$ select jsonb_build_object('condemned', coalesce(sum(condemned), 0), 'shortage', coalesce(sum(shortage), 0)) from hospital.linen_deliveries where branch_id = $1 and hospital.day(at) = hospital.day(now()) $q$
    when p_service = 'kitchen' and to_regclass('hospital.meal_lines') is not null then
      $q$ select jsonb_build_object('late', coalesce((select sum(x.qty) from hospital.meal_lines x join hospital.meal_sheets h on h.id = x.sheet_id where h.branch_id = $1 and h.day = hospital.day(now()) and hospital.meal_late($1, h.day, h.meal, x.state)), 0),
            'times', jsonb_array_length(coalesce(hospital.setting($1, 'kitchen_meal_times'), '[]')) = 3 and hospital.setting_int($1, 'kitchen_late_minutes') is not null, 'waste', coalesce((select sum(kg) from hospital.kitchen_waste where branch_id = $1 and hospital.day(at) = hospital.day(now())), 0), 'doctor', (select count(*) from hospital.hotel_orders where branch_id = $1 and state = 'doctor')) $q$
    when p_service = 'produce' and to_regprocedure('hospital.produce_prices(uuid)') is not null then
      $q$ select jsonb_build_object('high', count(*) filter (where alert), 'set', hospital.setting_int($1, 'produce_alert_percent') is not null, 'top', (select jsonb_build_object('name', name, 'over', over) from hospital.produce_prices($1) where alert order by over desc limit 1)) from hospital.produce_prices($1) $q$
    when p_service = 'supplies' and to_regprocedure('hospital.supply_left(integer)') is not null then
      $q$ with x as (select i.name, i.unit, hospital.supply_left(i.id) v, i.minimum m from hospital.supply_items i where i.branch_id = $1 and i.active and i.minimum is not null)
          select jsonb_build_object('low', count(*) filter (where v <= m), 'first', (select jsonb_build_object('name', name, 'left', v, 'unit', unit) from x where v <= m order by v / nullif(m, 0) nulls first, name limit 1)) from x $q$
    when p_service = 'waste' and to_regprocedure('hospital.waste_room(uuid)') is not null then
      $q$ select coalesce((select jsonb_build_object('weight', t.weight, 'unweighed', t.unweighed, 'must_leave', t.must_leave, 'alert_at', t.alert_at) from hospital.waste_room($1) t where t.kind is null), '{"weight":0}') || jsonb_build_object(
            'receipt', (select receipt_no from hospital.waste_disposals where branch_id = $1 order by created_at desc limit 1)) $q$
    when p_service = 'mortuary' and to_regclass('hospital.mortuary_cases') is not null then
      $q$ select jsonb_build_object('inside', count(*), 'oldest', min(in_at)) from hospital.mortuary_cases where branch_id = $1 and out_at is null $q$ end;
  if q is null then return null; end if;
  execute q into r using p_branch;
  return r;
exception when others then
  raise warning 'hospital.summary_card %: %', p_service, sqlerrm;                                            -- one service that fails does not close the page
  return '{"failed":true}';
end $$;
create function public.hospital_summary(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform hospital.access(p_branch, 'summary');
  return hospital.common(p_branch, 'summary') || jsonb_build_object('can', '{}'::jsonb, 'cards', (select coalesce(jsonb_agg(jsonb_build_object('service', x.code, 'name', x.name, 'open', x.mine, 'data', x.card) order by x.sort), '[]') from (
    select v.code, v.name, v.sort, d.mine, hospital.summary_card(p_branch, v.code) card from hospital.services v join hospital.branch_services w on w.service = v.code and w.branch_id = p_branch and w.is_on
      cross join lateral (select hospital.has_duty(p_branch, (select array_agg(z.code) from hospital.duties z where v.code = any(z.services))) mine) d where v.code <> 'summary' and (v.code <> 'mortuary' or d.mine) offset 0) x where x.card is not null));
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.summary_card
-- grant-decision: public.hospital_summary
revoke all on function public.hospital_summary(uuid, jsonb) from public, anon;
grant execute on function public.hospital_summary(uuid, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the hospital schema changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and(case when n.nspname = 'hospital' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital' or p.proname like 'hospital\_%';
insert into dry(step, ok, actual) select 'every branch is still switched off', not bool_or(support_on), count(*)::text from hospital.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 5);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hs-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hs-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 5 on conflict do nothing;   -- 5 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', (select u from tp where n = p)::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; r jsonb; m text := ''; i int;
begin
  for i in 1..5 loop perform pg_temp.me(i); m := m || pg_temp.refused(format('select public.hospital_summary(%L)', z)); end loop;
  insert into dry(step, ok, actual) values ('off: refused for everyone', m = '', m);
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on) select z, code, true from hospital.services; perform pg_temp.duty(1, 'medical_manager');
  perform pg_temp.me(1); r := public.hospital_summary(z);
  insert into dry(step, ok, actual) select 'a card for each service that is here, none failed', count(*) > 0 and bool_and(not c->'data' ? 'failed'), string_agg(c->>'service', ' ') from jsonb_array_elements(r->'cards') c;
  insert into dry(step, ok, actual) select 'no way in and no mortuary without a duty there', bool_and(not (c->>'open')::boolean and c->>'service' <> 'mortuary'), count(*)::text from jsonb_array_elements(r->'cards') c;
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account is refused', q = '', q from pg_temp.refused(format('select public.hospital_summary(%L)', z)) q;
end $$;
-- the way back
set local lock_timeout = '5s';
drop function public.hospital_summary(uuid, jsonb), hospital.summary_card(uuid, text);
delete from hospital.audit where service = 'summary'; update hospital.duties set services = array_remove(services, 'summary') where 'summary' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['summary']); delete from hospital.duties where services = array['summary'];
delete from hospital.branch_services where service = 'summary'; delete from hospital.services where code = 'summary';
notify pgrst, 'reload schema';
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
