-- Exact rollback of 20261213950000_test_patient_admin_flags: the three report bodies and the record-type CHECK come back as saved.
-- Refused while a 'patient' / 'admin' flag row exists (the old CHECK would not hold) — remove those flags first (ops rollback).
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_finance.test_kind_saved_defs') is null then raise exception 'الملف 20261213950000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.test_flags where record_type in ('patient', 'admin')) then raise exception 'فيه علامات تجريبي على مريض أو مستخدم؛ شيلها الأول'; end if;
  for r in select sig, def from clinic_finance.test_kind_saved_defs where sig not like 'constraint:%' loop execute r.def; end loop;
  alter table clinic_finance.test_flags drop constraint test_flags_record_type_check;
  execute 'alter table clinic_finance.test_flags add constraint test_flags_record_type_check ' ||
    (select def from clinic_finance.test_kind_saved_defs where sig = 'constraint:test_flags_record_type_check');
end $$;
drop function clinic_finance.is_test(text, text);
drop table clinic_finance.test_kind_saved_defs;
notify pgrst, 'reload schema';
commit;
