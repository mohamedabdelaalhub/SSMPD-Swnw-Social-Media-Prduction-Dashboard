-- EMP-000014 (سمر ابو بكر بحر, reception): HR start date 2026-09-12 → 2026-12-09.
-- Owner 2026-12-15 (typed in the main chat «٩ ديسمبر»): she started on 9 December 2026; the import swapped day and month.
-- Additive and audited: only people.start_date changes (revision + 1, like an HR save), the row before is kept in
-- clinic_people.emp14_start_fix_20261215, and one clinic_people.audit row records before/after with the owner as the actor
-- (the person who gave the order). Nothing else is touched: no attendance, shifts, leave, pay rules or money rows.
-- Run the read-only report first: 20261215260000_emp14_start_date_fix_readonly.sql
-- Rollback: 20261215260000_emp14_start_date_fix.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_people.emp14_start_fix_20261215') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select count(*) from clinic_people.people where code = 'EMP-000014' and start_date = date '2026-09-12' and full_name like '%سمر%') <> 1 then
    raise exception 'ملف EMP-000014 مش زي ما اتشيك (تاريخ البداية 2026-09-12 والاسم سمر)'; end if;
  if (select count(*) from public.admins where active and role = 'super_admin' and name like '%عبدالعال%') <> 1 then
    raise exception 'لازم حساب المالك (سوبر أدمن عبدالعال) واحد بس'; end if;
end $$;

create table clinic_people.emp14_start_fix_20261215(person_id uuid primary key, row_before jsonb not null, at timestamptz not null default now());
alter table clinic_people.emp14_start_fix_20261215 enable row level security;
revoke all on clinic_people.emp14_start_fix_20261215 from public, anon, authenticated;

insert into clinic_people.emp14_start_fix_20261215(person_id, row_before)
  select id, to_jsonb(p) from clinic_people.people p where code = 'EMP-000014';

with upd as (
  update clinic_people.people set start_date = date '2026-12-09', revision = revision + 1, updated_at = now()
   where code = 'EMP-000014' returning id, to_jsonb(clinic_people.people.*) after_j
)
insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
select (select id from public.admins where active and role = 'super_admin' and name like '%عبدالعال%'), 'person_start_date_fix',
       u.id, b.row_before, u.after_j
from upd u join clinic_people.emp14_start_fix_20261215 b on b.person_id = u.id;

do $$ begin
  if (select start_date from clinic_people.people where code = 'EMP-000014') <> date '2026-12-09'
     or (select count(*) from clinic_people.audit where action = 'person_start_date_fix'
          and record_id = (select id from clinic_people.people where code = 'EMP-000014')) <> 1 then
    raise exception 'التصحيح ماتمش زي المتوقع'; end if;
end $$;
select code, full_name, start_date, revision from clinic_people.people where code = 'EMP-000014';
commit;
