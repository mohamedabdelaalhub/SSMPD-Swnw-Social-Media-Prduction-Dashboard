# READ-ONLY
# Reception chat 2 — B1b step 1: full definitions of the 10 definer RPCs the leads screen calls (function source only, no table data).
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -t <<'SQL'
begin transaction read only;
select '===== ' || p.oid::regprocedure::text || ' md5 ' || md5(pg_get_functiondef(p.oid)) || E'\n' || pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname in ('leads_dashboard_kpis', 'lead_card_facts', 'leads_activity_feed', 'lead_revenue_summary',
       'lead_booking_funnel', 'lead_booking_funnel_by', 'lead_collected', 'lead_latest_booking', 'lead_invoice_rows', 'clinic_reception_patient_leads')
 order by p.proname, p.oid;
rollback;
SQL
