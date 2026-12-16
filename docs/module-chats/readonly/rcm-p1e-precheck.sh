# READ-ONLY
# RCM phase 1e pre-check (PR claude/rcm-1e-alerts) — metadata and counts only, no patient data, no notice text, no secret values.
# Run by Main Chat through the ops-bridge before the live dry-run of tests/approval-alerts-live-rollback.sql.
set -euo pipefail
psql "${DATABASE_URL:?}" -v ON_ERROR_STOP=1 -X -A -t <<'SQL'
begin transaction read only;
-- the kind list the migration rebuilds: must exist, hold exactly one ARRAY[...] and 'booking_today'
select 'kind_check_present', exists (select 1 from pg_constraint where conname = 'staff_notifications_kind_check' and conrelid = 'public.staff_notifications'::regclass);
select 'kind_check_md5', md5(pg_get_constraintdef(c.oid)) from pg_constraint c where c.conname = 'staff_notifications_kind_check' and c.conrelid = 'public.staff_notifications'::regclass;
select 'kind_check_arrays', (length(d) - length(replace(d, '])', ''))) / 2, 'has_booking_today', position('''booking_today''::text' in d) > 0,
       'already_has_rcm', position('rcm_approval_age' in d) > 0
  from (select pg_get_constraintdef(c.oid) d from pg_constraint c where c.conname = 'staff_notifications_kind_check' and c.conrelid = 'public.staff_notifications'::regclass) x;
select 'staff_notifications_columns', string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'staff_notifications';
-- the pieces 1e reads
select 'approval_cases', to_regclass('clinic_reception.approval_cases') is not null, 'saved_defs', to_regclass('clinic_reception.approval_cases_saved_defs') is not null;
select 'alerts_table_exists_already', to_regclass('clinic_reception.approval_case_alerts') is not null;
select 'reception_shifts_finance_shift_id', exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'shifts' and column_name = 'finance_shift_id');
select 'payments_shift_id', exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'payments' and column_name = 'shift_id');
select 'admin_branches', to_regclass('public.admin_branches') is not null, 'default_branch_fn', to_regprocedure('public.default_branch_id()') is not null;
select 'finance_allowed_fn', to_regprocedure('clinic_finance.allowed(text)') is not null, 'money_scope_fn', to_regprocedure('public.money_scope()') is not null;
-- pg_cron
select 'pg_cron', to_regprocedure('cron.schedule(text,text,text)') is not null, 'job_exists_already', (select count(*) from cron.job where jobname = 'rcm-approval-alerts-daily')
  where to_regclass('cron.job') is not null;
-- who would be alerted (counts only, per role, with / without branch rows)
select 'recipients', r.role, count(*) filter (where exists (select 1 from public.admin_branches ab where ab.admin_id = a.id)) with_branch_rows,
       count(*) filter (where not exists (select 1 from public.admin_branches ab where ab.admin_id = a.id)) default_branch
  from (values ('accountant'), ('rcm_preauth_officer'), ('financial_manager'), ('super_admin')) r(role)
  left join public.admins a on a.active and coalesce(a.name, '') <> 'Admin Test'
   and (a.role = r.role or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = r.role))
 group by r.role order by r.role;
-- open cases right now (counts only) by status
select 'cases', status, count(*) from clinic_reception.approval_cases group by status order by status;
rollback;
SQL
