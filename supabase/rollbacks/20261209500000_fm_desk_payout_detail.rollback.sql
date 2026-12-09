-- Rollback for 20261209500000_fm_desk_payout_detail.sql: clinic_finance.doctor_payout_before_review gets back the EXACT body it had
-- before the migration (saved in clinic_finance.fm_desk_detail_saved_defs), so 'detail' again needs reception «book» access.
begin;
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.fm_desk_detail_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  select def into d from clinic_finance.fm_desk_detail_saved_defs where name = 'doctor_payout_before_review';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
end $$;
drop table clinic_finance.fm_desk_detail_saved_defs;
notify pgrst, 'reload schema';
commit;
