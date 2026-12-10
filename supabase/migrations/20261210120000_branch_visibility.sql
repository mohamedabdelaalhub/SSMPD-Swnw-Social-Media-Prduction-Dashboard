-- Zamzam step 1 / PR 3 — who sees which branch (owner 2026-12-09, final: «كل واحد يشوف فرعه … الناس الوحيدة اللي بتشوف كل الفروع الملاك
-- والمدير المالي»).
-- 1) public.sees_all_branches() = super_admin (owners) OR financial_manager (main or extra role, public.has_role). The general manager loses
--    the all-branches view BY THE OWNER'S EXPLICIT ORDER (rule 11 exception, quoted above); the accountant and everyone else are scoped to
--    their branch(es): public.admin_branches rows (none yet — main fills them), else the default branch (Sono). Everything built on it follows:
--    my_branch_ids / can_see_branch / branches_context (pills vs locked badge) / clinic_finance_branch_report / set_active_branch.
-- 2) Read scoping of the financial reports: public.report_gl(p_branch) — the source of report_branch_pnl, report_balance_sheet,
--    report_cash_flow, report_fixed_assets, report_gna_expenses, report_tax_position — marks a line «in branch» only when the signed-in
--    person may see that line's branch (sees all, or the branch is in my_branch_ids()). Without a signed-in person (cron / service) nothing
--    changes. So a scoped person asking for «all» or for another branch gets only their own branch's lines.
-- Exact anchor patch with a count check; previous bodies saved for the rollback.
-- Rollback: supabase/rollbacks/20261210120000_branch_visibility.rollback.sql — live dry-run: tests/branch-visibility-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.branch_visibility_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.report_gl(uuid)') is null
     or to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.has_role(text)') is null
  then raise exception 'مكونات الفروع أو التقارير مش موجودة'; end if;
end $$;

create table public.branch_visibility_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.branch_visibility_saved_defs enable row level security;
revoke all on public.branch_visibility_saved_defs from public, anon, authenticated;
insert into public.branch_visibility_saved_defs(name, def) values
  ('sees_all_branches', pg_get_functiondef('public.sees_all_branches()'::regprocedure)),
  ('report_gl', pg_get_functiondef('public.report_gl(uuid)'::regprocedure));

create or replace function public.sees_all_branches() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;

do $$
declare d text := pg_get_functiondef('public.report_gl(uuid)'::regprocedure); n int;
  a text := '(p_branch is null or coalesce(eb.branch_id = p_branch, false))';
  b text := '(p_branch is null or coalesce(eb.branch_id = p_branch, false)) and (public.my_admin_id() is null or public.sees_all_branches() or coalesce(eb.branch_id = any(public.my_branch_ids()), false))';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في report_gl اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
notify pgrst, 'reload schema';

commit;
