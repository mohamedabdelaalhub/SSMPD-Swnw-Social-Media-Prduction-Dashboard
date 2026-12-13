# READ-ONLY
# Reception chat 2 — meeting 2026-12-13 item 12: test account «تجربة اختبار» + a test patient for live tests (Mariam / Shorouk).
# Before preparing any write: what already exists and how a «test» flag works today. The existing tool is «سجلات تجريبية — حذف آمن»
# (clinic_finance.test_flags, owner only: flag → delete), which only a few reports read (e.g. doctor contracts). This lists: the record types
# that tool accepts, current flags, any admin / patient already named like «تجربة», the roles in use, and which functions read test_flags
# (= the reports that would exclude a flagged record today). Counts / ids (8 chars) / role names only. One transaction, ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '60s';
-- 01 test_flags: accepted record types (check constraint) and current flags per type/status
select '01 flag types' q, pg_get_constraintdef(c.oid) def from pg_constraint c where c.conrelid = 'clinic_finance.test_flags'::regclass and c.contype = 'c';
select '02 flags' q, record_type, count(*) from clinic_finance.test_flags group by 2 order by 2;
-- 03 admins / patients already named like a test
select '03 admins like test' q, left(a.id::text, 8) id, a.role, a.active, (a.user_id is not null) has_login
  from public.admins a where a.name ~ '(تجرب|اختبار|test)' order by a.created_at;
select '04 patients like test' q, count(*) n from public.patients p where p.full_name ~ '(تجرب|اختبار|test)';
-- 05 roles in use (to choose the test admin's role)
select '05 roles' q, role, count(*) filter (where active) active from public.admins group by role order by role;
-- 06 functions that read test_flags (= what excludes a flagged record today)
select '06 readers' q, n.nspname || '.' || p.proname fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'clinic_finance', 'clinic_reception') and p.prosrc like '%test_flags%' order by 2;
rollback;
SQL
