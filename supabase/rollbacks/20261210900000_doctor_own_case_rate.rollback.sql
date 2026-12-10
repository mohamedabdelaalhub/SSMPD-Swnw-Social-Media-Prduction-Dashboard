-- Rollback for 20261210900000_doctor_own_case_rate.sql: fee_rate gets back its EXACT previous body (saved in
-- clinic_reception.own_case_rate_saved_defs, md5 prefix 77ee88f7 checked), the two wrapped functions get their names back, the new
-- helpers and the saved-defs table are dropped. The source_fixes.case_provider_id column stays (data: which doctor a request named);
-- referrer fields written by approved requests and the posted fee corrections stay (normal records / journal entries).
begin;
set local lock_timeout = '5s';
do $$ declare d text;
begin
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  select def into d from clinic_reception.own_case_rate_saved_defs where name = 'fee_rate';
  if d is null or left(md5(d), 8) <> '77ee88f7' then raise exception 'نسخة fee_rate المحفوظة مش هي المتوقعة'; end if;
  execute d;
end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;

drop function public.clinic_finance_corrections(text, jsonb, uuid);
alter function clinic_reception.corrections_before_case_doctor(text, jsonb, uuid) set schema public;
alter function public.corrections_before_case_doctor(text, jsonb, uuid) rename to clinic_finance_corrections;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

drop function clinic_reception.source_fix_before_refee(uuid, text, jsonb);
alter function clinic_reception.source_fix_before_case_doctor(uuid, text, jsonb) rename to source_fix_before_refee;
revoke all on function clinic_reception.source_fix_before_refee(uuid, text, jsonb) from public, anon, authenticated;

drop function clinic_reception.source_fix_file_case_doctor(uuid, uuid, text, uuid, uuid);
drop function clinic_reception.source_fix_set_case_doctor(uuid, uuid);
drop function clinic_reception.case_doctors(uuid);
drop function clinic_reception.case_doctor_arg(uuid, jsonb);
drop table clinic_reception.own_case_rate_saved_defs;
notify pgrst, 'reload schema';
commit;
