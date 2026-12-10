# READ-ONLY
# Reception chat 2 — B1b step 3 (reports): full definitions of the 4 reports-center RPCs that read leads (they already take p_branch) +
# the 3 other lead readers the screens call (staff_kpis, staff_comprehensive_performance, business_owner_snapshot) — signatures first,
# then the source of the 4 reports only (function source, no table data). Output target < 120K chars.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -t <<'SQL'
begin transaction read only;
select '##### ' || p.oid::regprocedure::text || ' len ' || length(p.prosrc) || ' md5 ' || md5(pg_get_functiondef(p.oid))
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname in ('report_staff_productivity', 'report_lead_response', 'report_ad_funnel', 'report_daily_flash',
       'staff_kpis', 'staff_comprehensive_performance', 'business_owner_snapshot')
 order by p.proname, p.oid;
select '===== ' || p.oid::regprocedure::text || ' md5 ' || md5(pg_get_functiondef(p.oid)) || E'\n' || pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname in ('report_staff_productivity', 'report_lead_response', 'report_ad_funnel', 'report_daily_flash')
 order by p.proname, p.oid;
rollback;
SQL
