-- Rollback of 20261215260000_emp14_start_date_fix.sql: start_date back to the saved value (2026-09-12), its audit row
-- and the backup table removed. Refuses if her file changed after the fix (revision moved), so a later HR save is never undone.
begin;
set local lock_timeout = '5s';
do $$ declare b jsonb; begin
  if to_regclass('clinic_people.emp14_start_fix_20261215') is null then raise exception 'التصحيح مش متطبق'; end if;
  select row_before into b from clinic_people.emp14_start_fix_20261215;
  if (select revision from clinic_people.people where id = (b->>'id')::uuid) <> (b->>'revision')::int + 1
     or (select start_date from clinic_people.people where id = (b->>'id')::uuid) <> date '2026-12-09' then
    raise exception 'ملفها اتعدّل بعد التصحيح — الرجوع يدوي من شاشة الموارد البشرية'; end if;
  update clinic_people.people set start_date = (b->>'start_date')::date, revision = (b->>'revision')::int,
         updated_at = (b->>'updated_at')::timestamptz where id = (b->>'id')::uuid;
  delete from clinic_people.audit where action = 'person_start_date_fix' and record_id = (b->>'id')::uuid;
end $$;
drop table clinic_people.emp14_start_fix_20261215;
select code, start_date, revision from clinic_people.people where code = 'EMP-000014';
commit;
