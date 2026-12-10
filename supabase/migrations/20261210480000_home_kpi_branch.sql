-- Bell 🔔 staff-KPI alerts per branch (owner 2026-12-10: «ليه اشعارات الحجوزات في سونو بتظهر في زمزم» — live read 2026-12-10: both owners on
-- Zamzam got 20 «kpi» items each, all about Sono staff). public.personal_home_inbox() (super_admin / general_manager part) listed every
-- public.staff_kpi_alerts row. Each alert belongs to a staff member (admin_id → public.admin_branches; no row = the default branch, Sono), so it
-- is now listed only when that person works in a branch the reader reads now (public.branch_read_ids(), 20261210460000): Zamzam picked →
-- Zamzam staff only; Sono → unchanged; «كل الفروع» → all. Every live alert is Sono staff → byte-identical for Sono and «كل الفروع».
-- One exact anchored patch (exactly one function, one occurrence; previous body saved) + public.staff_in_scope(admin). Nothing else changes:
-- tasks / content / supplies / decisions are personal and untouched.
-- Rollback: supabase/rollbacks/20261210480000_home_kpi_branch.rollback.sql — live dry-run: tests/home-kpi-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.home_kpi_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regclass('public.admin_branches') is null or to_regclass('public.staff_kpi_alerts') is null
    then raise exception 'محتاج 20261210460000_leads_branch (branch_read_ids) الأول'; end if;
end $$;

create table public.home_kpi_branch_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table public.home_kpi_branch_saved_defs enable row level security;
revoke all on public.home_kpi_branch_saved_defs from public, anon, authenticated;

create function public.staff_in_scope(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select s.ids is null or exists (select 1 from unnest(coalesce(nullif((select array_agg(ab.branch_id) from public.admin_branches ab where ab.admin_id = p_admin), '{}'),
                                                                array[public.default_branch_id()])) x where x = any(s.ids))
    from (select public.branch_read_ids() ids) s $$;
revoke all on function public.staff_in_scope(uuid) from public, anon;
grant execute on function public.staff_in_scope(uuid) to authenticated;

do $$
declare a constant text := 'from public.staff_kpi_alerts a where a.created_at > now()-interval ''21 days'' order by';
  b constant text := 'from public.staff_kpi_alerts a where a.created_at > now()-interval ''21 days'' and public.staff_in_scope(a.admin_id) order by';
  f regprocedure; d text; n int;
begin
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname not in ('pg_catalog', 'information_schema') and p.prosrc like '%' || a || '%';
  if n <> 1 then raise exception 'نقطة التعديل (تنبيهات الموظفين في الجرس) اتغيرت — لقيتها في % دالة', n; end if;
  d := pg_get_functiondef(f);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة) — راجع', f, n; end if;
  insert into public.home_kpi_branch_saved_defs(name, oid, def) values ('kpi_inbox', f, d);
  execute replace(d, a, b);
end $$;
commit;
