-- Rollback of 20261214970000_reception_speed_round2.sql: the patients' archive link, the doctors' allowed services and the patient / item /
-- register / shift mirror go back to their exact previous bodies.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.speed2_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select def from clinic_reception.speed2_saved_defs order by name loop execute r.def; end loop;
end $$;
drop table clinic_reception.speed2_saved_defs;
commit;
