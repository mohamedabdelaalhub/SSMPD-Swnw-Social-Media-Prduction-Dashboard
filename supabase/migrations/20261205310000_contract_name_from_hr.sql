-- Owner 2026-12-04 (main chat 7), verbatim: «بالنسبة لأسامي المكررة موافق نوحد الأسماء».
-- doctor_contracts carried several spellings for the same person (e.g. «د. داليا سعيد» / «د.داليا سعيد», «د. شادي حسام» / «د. شادي حسام عبد
-- الفتاح»). From now on a NEW contract takes its name from HR: clinic_people.people.full_name for people.code = doctor_key, exactly as HR
-- writes it (HR already carries the «د.» / «أ.» prefix). A key that is not in HR keeps the typed name.
--   * clinic_finance.hr_contract_name(code) → the HR name or null.
--   * BEFORE INSERT trigger doctor_contracts_name_from_hr sets doctor_name only. payload is NOT touched, so the idempotent replay
--     (same token → payload compared) keeps working.
-- Existing rows are fixed by the one-time script scripts/sql/contract-names-hr-2026-12-04.sql (ROLLBACK by default, before/after lists).
-- Rollback: supabase/rollbacks/20261205310000_contract_name_from_hr.rollback.sql. Live dry-run: tests/contract-names-hr-live-rollback.sql
begin;

do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regclass('clinic_people.people') is null then raise exception 'doctor_contracts / people مش موجودين'; end if;
  if to_regprocedure('clinic_finance.hr_contract_name(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_finance.hr_contract_name(p_code text) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select nullif(btrim(p.full_name), '') from clinic_people.people p where p.code = btrim(p_code) limit 1
$$;
revoke all on function clinic_finance.hr_contract_name(text) from public, anon, authenticated;

create function clinic_finance.contract_name_from_hr() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  new.doctor_name := coalesce(clinic_finance.hr_contract_name(new.doctor_key), new.doctor_name);
  return new;
end $$;
revoke all on function clinic_finance.contract_name_from_hr() from public, anon, authenticated;

create trigger doctor_contracts_name_from_hr before insert on clinic_finance.doctor_contracts
  for each row execute function clinic_finance.contract_name_from_hr();

commit;
