-- Dry run for 20261224070000: ONE file, it contains the change. Everything ROLLS BACK. Run as postgres. No names, only ids of branches and
-- rows inside the transaction; the output is counts, differences and milliseconds.
begin;
set local lock_timeout = '3s';
create temp table _r(phase text, who text, q text, v text) on commit drop;
create temp table _t(phase text, who text, f text, ms text) on commit drop;
-- one account per (role, extra roles, number of assigned branches, has a picked branch)
create temp table _who on commit drop as
select distinct on (k.label) k.label as who, a.user_id, a.role, k.extra from public.admins a
  cross join lateral (select coalesce((select string_agg(e.role, '+' order by e.role) from public.admin_extra_roles e where e.admin_id = a.id), '') as extra) x
  cross join lateral (select x.extra, a.role || case when x.extra = '' then '' else '+' || x.extra end || ' · branches ' ||
    (select count(*) from public.admin_branches b where b.admin_id = a.id) || case when exists (select 1 from public.admin_active_branch y where y.admin_id = a.id) then ' · picked' else '' end as label) k
 where a.active and a.user_id is not null order by k.label, a.user_id;
insert into _who values ('no staff row', gen_random_uuid(), null, '');
create temp table _leads on commit drop as select distinct on (branch_id) id from public.leads order by branch_id, id;
create temp table _patients on commit drop as select distinct on (branch_id) id from public.patients order by branch_id, id;
do $$
declare a record; b uuid; l uuid; p uuid; v text;
begin
  for a in select who, user_id from _who loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    insert into _r values ('before', a.who, 'mine', public.my_branch_ids()::text), ('before', a.who, 'active', public.active_branch_id()::text),
      ('before', a.who, 'read', public.branch_read_ids()::text), ('before', a.who, 'patients', public.patient_branch_ids()::text), ('before', a.who, 'write', public.write_branch_id()::text);
    for b in select id from public.inventory_branches loop insert into _r values ('before', a.who, 'see ' || b, public.can_see_branch(b)::text); end loop;
    for l in select id from _leads loop insert into _r values ('before', a.who, 'lead ' || l, public.lead_in_scope(l)::text); end loop;
    for p in select id from _patients loop insert into _r values ('before', a.who, 'patient ' || p, public.patient_in_scope(p)::text); end loop;
  end loop;
end $$;
do $$
declare a record; f text; t timestamptz; n int := 20; i int;
begin
  for a in select distinct on (role) who, user_id from _who where role in ('reception', 'general_manager', 'super_admin') order by role, (extra <> ''), who loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    foreach f in array array['public.my_admin_id()', 'public.has_role(''reception'')', 'public.sees_all_branches()', 'public.my_branch_ids()',
        'public.active_branch_id()', 'public.branch_read_ids()', 'public.app_toasts_feed()', 'public.personal_home_inbox()'] loop
      begin
        execute 'select ' || f;   -- warm up: the first call of a connection also compiles and plans
        t := clock_timestamp();
        for i in 1 .. 3 loop execute 'select ' || f; end loop;
        insert into _t values ('before', a.who, f, round((extract(epoch from clock_timestamp() - t) * 1000 / 3)::numeric, 1)::text);
      exception when others then insert into _t values ('before', a.who, f, 'error ' || sqlstate);
      end;
    end loop;
  end loop;
end $$;
-- ===== the change =====
do $$
declare p text[];
begin
  foreach p slice 1 in array array[['my_branch_ids','7c8f0b4fee6b3b10414a36f489ba7674'], ['active_branch_id','f34c4faf3568f5588d4108e107c9af45'], ['branch_read_ids','89a942ac0222835ac2fa655f9ecae661'], ['patient_branch_ids','7f6d509a241a316209987904e6619f83']] loop
    if (select md5(btrim(regexp_replace(prosrc, '\s+', ' ', 'g'))) from pg_proc where oid = to_regprocedure('public.' || p[1] || '()')) is distinct from p[2] then
      raise exception 'public.%() is not the expected body: review before applying', p[1]; end if;
  end loop;
end $$;
create or replace function public.my_branch_ids() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare me uuid := public.my_admin_id();
begin
  if me is null then return '{}'::uuid[]; end if;
  if public.sees_all_branches() then return (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active); end if;
  return coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active
                    where ab.admin_id = me), array[public.default_branch_id()]);
end$fn$;
create or replace function public.active_branch_id() returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare me uuid := public.my_admin_id(); mine uuid[] := public.my_branch_ids(); picked uuid;
begin
  select a.branch_id into picked from public.admin_active_branch a where a.admin_id = me and a.branch_id = any(mine);
  return coalesce(picked, case when cardinality(mine) = 1 then mine[1] end);
end$fn$;
create or replace function public.branch_read_ids() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare one uuid;
begin
  if public.my_admin_id() is null then return null; end if;
  one := public.active_branch_id();
  if public.sees_all_branches() then return case when one is null then null else array[one] end; end if;
  return (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where one is null or x = one);
end$fn$;
create or replace function public.patient_branch_ids() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare one uuid;
begin
  if public.my_admin_id() is null then return null; end if;
  if public.has_role('super_admin') then one := public.active_branch_id(); return case when one is null then null else array[one] end; end if;
  if public.has_role('financial_manager') then return '{}'::uuid[]; end if;
  one := public.active_branch_id();
  return (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where one is null or x = one);
end$fn$;
-- ===== the same again =====
do $$
declare a record; b uuid; l uuid; p uuid; v text;
begin
  for a in select who, user_id from _who loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    insert into _r values ('after', a.who, 'mine', public.my_branch_ids()::text), ('after', a.who, 'active', public.active_branch_id()::text),
      ('after', a.who, 'read', public.branch_read_ids()::text), ('after', a.who, 'patients', public.patient_branch_ids()::text), ('after', a.who, 'write', public.write_branch_id()::text);
    for b in select id from public.inventory_branches loop insert into _r values ('after', a.who, 'see ' || b, public.can_see_branch(b)::text); end loop;
    for l in select id from _leads loop insert into _r values ('after', a.who, 'lead ' || l, public.lead_in_scope(l)::text); end loop;
    for p in select id from _patients loop insert into _r values ('after', a.who, 'patient ' || p, public.patient_in_scope(p)::text); end loop;
  end loop;
end $$;
do $$
declare a record; f text; t timestamptz; n int := 20; i int;
begin
  for a in select distinct on (role) who, user_id from _who where role in ('reception', 'general_manager', 'super_admin') order by role, (extra <> ''), who loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    foreach f in array array['public.my_admin_id()', 'public.has_role(''reception'')', 'public.sees_all_branches()', 'public.my_branch_ids()',
        'public.active_branch_id()', 'public.branch_read_ids()', 'public.app_toasts_feed()', 'public.personal_home_inbox()'] loop
      begin
        execute 'select ' || f;   -- warm up: the first call of a connection also compiles and plans
        t := clock_timestamp();
        for i in 1 .. 3 loop execute 'select ' || f; end loop;
        insert into _t values ('after', a.who, f, round((extract(epoch from clock_timestamp() - t) * 1000 / 3)::numeric, 1)::text);
      exception when others then insert into _t values ('after', a.who, f, 'error ' || sqlstate);
      end;
    end loop;
  end loop;
end $$;
select 'answers compared' as line, count(*)::text as value from _r where phase = 'before'
union all select 'answers different (must be 0)', count(*)::text from (select who, q, v from _r where phase = 'before' except all select who, q, v from _r where phase = 'after') d
union all select 'accounts compared', string_agg(who, ' | ' order by who) from _who
union all select 'rows after / before', (select count(*) from _r where phase = 'after')::text || ' / ' || (select count(*) from _r where phase = 'before')::text
union all select b.who || ' · ' || b.f || ' ms before -> after', b.ms || ' -> ' || a.ms from _t b join _t a on a.who = b.who and a.f = b.f and a.phase = 'after' where b.phase = 'before'
order by 1;
rollback;
