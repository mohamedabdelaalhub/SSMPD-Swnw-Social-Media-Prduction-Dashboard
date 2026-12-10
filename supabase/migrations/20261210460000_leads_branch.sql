-- Leads per branch — step B1 (owner 2026-12-10: «كل فرع لوحده ف الليدز والشات بوت والاسعار» + on Zamzam's screenshots «الحاجات دي كلها
-- المفروض ما تظهرش في زمزم»):
--   1) public.leads.branch_id (→ public.inventory_branches). Every existing lead = Sono through the column default at ADD time — no UPDATE, so
--      none of the leads triggers (field / status log, booking stamp, credit) fire and every other column stays byte-identical. The default
--      stays public.default_branch_id(): every ingest path that exists today (webhooks, forms, reception, agents) keeps creating Sono leads.
--   2) BEFORE INSERT / UPDATE OF branch_id trigger lead_aa_branch_stamp: insert only into a branch the person may see (sees-all or one of
--      my_branch_ids(); the Sono default for an account without Sono → their own branch; service unrestricted); a lead's branch never changes.
--   3) public.branch_read_ids() — the branches the signed-in person reads now (generic, not patients): no admin → null (no limit);
--      sees-all (owners + financial manager, #1330) → every branch with «كل الفروع», else the picked branch; everyone else → their own
--      branch(es) narrowed by the picked branch. public.lead_in_scope(lead) reads it.
--   4) RESTRICTIVE RLS policy «leads_branch_scope» on public.leads and every public.lead_* table with a lead_id column (listed at apply time
--      in public.leads_branch_scope_tables). Today every lead is Sono and every account sees Sono → no visible change.
-- The leads Edge functions (service role) filter by branch_read_ids() in their own PR changes (leads-list in this PR).
-- Rollback: supabase/rollbacks/20261210460000_leads_branch.rollback.sql — live dry-run: tests/leads-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'branch_id')
     or to_regclass('public.leads_branch_scope_tables') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.active_branch_id()') is null
     or to_regprocedure('public.sees_all_branches()') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
end $$;

create table public.leads_branch_scope_tables (table_name text primary key);
alter table public.leads_branch_scope_tables enable row level security;
revoke all on public.leads_branch_scope_tables from public, anon, authenticated;

alter table public.leads add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table public.leads alter column branch_id set default public.default_branch_id();
create index leads_branch_idx on public.leads(branch_id);
comment on column public.leads.branch_id is 'فرع الليد — كل فرع ليه الليدز بتوعه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';

create function public.branch_read_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when public.my_admin_id() is null then null
    when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
    else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id())
  end $$;
create function public.lead_in_scope(p_lead uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.leads l, (select public.branch_read_ids() ids) s where l.id = p_lead and (s.ids is null or l.branch_id = any(s.ids))) $$;
revoke all on function public.branch_read_ids(), public.lead_in_scope(uuid) from public, anon;
grant execute on function public.branch_read_ids(), public.lead_in_scope(uuid) to authenticated;

create function public.leads_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع الليد مايتغيرش' using errcode = '42501'; end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.sees_all_branches() or new.branch_id = any(public.my_branch_ids())) then
    if new.branch_id = public.default_branch_id() and cardinality(public.my_branch_ids()) > 0 then new.branch_id := (public.my_branch_ids())[1];
    else raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
revoke all on function public.leads_branch_stamp() from public, anon, authenticated;
create trigger lead_aa_branch_stamp before insert or update of branch_id on public.leads for each row execute function public.leads_branch_stamp();

create policy leads_branch_scope on public.leads as restrictive for all to authenticated
  using ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]))
  with check ((select public.branch_read_ids()) is null or branch_id = any((select public.branch_read_ids())::uuid[]));
insert into public.leads_branch_scope_tables values ('leads');

do $$ declare t text; begin
  for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'lead\_%' and c.relrowsecurity
              and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'lead_id' and a.atttypid = 'uuid'::regtype and not a.attisdropped)
            order by 1 loop
    execute format('create policy leads_branch_scope on public.%I as restrictive for all to authenticated
      using ((select public.branch_read_ids()) is null or lead_id is null or public.lead_in_scope(lead_id))
      with check ((select public.branch_read_ids()) is null or lead_id is null or public.lead_in_scope(lead_id))', t);
    insert into public.leads_branch_scope_tables values (t);
  end loop;
end $$;
commit;
