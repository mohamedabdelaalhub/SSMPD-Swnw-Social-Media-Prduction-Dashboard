-- ROLLBACK of 2026-12-13-dental-reads-nursing-store.apply.sql: removes exactly the rows that apply inserted, then its record table.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.consume_locations_added_20261213') is null then raise exception 'not applied'; end if; end $$;
delete from clinic_reception.consume_locations c using clinic_reception.consume_locations_added_20261213 a
 where c.workspace_id = a.workspace_id and c.section = a.section and c.location_id = a.location_id;
drop table clinic_reception.consume_locations_added_20261213;
commit;
