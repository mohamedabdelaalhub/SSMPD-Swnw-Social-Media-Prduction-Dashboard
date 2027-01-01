-- Live dry-run of 20261229500000_entity_level_base.sql and its rollback. Everything is undone at the end.
-- Real accounts are only read: what the branch functions answer for each of them before and after, compared and counted. Three invented accounts, a second branch of Swnw and a second
-- hospital exist inside this transaction only. The output says right or wrong and counts, never a name.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '5min';
create temp table _r(n serial, ok boolean, what text) on commit drop;
create function pg_temp.sign(x uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true); end $$;
create function pg_temp.answers() returns table(who uuid, a jsonb) language plpgsql as $$
declare r record; begin
  for r in select x.id, x.user_id from public.admins x where x.active and x.user_id is not null order by x.id loop
    perform pg_temp.sign(r.user_id); who := r.id;
    a := jsonb_build_array(public.my_branch_ids(), public.active_branch_id(), public.branch_read_ids(), public.patient_branch_ids(), public.write_branch_id(), public.sees_all_branches());
    return next;
  end loop; perform pg_temp.sign(null); end $$;
-- everything this file must leave alone: functions with their grants, policies, columns and rights of the tables
create function pg_temp.state() returns table(k text, h text) language sql as $$
  select 'f ' || n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')', md5(pg_get_functiondef(p.oid) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), ''))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and public.ro_wall_schema(n.nspname) and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  union all select 'p ' || schemaname || '.' || tablename || ' ' || policyname, md5(concat_ws('|', permissive, roles::text, cmd, qual, with_check)) from pg_policies
  union all select 'c ' || n.nspname || '.' || c.relname || '.' || a.attname, md5(concat_ws('|', format_type(a.atttypid, a.atttypmod), a.attnotnull, pg_get_expr(d.adbin, d.adrelid), c.relacl::text, a.attacl::text, c.relrowsecurity))
    from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
   where c.relkind in ('r', 'p', 'v') and a.attnum > 0 and not a.attisdropped and public.ro_wall_schema(n.nspname) $$;
create temp table _answers on commit drop as select * from pg_temp.answers();
create temp table _state on commit drop as select * from pg_temp.state();
create temp table _branches on commit drop as select id, md5(b::text) h from public.inventory_branches b;
create temp table _settings on commit drop as select branch_id, md5(s::text) h, (select count(*) from public.branch_settings) n from public.branch_settings s;
create temp table _wall on commit drop as select public.ro_wall_missing() n;

-- >>> body 20261229500000_entity_level_base >>>
do $$ begin
  if to_regclass('public.org_entities') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.branch_settings') is null or to_regclass('clinic_finance.branch_list') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.ro_wall_schema(text)') is null then raise exception 'مكونات الفروع غير مكتملة'; end if;
end $$;

-- ───────────────────────── entities ─────────────────────────
create table public.org_entities (
  id uuid primary key default gen_random_uuid(),
  name_ar text not null unique check (length(btrim(name_ar)) between 2 and 120),
  kind text not null check (kind in ('clinic', 'hospital', 'management')),
  sort integer not null default 50,
  created_at timestamptz not null default now()
);
alter table public.org_entities enable row level security;
revoke all on public.org_entities from public, anon, authenticated;

create table public.group_access (
  admin_id uuid primary key references public.admins(id),
  mode text not null check (mode in ('manage', 'follow')),
  granted_by uuid references public.admins(id), granted_at timestamptz not null default now()
);
alter table public.group_access enable row level security;
revoke all on public.group_access from public, anon, authenticated;

insert into public.org_entities(name_ar, kind, sort) values ('سونو', 'clinic', 1), ('زمزم', 'hospital', 2), ('إدارة المجموعة', 'management', 3);
alter table public.branch_settings add column entity_id uuid references public.org_entities(id) on delete restrict;
update public.branch_settings s set entity_id = e.id from public.org_entities e
 where e.kind = case when s.is_default then 'clinic' when s.kind = 'group_office' then 'management' when s.doc_prefix = 'ZM' then 'hospital' end;
do $$ begin
  if exists (select 1 from public.branch_settings where entity_id is null) then raise exception 'فرع له إعدادات ولم يُحدد كيانه. لم يُطبَّق شيء'; end if;
end $$;
alter table public.branch_settings alter column entity_id set not null;
create index branch_settings_entity on public.branch_settings(entity_id);

-- ───────────────────────── the entity comes from the branch ─────────────────────────
create function public.entity_of(p_branch uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select entity_id from public.branch_settings where branch_id = p_branch $$;

create function public.entity_branches(p_branch uuid) returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(s.branch_id order by s.sort, s.branch_id), '{}') from public.branch_settings s where s.entity_id = public.entity_of(p_branch) $$;

create function public.my_entity_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(distinct s.entity_id), '{}') from public.branch_settings s where s.branch_id = any(public.my_branch_ids()) $$;

create function public.group_access_mode() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select mode from public.group_access where admin_id = public.my_admin_id() $$;

revoke all on function public.entity_of(uuid), public.entity_branches(uuid), public.my_entity_ids(), public.group_access_mode() from public, anon, authenticated;
-- grant-decision: public.entity_branches
-- grant-decision: public.my_entity_ids
-- grant-decision: public.group_access_mode

-- ───────────────────────── the register ─────────────────────────
create table public.branch_rules (
  table_name text primary key check (table_name ~ '^[^.]+[.].+$'),
  rule text not null check (rule in ('entity', 'branch', 'parent', 'workspace', 'shared', 'technical', 'debt')),
  note text not null default '' check (length(note) <= 300),
  updated_at timestamptz not null default now(),
  check (rule <> 'shared' or length(btrim(note)) >= 3)
);
alter table public.branch_rules enable row level security;
revoke all on public.branch_rules from public, anon, authenticated;

-- every table of the app, by its full name
create function public.branch_rule_tables() returns table(table_name text, table_oid oid) language sql stable security definer set search_path = pg_catalog, public as $$
  select n.nspname || '.' || c.relname, c.oid from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where c.relkind in ('r', 'p') and not c.relispartition and public.ro_wall_schema(n.nspname) $$;

create function public.branch_rule_set(p_table text, p_rule text, p_note text default '') returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from public.branch_rule_tables() t where t.table_name = p_table) then raise exception 'الجدول % غير موجود', p_table; end if;
  insert into public.branch_rules(table_name, rule, note) values (p_table, p_rule, coalesce(p_note, ''))
    on conflict (table_name) do update set rule = excluded.rule, note = excluded.note, updated_at = now();
end $$;

create function public.branch_rule_missing() returns integer language sql stable security definer set search_path = pg_catalog, public as $$
  select count(*)::integer from public.branch_rule_tables() t where not exists (select 1 from public.branch_rules r where r.table_name = t.table_name) $$;

create function public.branch_rule_report() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
    'missing', (select coalesce(jsonb_agg(t.table_name order by t.table_name), '[]') from public.branch_rule_tables() t where not exists (select 1 from public.branch_rules r where r.table_name = t.table_name)),
    'gone', (select coalesce(jsonb_agg(r.table_name order by r.table_name), '[]') from public.branch_rules r where not exists (select 1 from public.branch_rule_tables() t where t.table_name = r.table_name)),
    'rules', (select coalesce(jsonb_object_agg(x.rule, x.n), '{}') from (select rule, count(*) n from public.branch_rules group by rule) x),
    'branches_undecided', (select coalesce(jsonb_agg(b.id order by b.id), '[]') from public.inventory_branches b where public.entity_of(b.id) is null),
    'entities_without_branch', (select coalesce(jsonb_agg(e.id order by e.id), '[]') from public.org_entities e where not exists (select 1 from public.branch_settings s where s.entity_id = e.id)),
    'accounts_without_branch', (select count(*) from public.admins a where a.active and not exists (select 1 from public.admin_branches ab where ab.admin_id = a.id))) $$;

revoke all on function public.branch_rule_tables(), public.branch_rule_set(text, text, text), public.branch_rule_missing(), public.branch_rule_report() from public, anon, authenticated;
grant execute on function public.branch_rule_missing(), public.branch_rule_report() to service_role;
-- grant-decision: public.branch_rule_set
-- grant-decision: public.branch_rule_report

insert into public.branch_rules(table_name, rule)
select t.table_name, case
    when exists (select 1 from pg_attribute a where a.attrelid = t.table_oid and a.attname = 'branch_id' and not a.attisdropped) then 'branch'
    when exists (select 1 from pg_attribute a where a.attrelid = t.table_oid and a.attname = 'workspace_id' and not a.attisdropped) then 'workspace'
    when t.table_name ~ '_saved(_defs)?$' then 'technical' else 'debt' end
  from public.branch_rule_tables() t;
select public.branch_rule_set('public.org_entities', 'shared', 'the list of entities');
select public.branch_rule_set('public.group_access', 'shared', 'people of the group');
select public.branch_rule_set('public.branch_rules', 'technical');

-- the new tables take the supervisor write wall (20261218610000)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body 20261229500000_entity_level_base <<<

insert into _r(ok, what) select not exists (select * from _state except select * from pg_temp.state()), 'no existing function, grant, policy or column changed';
insert into _r(ok, what) select (select array_agg(distinct x order by x) from (select case when k like 'f %' then split_part(k, '(', 1) when k like 'c %' then regexp_replace(k, '[.][^.]+$', '') else k end x from (select k from pg_temp.state() except select k from _state) q) y)
  = (select array_agg(x order by x) from (select 'f public.' || f x from unnest(array['entity_of', 'entity_branches', 'my_entity_ids', 'group_access_mode', 'branch_rule_tables', 'branch_rule_set', 'branch_rule_missing', 'branch_rule_report']) f
      union all select 'c public.' || t from unnest(array['org_entities', 'group_access', 'branch_rules', 'branch_settings']) t) q), 'only the objects of this file are new';
insert into _r(ok, what) select not exists ((select * from _answers except select * from pg_temp.answers()) union all (select * from pg_temp.answers() except select * from _answers)),
  'the branch functions answer the same for each of ' || (select count(*) from _answers) || ' active accounts';
insert into _r(ok, what) select not exists ((select * from _branches except select id, md5(b::text) from public.inventory_branches b) union all (select id, md5(b::text) from public.inventory_branches b except select * from _branches)), 'every branch row is as it was';
insert into _r(ok, what) select (select count(*) from public.org_entities) = 3 and (select count(distinct entity_id) from public.branch_settings) = 3 and (select count(*) from public.branch_settings) = 3, 'three entities, one branch with settings in each';
insert into _r(ok, what) select e.kind = 'clinic', 'the default branch belongs to the clinic entity' from public.org_entities e where e.id = public.entity_of(public.default_branch_id());
insert into _r(ok, what) select count(*) = 0, 'the group list is empty' from public.group_access;
insert into _r(ok, what) select public.branch_rule_missing() = 0 and (public.branch_rule_report()->'gone') = '[]', 'every table has a row in the register';
insert into _r(ok, what) select jsonb_array_length(public.branch_rule_report()->'branches_undecided') = (select count(*) from public.inventory_branches b where not exists (select 1 from public.branch_settings s where s.branch_id = b.id)),
  'a branch without settings is reported as undecided: ' || jsonb_array_length(public.branch_rule_report()->'branches_undecided');
insert into _r(ok, what) select bool_and(public.entity_of(b.id) is null and public.entity_branches(b.id) = '{}'), 'and has no entity, not a default one' from public.inventory_branches b where not exists (select 1 from public.branch_settings s where s.branch_id = b.id) having count(*) > 0;
insert into _r(ok, what) select public.entity_of(null) is null and public.entity_branches(null) = '{}' and public.entity_of(gen_random_uuid()) is null, 'no branch, or an unknown one: no entity';
insert into _r(ok, what) select (select n from _wall) = public.ro_wall_missing(), 'the new tables have the write wall';
insert into _r(ok, what) select bool_and(not has_table_privilege(ro, t, 'select, insert, update, delete')), 'the app has no right on the new tables' from unnest(array['anon', 'authenticated']) ro, unnest(array['public.org_entities', 'public.group_access', 'public.branch_rules']) t;
insert into _r(ok, what) select bool_and(not has_function_privilege(ro, p.oid, 'execute')), 'nor on the new functions' from unnest(array['anon', 'authenticated']) ro, pg_proc p
  where p.pronamespace = 'public'::regnamespace and p.proname in ('entity_of', 'entity_branches', 'my_entity_ids', 'group_access_mode', 'branch_rule_tables', 'branch_rule_set', 'branch_rule_missing', 'branch_rule_report');

-- the rollback is exact (tried and undone, so the rest runs on the applied file)
do $exact$ begin
  execute $roll$
-- >>> rollback 20261229500000_entity_level_base >>>
do $$ begin
  if to_regclass('public.org_entities') is null then raise exception 'الملف غير مطبق'; end if;
  if exists (select 1 from public.group_access) or (select count(*) from public.org_entities) <> 3 or exists (select 1 from public.branch_settings group by entity_id having count(*) > 1)
    then raise exception 'سُجلت كيانات أو فروع أو صلاحيات بعد هذا الملف. لا يمكن الرجوع تلقائيًا'; end if;
  if exists (select 1 from public.branch_rules r where r.updated_at > (select min(created_at) from public.org_entities))
    then raise exception 'سُجلت قرارات جداول بعد هذا الملف. لا يمكن الرجوع تلقائيًا'; end if;
end $$;
drop function public.branch_rule_report();
drop function public.branch_rule_missing();
drop function public.branch_rule_set(text, text, text);
drop function public.branch_rule_tables();
drop table public.branch_rules;
drop function public.group_access_mode();
drop function public.my_entity_ids();
drop function public.entity_branches(uuid);
drop function public.entity_of(uuid);
drop table public.group_access;
alter table public.branch_settings drop column entity_id;
drop table public.org_entities;
-- <<< rollback 20261229500000_entity_level_base <<<
$roll$;
  raise exception using errcode = 'ZZ001', message = (not exists ((select * from _state except select * from pg_temp.state()) union all (select * from pg_temp.state() except select * from _state))
    and not exists ((select * from _settings except select branch_id, md5(s::text), (select count(*) from public.branch_settings) from public.branch_settings s)))::text;
exception when sqlstate 'ZZ001' then insert into _r(ok, what) values (sqlerrm = 'true', 'the rollback puts everything back exactly'); end $exact$;

-- a second branch of Swnw and a second hospital, by rows only
create temp table _v(k text primary key, v uuid) on commit drop;
do $s$
declare d uuid := public.default_branch_id(); b2 uuid; h2 uuid; e2 uuid; z uuid; x record; a uuid; u uuid;
begin
  insert into public.inventory_branches(name) values ('فرع تجربة ثاني ' || left(gen_random_uuid()::text, 8)) returning id into b2;
  insert into public.branch_settings(branch_id, sort, entity_id) values (b2, 90, public.entity_of(d));
  insert into public.org_entities(name_ar, kind) values ('مستشفى تجربة ثانية ' || left(gen_random_uuid()::text, 8), 'hospital') returning id into e2;
  insert into public.inventory_branches(name) values ('فرع مستشفى تجربة ' || left(gen_random_uuid()::text, 8)) returning id into h2;
  insert into public.branch_settings(branch_id, sort, entity_id) values (h2, 91, e2);
  select s.branch_id into strict z from public.branch_settings s join public.org_entities e on e.id = s.entity_id where e.kind = 'hospital' and s.branch_id <> h2;
  insert into _v values ('d', d), ('b2', b2), ('h2', h2), ('z', z), ('e2', e2);
  for x in select * from (values ('b2', b2), ('h2', h2), ('z', z)) q(k, b) loop
    a := gen_random_uuid(); u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'elb-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(id, user_id, name, email, role, active) values (a, u, 'تجربة ' || x.k || ' (rollback)', 'elb-' || left(u::text, 8) || '@invalid.test', 'designer', true);
    insert into public.admin_branches(admin_id, branch_id) values (a, x.b);
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;
end $s$;
create function pg_temp.v(p text) returns uuid language sql as $$ select v from _v where k = p $$;
create function pg_temp.mine(p text) returns uuid[] language plpgsql as $$ declare x uuid[]; begin perform pg_temp.sign(pg_temp.v('u.' || p)); x := public.my_entity_ids(); perform pg_temp.sign(null); return x; end $$;
insert into _r(ok, what) select public.entity_of(pg_temp.v('b2')) = public.entity_of(pg_temp.v('d')) and public.entity_branches(pg_temp.v('d')) = array[pg_temp.v('d'), pg_temp.v('b2')] and public.entity_branches(pg_temp.v('b2')) = public.entity_branches(pg_temp.v('d')),
  'the second branch is in the same entity, and each of the two sees both';
insert into _r(ok, what) select public.entity_branches(pg_temp.v('h2')) = array[pg_temp.v('h2')] and public.entity_branches(pg_temp.v('z')) = array[pg_temp.v('z')] and public.entity_of(pg_temp.v('h2')) not in (public.entity_of(pg_temp.v('z')), public.entity_of(pg_temp.v('d'))),
  'the second hospital is an entity alone, and the first hospital does not grow';
insert into _r(ok, what) select not exists (select 1 from public.branch_settings a, public.branch_settings b where a.entity_id <> b.entity_id and (b.branch_id = any(public.entity_branches(a.branch_id)) or a.branch_id = any(public.entity_branches(b.branch_id)))), 'no branch appears in another entity';
insert into _r(ok, what) select pg_temp.mine('b2') = array[public.entity_of(pg_temp.v('d'))] and pg_temp.mine('h2') = array[pg_temp.v('e2')] and pg_temp.mine('z') = array[public.entity_of(pg_temp.v('z'))], 'a person tied to one branch has that one entity';
do $g$ declare m text; n text; begin
  insert into public.group_access(admin_id, mode) values (pg_temp.v('a.h2'), 'follow');
  perform pg_temp.sign(pg_temp.v('u.h2')); m := public.group_access_mode(); perform pg_temp.sign(pg_temp.v('u.z')); n := public.group_access_mode();
  insert into _r(ok, what) values (m = 'follow' and n is null and public.my_entity_ids() = array[public.entity_of(pg_temp.v('z'))], 'group access is read for its own person only, and opens nothing by itself');
  perform pg_temp.sign(null); n := public.group_access_mode(); insert into _r(ok, what) values (n is null and public.my_entity_ids() = '{}', 'nobody signed in: no entity'); end $g$;
do $g$ declare n int := 0; begin
  begin insert into public.branch_settings(branch_id, sort) select b.id, 92 from public.inventory_branches b where not exists (select 1 from public.branch_settings s where s.branch_id = b.id) union all select null, 92 limit 1; exception when not_null_violation then n := n + 1; end;
  begin delete from public.org_entities where id = pg_temp.v('e2'); exception when foreign_key_violation or restrict_violation then n := n + 1; end;
  begin perform public.branch_rule_set('public.no_such_table', 'branch'); exception when raise_exception then n := n + 1; end;
  begin perform public.branch_rule_set('public.admins', 'shared'); exception when check_violation then n := n + 1; end;
  begin perform public.branch_rule_set('public.admins', 'other'); exception when check_violation then n := n + 1; end;
  insert into _r(ok, what) values (n = 5, 'refused: settings without an entity, an entity in use, an unknown table, shared without a note, an unknown rule: ' || n || ' of 5'); end $g$;
create table public.elb_new_table(id int);
insert into _r(ok, what) select public.branch_rule_missing() = 1 and public.branch_rule_report()->'missing' = '["public.elb_new_table"]', 'a new table without a rule is counted and named';
select public.branch_rule_set('public.elb_new_table', 'branch');
insert into _r(ok, what) select public.branch_rule_missing() = 0, 'and is settled by its rule';
drop table public.elb_new_table;
insert into _r(ok, what) select public.branch_rule_report()->'gone' = '["public.elb_new_table"]', 'a table that is gone is named too';

select n, case when ok then 'PASS' when ok is null then 'FAIL (null)' else 'FAIL' end result, what from _r
union all select 1000, 'INFO', 'register: ' || (public.branch_rule_report()->'rules')::text order by 1;
rollback;
