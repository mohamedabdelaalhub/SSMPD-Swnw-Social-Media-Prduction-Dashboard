-- Finance branch separation / PR D — the Accounts HOME tiles follow the picked branch (owner 2026-12-10, screenshot with «زمزم» picked:
-- «مستحقات الأطباء 10,518.02 ج — 18 أطباء» was Sono's money — «الحاجات دي كلها المفروض ما تظهرش في زمزم»).
-- Every tile of «الحسابات» home («النهارده» band, «نظرة عامة», the role landing) comes from public.clinic_finance_overview(). PR A
-- (20261210150000) already scoped cash on hand, collections, waiting requests, shifts, handovers, cash cases, expenses and overdue
-- insurance. Left: the doctor dues tile and the bank-reconcile reminder. READ path only.
--   * doctor dues: clinic_finance.doctor_accounts() reads its branches from clinic_finance.doctor_view_branches() (#1335), which follows
--     the session setting ssmpd.doctor_branch, else the person's branches — but «all» for super_admin / financial_manager EVEN WITH A
--     BRANCH PICKED. The overview now passes the picked / only visible branch through ssmpd.doctor_branch (the same way
--     public.clinic_finance_doctor_dues(…, p_branch) does), and restores the previous value. «كل الفروع» / cron: nothing set → unchanged.
--   * bank reconcile: bank statements have no branch → they are the default branch's (Sono), like every row without a branch (PR A).
-- Sono people, SA / FM on «كل الفروع» or Sono, cron: the same numbers (the live dry-run proves byte-identical).
-- Exact anchor patches, count checked, previous body saved for the rollback.
-- Rollback: supabase/rollbacks/20261210440000_finance_home_tiles_branch.rollback.sql — live dry-run: tests/finance-home-tiles-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.home_tiles_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is null or to_regprocedure('clinic_finance.doctor_view_branches()') is null
  then raise exception 'طبّق 20261210150000_finance_branch_scope_a وفصل حسابات الأطباء (#1335) الأول'; end if;
end $$;

create table clinic_finance.home_tiles_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.home_tiles_saved_defs enable row level security;
revoke all on clinic_finance.home_tiles_saved_defs from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  ov text := 'public.clinic_finance_overview()';
begin
  for p in
    select * from (values
      (ov, E'  bv uuid[] := clinic_finance.visible_branches();\n',
           E'  bv uuid[] := clinic_finance.visible_branches();\n  dprev text := coalesce(current_setting(''ssmpd.doctor_branch'', true), '''');\n', 1),
      (ov, 'from clinic_finance.bank_statements;',
           'from clinic_finance.bank_statements where clinic_finance.in_branches(null, bv);', 1),
      (ov, E'    d := clinic_finance.doctor_accounts();\n',
           E'    if bv is not null and cardinality(bv) = 1 and dprev = '''' then perform set_config(''ssmpd.doctor_branch'', bv[1]::text, true); end if;\n'
           || E'    d := clinic_finance.doctor_accounts();\n    perform set_config(''ssmpd.doctor_branch'', dprev, true);\n', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.home_tiles_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 1 then raise exception 'عدد الدوال المعدلة % بدل 1', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';

commit;
