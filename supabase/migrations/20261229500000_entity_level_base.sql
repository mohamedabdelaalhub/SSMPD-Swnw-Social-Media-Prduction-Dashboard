-- The entity level: group -> entity -> branch, and a register that says at which level each table lives (owner 2026-12-29). A draft until the owner's separate word.
-- Groundwork only. No existing function, policy, grant or answer changes, and no existing function calls anything here.
--   public.org_entities            the entities. Later ones are rows, not code.
--   branch_settings.entity_id      each branch with settings belongs to one entity. A branch without settings keeps its row as it is and has no entity.
--   public.group_access            people who manage or follow more than one entity. Created EMPTY: who they are is the owner's decision.
--   entity_of(branch), entity_branches(branch), my_entity_ids(), group_access_mode(): the entity always comes from the branch. No branch, or one without settings, has no entity
--     (null or an empty list), never a default one. They are not granted to the app: the step that first uses one grants it.
--   public.branch_rules            one row per table: entity, branch, parent, workspace, shared, technical, or debt = it existed before the register and is not decided yet.
--     Filled here from the structure itself. branch_rule_set() writes a decision, branch_rule_missing() counts the tables without a row, branch_rule_report() gives the details.
--     A migration that creates a table calls branch_rule_set() for it (tests/branch-rules-guard.mjs).
-- Rollback: supabase/rollbacks/20261229500000_entity_level_base.rollback.sql. PGlite: tests/entity-level-base-sql.cjs. Live dry-run: tests/entity-level-base-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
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
-- <<< body
notify pgrst, 'reload schema';
commit;
