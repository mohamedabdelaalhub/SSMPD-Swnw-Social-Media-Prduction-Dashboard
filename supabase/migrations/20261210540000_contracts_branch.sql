-- Contracts per branch — step B2-1 (owner 2026-12-10: «كل فرع لوحده ف الليدز والشات بوت والاسعار» + «جهات التعاقد … لكل فرع»):
--   1) public.contracting_entities.branch_id (→ public.inventory_branches). Every existing entity = Sono through the column default at ADD time —
--      no UPDATE, so no trigger fires and every other column stays byte-identical. Then the default becomes public.write_branch_id(): a new
--      entity goes to the branch the person writes to now (Sono for everyone today).
--   2) BEFORE INSERT / UPDATE OF branch_id trigger contracting_aa_branch_stamp: only a branch the person may see; an entity's branch never changes.
--   3) public.contracting_entity_in_scope / contracting_agreement_in_scope / contracting_contract_in_scope — read with public.branch_read_ids()
--      (20261210460000): the person reads now only the entities of the branch picked (owners «كل الفروع» → all).
--   4) RESTRICTIVE RLS policy «contracts_branch_scope» on contracting_entities and on every public contracting_* / contract_* table whose column
--      has a real FOREIGN KEY to contracting_entities, contracting_agreements or contracting_entity_contracts (found at apply time and listed in
--      public.contracts_branch_scope_tables). A null link passes (as today). Every entity is Sono today and every account reads Sono → no change.
-- Definer RPCs (75 found live 2026-12-10) are NOT changed here — they come in their own small PRs (B2-2…).
-- Rollback: supabase/rollbacks/20261210540000_contracts_branch.rollback.sql — live dry-run: tests/contracts-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'contracting_entities' and column_name = 'branch_id')
     or to_regclass('public.contracts_branch_scope_tables') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.write_branch_id()') is null
     or to_regclass('public.contracting_entities') is null or to_regclass('public.contracting_agreements') is null
     or to_regclass('public.contracting_entity_contracts') is null
    then raise exception 'محتاج 20261210460000_leads_branch وجداول التعاقدات الأول'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
end $$;

create table public.contracts_branch_scope_tables (table_name text not null, column_name text not null, via text not null, primary key (table_name, column_name));
alter table public.contracts_branch_scope_tables enable row level security;
revoke all on public.contracts_branch_scope_tables from public, anon, authenticated;

alter table public.contracting_entities add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table public.contracting_entities alter column branch_id set default public.write_branch_id();
create index contracting_entities_branch_idx on public.contracting_entities(branch_id);
comment on column public.contracting_entities.branch_id is 'فرع جهة التعاقد — كل فرع ليه جهاته (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';

create function public.contracting_entity_in_scope(p_entity uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_entities e, (select public.branch_read_ids() ids) s
                  where e.id = p_entity and (s.ids is null or e.branch_id = any(s.ids))) $$;
create function public.contracting_agreement_in_scope(p_agreement uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_agreements a where a.id = p_agreement and (a.entity_id is null or public.contracting_entity_in_scope(a.entity_id))) $$;
create function public.contracting_contract_in_scope(p_contract uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_entity_contracts c where c.id = p_contract and (c.entity_id is null or public.contracting_entity_in_scope(c.entity_id))) $$;
revoke all on function public.contracting_entity_in_scope(uuid), public.contracting_agreement_in_scope(uuid), public.contracting_contract_in_scope(uuid) from public, anon;
grant execute on function public.contracting_entity_in_scope(uuid), public.contracting_agreement_in_scope(uuid), public.contracting_contract_in_scope(uuid) to authenticated;

create function public.contracting_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع جهة التعاقد مايتغيرش' using errcode = '42501'; end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.write_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.sees_all_branches() or new.branch_id = any(public.my_branch_ids())) then
    raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function public.contracting_branch_stamp() from public, anon, authenticated;
create trigger contracting_aa_branch_stamp before insert or update of branch_id on public.contracting_entities for each row execute function public.contracting_branch_stamp();

create policy contracts_branch_scope on public.contracting_entities as restrictive for all to authenticated
  using ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]))
  with check ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]));
insert into public.contracts_branch_scope_tables values ('contracting_entities', 'branch_id', 'own');

-- every public contracting_* / contract_* table with RLS whose column has a real FK to an entity / agreement / contract — one column per table,
-- the entity link first (direct), then the agreement, then the contract
do $$ declare r record; fnn text; begin
  for r in
    select distinct on (c.relname) c.relname tbl, a.attname col,
           case f.confrelid when 'public.contracting_entities'::regclass then 'contracting_entities' when 'public.contracting_agreements'::regclass
                            then 'contracting_agreements' else 'contracting_entity_contracts' end target
      from pg_constraint f join pg_class c on c.oid = f.conrelid join pg_namespace n on n.oid = c.relnamespace
      join pg_attribute a on a.attrelid = c.oid and a.attnum = f.conkey[1]
     where f.contype = 'f' and cardinality(f.conkey) = 1 and n.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity
       and (c.relname like 'contracting\_%' or c.relname like 'contract\_%') and c.relname <> 'contracting_entities'
       and f.confrelid in ('public.contracting_entities'::regclass, 'public.contracting_agreements'::regclass, 'public.contracting_entity_contracts'::regclass)
     order by c.relname, case f.confrelid when 'public.contracting_entities'::regclass then 1 when 'public.contracting_agreements'::regclass then 2 else 3 end, a.attname
  loop
    fnn := case r.target when 'contracting_entities' then 'contracting_entity_in_scope' when 'contracting_agreements' then 'contracting_agreement_in_scope'
                         else 'contracting_contract_in_scope' end;
    execute format('create policy contracts_branch_scope on public.%I as restrictive for all to authenticated
      using ((select public.branch_read_ids()) is null or %2$I is null or public.%3$I(%2$I))
      with check ((select public.branch_read_ids()) is null or %2$I is null or public.%3$I(%2$I))', r.tbl, r.col, fnn);
    insert into public.contracts_branch_scope_tables values (r.tbl, r.col, r.target);
  end loop;
end $$;
commit;
