-- Rollback of 20261222130000_package_session_return.sql. The functions go back to their exact text; sessions already returned stay
-- returned with their journal entries (they are balanced on their own).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.package_return_saved') is null then raise exception 'ملف «رجوع جلسة الباكج» (20261222130000) مش متطبّق'; end if;
  for r in select def from clinic_reception.package_return_saved loop execute r.def; end loop;
end $$;
drop trigger trg_correction_request_package on clinic_reception.requests;
drop function clinic_reception.package_session_request();
drop function clinic_reception.package_session_return(uuid, uuid, uuid, uuid);
drop function clinic_reception.package_session_split(uuid);
drop function clinic_reception.package_price_diff(uuid);
drop table clinic_reception.package_return_saved;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
