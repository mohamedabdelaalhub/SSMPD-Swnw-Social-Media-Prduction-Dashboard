-- Reports audit — batch 2 (read-only). Each statement independent; send back rows or exact error.
-- IMP = impersonate first active super_admin for the statement only (no writes).

-- A. Does the reports tab default branch hide data? (UI opens every report on the first branch)
select w.id, w.name, w.mode, w.branch_id, (select id from public.inventory_branches where active order by created_at limit 1) ui_default_branch from clinic_reception.workspaces w;
select (r->'totals')::text with_default_branch, (r2->'totals')::text all_branches from (select public.report_gna_expenses(date '2026-11-01', date '2026-11-30', (select id from public.inventory_branches where active order by created_at limit 1)) r, public.report_gna_expenses(date '2026-11-01', date '2026-11-30', null) r2 from (select set_config('request.jwt.claims', json_build_object('sub',(select user_id from public.admins where role='super_admin' and active order by created_at limit 1)::text,'role','authenticated')::text, true)) s) q;
select left((r->'totals')::text,400) default_branch, left((r2->'totals')::text,400) all_branches from (select public.report_cash_flow(date '2026-11-01', date '2026-11-30', (select id from public.inventory_branches where active order by created_at limit 1)) r, public.report_cash_flow(date '2026-11-01', date '2026-11-30', null) r2 from (select set_config('request.jwt.claims', json_build_object('sub',(select user_id from public.admins where role='super_admin' and active order by created_at limit 1)::text,'role','authenticated')::text, true)) s) q;
select left((r->'totals')::text,400) default_branch, left((r2->'totals')::text,400) all_branches from (select public.report_supplies_consumption(date '2026-11-01', date '2026-11-30', (select id from public.inventory_branches where active order by created_at limit 1)) r, public.report_supplies_consumption(date '2026-11-01', date '2026-11-30', null) r2 from (select set_config('request.jwt.claims', json_build_object('sub',(select user_id from public.admins where role='super_admin' and active order by created_at limit 1)::text,'role','authenticated')::text, true)) s) q;
select l.kind, (l.branch_id is null) no_branch, count(*) locs from public.inventory_locations l group by 1,2;

-- B. Attendance report reads the manual table, not device punches
select (select count(*) from clinic_people.attendance where day >= date '2026-11-01') manual_rows, (select count(*) from clinic_people.device_punches where ts >= date '2026-11-01') punches;

-- C. Live functions present
select p, to_regprocedure(p) is not null ok from unnest(array['public.leads_dashboard_kpis(date,date)','public.staff_net_breakdown(date)','public.staff_targets_board(date)','public.hr_attendance_range(date,date)','public.clinic_finance_overview()','public.clinic_finance_reports(date,date)','public.clinic_finance_masa_payments(text,jsonb)','public.clinic_finance_masa_net(text,jsonb)','public.masa_archive_lookup(jsonb)','public.clinic_finance_tax_report(date,date)','public.clinic_finance_doctor_dues(text,date,date)','public.money_scope()','clinic_reception.report_supplies_consumption_full(date,date,uuid)']) p;

-- D. Freshness of fed sources
select 'weekly_social_metrics' src, count(*), max(week_start)::text from public.weekly_social_metrics union all select 'ad_campaigns', count(*), max(created_at)::text from public.ad_campaigns union all select 'post_insights', count(*), max(synced_at)::text from public.post_insights union all select 'operational_reports', count(*), max(created_at)::text from public.operational_reports;
select jobname, schedule, active, left(command,100) from cron.job where command ilike '%insight%' or jobname ilike '%insight%';

-- E. Masa feed
select max(synced_at), max(day), sum(receipts) from clinic_finance.masa_payments_sync where day >= current_date - 7;
select date_trunc('month',day)::date m, count(*), max(synced_at) from clinic_finance.masa_receipts where not is_deleted group by 1 order by 1 desc limit 6;
select date_trunc('month',day)::date m, count(*), max(synced_at) from clinic_finance.masa_payouts group by 1 order by 1 desc limit 6;

-- F. Who sees what
select a.name, a.role, p.can_view, p.can_update from public.admins a left join public.admin_module_permissions p on p.admin_id=a.id and p.module_key='accounting' where a.active and a.role in ('financial_manager','accountant');
select a.name, a.role from public.admins a where a.active and coalesce(a.has_hr_access,false) and a.role not in ('super_admin','general_manager','financial_manager','accountant');
select g.code, g.active, string_agg(coalesce(a.role, a.admin_id::text), ', ') granted from public.report_registry g left join public.report_access a on a.report_code=g.code group by 1,2 order by 1;

-- G. Volumes that affect summary/leads
select count(*) total, count(*) filter (where stage='published') published from public.content_items;
select count(*) filter (where current_status='new') new_total, count(*) filter (where current_status='new' and created_at < now()-interval '24 hours') overdue_24h from public.leads;
select target_start from public.staff_commitment_settings;
select (select count(*) from public.kpi_targets) kpi_targets, (select count(*) from public.report_targets) report_targets;
