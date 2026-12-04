-- Live dry-run for 20261204100000_merge_lina_records.sql. ONE transaction ending in ROLLBACK, run as postgres. Shows the two
-- reception records, the HR name, the moved schedule / Masa link / scopes after the merge, then undoes everything.
begin;
-- >>> BEGIN migration body <<<
-- One record for «لينا الحسيني» (owner 2026-12-04: «ادمج تسجيلتين لينا … غير التايتل خليه أ. لينا», and chose to keep the code
-- EMP-000010 — the HR master since 2026-11-15, with her login, e-mail, signature requests and session contracts; EMP-000057 is
-- already 'ended' in HR with the note «مكرر مع EMP-000010»).
-- Checked on live 2026-12-04: the EMP-000057 reception doctor (provider 1e95fa4c…) has NO appointment, order, visit, payout or
-- booking row; it only holds a schedule (8 availability rows, 1 weekly slot), the Masa doctor link 1075 and booking scopes.
--   * name → «أ. لينا الحسيني» on the kept reception doctor (fa459246…), her HR person (EMP-000010) and the doctor_name of her
--     active / pending contracts (display only; rates, dates and terms are untouched — every rate change goes through the normal
--     contract request + review: scripts/sql/doctor-contracts-owner-2026-12-04.sql).
--   * the EMP-000057 schedule (availability, weekly slots) and Masa link move to the kept doctor; its booking scopes
--     (0001393 الاستشارة, «قسم:النفسية والتخاطب», …) are copied to the kept doctor (no duplicates).
--   * the EMP-000057 reception doctor is set inactive (kept, not deleted). Its HR person stays 'ended' as it is.
--   * every row changed is kept first in clinic_reception.merge_lina_20261204 (table, key, row before) for the rollback.
-- Rollback: supabase/rollbacks/20261204100000_merge_lina_records.rollback.sql
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.merge_lina_20261204') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from clinic_reception.providers where id = 'fa459246-8db4-4495-b0f8-e2333d293ddf' and doctor_key = 'EMP-000010')
     or not exists (select 1 from clinic_reception.providers where id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c' and doctor_key = 'EMP-000057') then
    raise exception 'سجلات لينا مش زي ما اتشيكت (2026-12-04)'; end if;
  -- the record that goes inactive must not carry bookings, visits or money
  if exists (select 1 from clinic_reception.appointments where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c' and status not in ('cancelled', 'no_show'))
     or exists (select 1 from clinic_reception.orders where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c')
     or exists (select 1 from clinic_finance.desk_payouts where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c') then
    raise exception 'د.لينا (EMP-000057) عليها حجوزات أو خدمات أو صرف — راجع قبل الدمج'; end if;
end $$;

create table clinic_reception.merge_lina_20261204(n serial primary key, tbl text not null, k text not null, row_before jsonb, at timestamptz not null default now());
alter table clinic_reception.merge_lina_20261204 enable row level security;
revoke all on clinic_reception.merge_lina_20261204 from public, anon, authenticated;

-- backups
insert into clinic_reception.merge_lina_20261204(tbl, k, row_before)
  select 'providers', id::text, to_jsonb(p) from clinic_reception.providers p
   where id in ('fa459246-8db4-4495-b0f8-e2333d293ddf', '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c')
  union all select 'people', id::text, to_jsonb(x) from clinic_people.people x where code = 'EMP-000010'
  union all select 'doctor_contracts', id::text, jsonb_build_object('doctor_name', doctor_name) from clinic_finance.doctor_contracts
   where doctor_key = 'EMP-000010' and status in ('active', 'pending')
  union all select 'availability', id::text, to_jsonb(a) from clinic_reception.availability a where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
  union all select 'weekly_slots', id::text, to_jsonb(w) from clinic_reception.weekly_slots w where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
  union all select 'masa_doctor_links', masa_doctor_id::text, to_jsonb(m) from clinic_reception.masa_doctor_links m where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
  union all select 'provider_service_scopes', service_code, null from clinic_reception.provider_service_scopes s
   where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
     and not exists (select 1 from clinic_reception.provider_service_scopes t where t.provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf' and t.service_code = s.service_code);

-- 1) the name
update clinic_reception.providers set name = 'أ. لينا الحسيني' where id = 'fa459246-8db4-4495-b0f8-e2333d293ddf';
update clinic_people.people set full_name = 'أ. لينا الحسيني' where code = 'EMP-000010';
update clinic_finance.doctor_contracts set doctor_name = 'أ. لينا الحسيني' where doctor_key = 'EMP-000010' and status in ('active', 'pending');

-- 2) schedule + Masa link move to the kept doctor (she has none of her own: no unique key can collide)
update clinic_reception.availability set provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf' where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c';
update clinic_reception.weekly_slots set provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf' where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c';
update clinic_reception.masa_doctor_links set provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf' where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c';

-- 3) booking scopes the kept doctor did not have
insert into clinic_reception.provider_service_scopes(provider_id, service_code)
  select 'fa459246-8db4-4495-b0f8-e2333d293ddf', service_code from clinic_reception.provider_service_scopes
   where provider_id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c'
on conflict do nothing;

-- 4) the duplicate reception doctor goes inactive (kept)
update clinic_reception.providers set active = false where id = '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c';

do $$ begin raise notice 'Lina merged: % backup rows', (select count(*) from clinic_reception.merge_lina_20261204); end $$;
-- >>> END migration body <<<
select 'provider' what, name || ' · active ' || active || ' · ' || doctor_key detail from clinic_reception.providers
 where id in ('fa459246-8db4-4495-b0f8-e2333d293ddf', '1e95fa4c-314f-4eab-b4e7-b0cbe882db6c')
union all select 'hr', code || ' · ' || full_name || ' · ' || status from clinic_people.people where code in ('EMP-000010', 'EMP-000057')
union all select 'contracts renamed', count(*)::text from clinic_finance.doctor_contracts where doctor_key = 'EMP-000010' and doctor_name = 'أ. لينا الحسيني'
union all select 'availability on kept', count(*)::text from clinic_reception.availability where provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf'
union all select 'weekly slots on kept', count(*)::text from clinic_reception.weekly_slots where provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf'
union all select 'masa link', masa_doctor_id || ' → ' || provider_id from clinic_reception.masa_doctor_links where masa_doctor_id = 1075
union all select 'scopes on kept', string_agg(service_code, ', ' order by service_code) from clinic_reception.provider_service_scopes where provider_id = 'fa459246-8db4-4495-b0f8-e2333d293ddf'
union all select 'backup rows', count(*)::text from clinic_reception.merge_lina_20261204;
rollback;
