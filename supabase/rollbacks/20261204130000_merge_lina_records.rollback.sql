-- Rollback of 20261204130000_merge_lina_records.sql: everything comes back from clinic_reception.merge_lina_20261204.
-- Rows added to the kept doctor afterwards (new bookings, new schedule) are not touched; the schedule / Masa rows that moved go
-- back to the EMP-000057 doctor, the copied scopes are removed, both names and the active flag come back.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.merge_lina_20261204') is null then raise exception 'الدمج مش متطبق'; end if; end $$;

update clinic_reception.providers p set name = b.row_before->>'name', active = (b.row_before->>'active')::boolean
  from clinic_reception.merge_lina_20261204 b where b.tbl = 'providers' and p.id = b.k::uuid;
update clinic_people.people x set full_name = b.row_before->>'full_name'
  from clinic_reception.merge_lina_20261204 b where b.tbl = 'people' and x.id = b.k::uuid;
update clinic_finance.doctor_contracts c set doctor_name = b.row_before->>'doctor_name'
  from clinic_reception.merge_lina_20261204 b where b.tbl = 'doctor_contracts' and c.id = b.k::uuid;
update clinic_reception.availability a set provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
  from clinic_reception.merge_lina_20261204 b where b.tbl = 'availability' and a.id = b.k::uuid;
update clinic_reception.weekly_slots w set provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
  from clinic_reception.merge_lina_20261204 b where b.tbl = 'weekly_slots' and w.id = b.k::uuid;
update clinic_reception.masa_doctor_links m set provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
  from clinic_reception.merge_lina_20261204 b where b.tbl = 'masa_doctor_links' and m.masa_doctor_id::text = b.k;
delete from clinic_reception.provider_service_scopes s using clinic_reception.merge_lina_20261204 b
 where b.tbl = 'provider_service_scopes' and s.provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf' and s.service_code = b.k;

drop table clinic_reception.merge_lina_20261204;
commit;
