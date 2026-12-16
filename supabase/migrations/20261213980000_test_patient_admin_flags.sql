-- Test account + test patient for live tests (meeting 2026-12-13 item 12, owner «كمل على كله بالترتيب», relayed by main chat 9).
-- The owner creates the test login himself («المستخدمين والصلاحيات», role reception); the test patient is created normally. Both are then
-- FLAGGED «تجريبي» in the existing clinic_finance.test_flags (ops script) so the main reports skip them:
--   1. test_flags.record_type also accepts 'patient' (key = clinic_reception.patients.id) and 'admin' (key = public.admins.id) — old CHECK saved.
--   2. clinic_finance.is_test(type, key): an ACTIVE flag (not unflagged, not deleted).
--   3. The reports center skips them (anchored patches, old bodies saved):
--      * public.report_orders — the shared source of the revenue / doctor / specialty / unbilled reports: orders of a test patient are left out;
--      * public.report_daily_flash — appointments and visits of a test patient are left out (revenue comes from report_orders);
--      * public.report_staff_productivity — a test admin is not listed.
-- Unflagging (clinic_finance.test_flags.unflagged_at) brings them back at once. Nothing else changes; nothing is deleted. Nothing removed.
-- Rollback: supabase/rollbacks/20261213980000_test_patient_admin_flags.rollback.sql — live dry-run: tests/test-patient-admin-flags-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.test_flags') is null or to_regprocedure('public.report_orders(date,date,uuid)') is null
     or to_regprocedure('public.report_daily_flash(date,uuid)') is null or to_regprocedure('public.report_staff_productivity(date,date,uuid)') is null then
    raise exception 'طبّق أداة السجلات التجريبية ومركز التقارير الأول'; end if;
  if to_regclass('clinic_finance.test_kind_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.test_kind_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.test_kind_saved_defs enable row level security;
revoke all on clinic_finance.test_kind_saved_defs from public, anon, authenticated;

-- 1. record types
do $$
declare d text;
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_finance.test_flags'::regclass and conname = 'test_flags_record_type_check';
  if d is null then raise exception 'test_flags_record_type_check not found'; end if;
  if position('''patient''::text' in d) > 0 then raise exception 'patient type exists already'; end if;
  insert into clinic_finance.test_kind_saved_defs values ('constraint:test_flags_record_type_check', d);
  if (length(d) - length(replace(d, '])', ''))) / 2 <> 1 then raise exception 'unexpected check shape: %', d; end if;
  alter table clinic_finance.test_flags drop constraint test_flags_record_type_check;
  execute 'alter table clinic_finance.test_flags add constraint test_flags_record_type_check ' || replace(d, '])', ', ''patient''::text, ''admin''::text])');
end $$;

-- 2. helper
create function clinic_finance.is_test(p_type text, p_key text) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.test_flags f where f.record_type = p_type and f.record_key = p_key and f.unflagged_at is null and f.deleted_at is null)
$$;
revoke all on function clinic_finance.is_test(text, text) from public, anon, authenticated;

-- 3. reports
do $$
declare r record; d text; p text; i int; n int;
begin
  for r in select * from (values
      ('public.report_orders(date,date,uuid)',
       array[$a$   where o.status = 'completed'$a$],
       array[$b$   where o.status = 'completed' and not clinic_finance.is_test('patient', pt.id::text)$b$]),
      ('public.report_daily_flash(date,uuid)',
       array[$a$where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox')$a$,
             $a$where (vi.opened_at at time zone 'Africa/Cairo')::date = d),$a$],
       array[$b$where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox' and not clinic_finance.is_test('patient', a.patient_id::text))$b$,
             $b$where (vi.opened_at at time zone 'Africa/Cairo')::date = d and not clinic_finance.is_test('patient', vi.patient_id::text)),$b$]),
      ('public.report_staff_productivity(date,date,uuid)',
       array[$a$from ids join public.admins ad on ad.id = ids.id$a$],
       array[$b$from ids join public.admins ad on ad.id = ids.id and not clinic_finance.is_test('admin', ad.id::text)$b$])
    ) t(sig, olds, news) loop
    d := pg_get_functiondef(r.sig::regprocedure);
    insert into clinic_finance.test_kind_saved_defs values (r.sig, d);
    p := d;
    for i in 1 .. array_length(r.olds, 1) loop
      n := (length(p) - length(replace(p, r.olds[i], ''))) / length(r.olds[i]);
      if n <> 1 then raise exception '% anchor % found % times (expected 1, md5 %)', r.sig, i, n, md5(d); end if;
      p := replace(p, r.olds[i], r.news[i]);
    end loop;
    execute p;
  end loop;
end $$;

notify pgrst, 'reload schema';
commit;
