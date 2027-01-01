-- Rollback of 20261230360000_movement_advance_doctor.sql: clinic_finance.movement_people goes back letter for letter (md5 checked), the helper is dropped. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text; begin
  if md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> 'd8fcc8e4a9d885c2ccc18b64a98b66f5' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  select def into strict d from clinic_finance.movement_people_saved_defs where name = 'movement_people_before_advance';
  execute d;
  delete from clinic_finance.movement_people_saved_defs where name = 'movement_people_before_advance';
  if md5(pg_get_functiondef('clinic_finance.movement_people(uuid)'::regprocedure)) <> '2716d829e291b767eda80e7541880293' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_finance.movement_advance_doctor(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
