-- Zamzam step 1 / PR 2 — ONE branch source for the reports (owner build order 2026-12-09 «نفذ وابعتلي»; gap table item 2d).
-- 1) public.report_gl(p_branch): a ledger line's branch = the entry's own branch_id (clinic_finance.entries.branch_id, stamped at insert by
--    clinic_finance.stamp_branch since 20261204230000), falling back to the reception workspace's branch only for a row that has none.
--    Until now report_gl took the branch ONLY from the reception journal's workspace, so every non-reception entry (expenses, doctor
--    payments, treasury moves, inventory) was «unallocated» in a branch report while clinic_finance_branch_report counted it — the two
--    disagreed. Without a branch (p_branch null = consolidated) every line is in, exactly as before. Signature / columns unchanged, so
--    report_branch_pnl / balance sheet / cash flow / fixed assets / G&A / tax position follow automatically.
-- 2) clinic_finance.dept_net_month(p_month, p_branch default null): the same month net per department, optionally for one branch:
--    reception collections and nursing orders of that branch's live workspaces, lead-sourced collections whose appointment is in that
--    branch, overhead lines of that branch; the owner's fixed monthly overhead bridge applies to the default branch (Sono) only. Without
--    p_branch (every existing caller: staff_net_breakdown / staff_net_ratio) the result is byte-identical.
-- Exact anchor patches with count checks on the live bodies; the previous bodies are saved for the rollback.
-- Rollback: supabase/rollbacks/20261210110000_branch_report_source.rollback.sql — live dry-run: tests/branch-report-source-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_report_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_gl(uuid)') is null or to_regprocedure('clinic_finance.dept_net_month(date)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'entries' and column_name = 'branch_id')
     or to_regprocedure('public.default_branch_id()') is null
  then raise exception 'مكونات التقارير أو الفروع مش موجودة'; end if;
end $$;

create table clinic_finance.branch_report_saved_defs (name text primary key, def text not null, acl text, saved_at timestamptz not null default now());
alter table clinic_finance.branch_report_saved_defs enable row level security;
revoke all on clinic_finance.branch_report_saved_defs from public, anon, authenticated;
insert into clinic_finance.branch_report_saved_defs(name, def) values
  ('report_gl', pg_get_functiondef('public.report_gl(uuid)'::regprocedure)),
  ('dept_net_month', pg_get_functiondef('clinic_finance.dept_net_month(date)'::regprocedure));

do $$
declare d text; n int; a text; b text; pair text[];
  pairs text[][] := array[
    array[$x$join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'$x$,
          $x$join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' and (p_branch is null or w.branch_id = p_branch)$x$],
    array[$x$join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'$x$,
          $x$join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live' and (p_branch is null or w.branch_id = p_branch)$x$],
    array[$x$   where clinic_reception.lead_sourced(r.appointment_id) and $x$,
          $x$   where (p_branch is null or exists (select 1 from clinic_reception.appointments ax join clinic_reception.workspaces wx on wx.id = ax.workspace_id where ax.id = r.appointment_id and wx.branch_id = p_branch)) and clinic_reception.lead_sourced(r.appointment_id) and $x$],
    array[$x$e.source not like 'reception\_%' and l.account <> '5233';$x$,
          $x$e.source not like 'reception\_%' and l.account <> '5233' and (p_branch is null or e.branch_id = p_branch);$x$],
    array[$x$  if prov then$x$,
          $x$  if prov and (p_branch is null or p_branch = public.default_branch_id()) then$x$],
    array[$x$clinic_finance.dept_net_month(p_month date)$x$,
          $x$clinic_finance.dept_net_month(p_month date, p_branch uuid DEFAULT NULL::uuid)$x$]];
begin
  -- 1) report_gl
  d := pg_get_functiondef('public.report_gl(uuid)'::regprocedure);
  a := 'select e.id, e.business_date, w.branch_id'; b := 'select e.id, e.business_date, coalesce(e.branch_id, w.branch_id) as branch_id';
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في report_gl اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
  -- 2) dept_net_month(p_month) → dept_net_month(p_month, p_branch default null)
  d := pg_get_functiondef('clinic_finance.dept_net_month(date)'::regprocedure);
  foreach pair slice 1 in array pairs loop
    n := (length(d) - length(replace(d, pair[1], ''))) / length(pair[1]);
    if n <> 1 then raise exception 'نقطة التعديل في dept_net_month اتغيرت («%» لقيتها % مرة) — راجع', left(pair[1], 60), n; end if;
    d := replace(d, pair[1], pair[2]);
  end loop;
  drop function clinic_finance.dept_net_month(date);
  execute d;
  revoke all on function clinic_finance.dept_net_month(date, uuid) from public, anon, authenticated;
end $$;
notify pgrst, 'reload schema';

commit;
