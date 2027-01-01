-- Exact rollback of 20261218120000_shift_reminder_handed: the saved clinic_reception_shift_reminder body comes back.
begin;
do $$ declare d text; begin
  if to_regclass('clinic_reception.shift_reminder_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  select def into strict d from clinic_reception.shift_reminder_saved_defs where name = 'clinic_reception_shift_reminder';
  execute d;
end $$;
drop table clinic_reception.shift_reminder_saved_defs;
commit;
