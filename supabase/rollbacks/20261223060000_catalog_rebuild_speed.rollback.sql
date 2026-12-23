-- Exact rollback of 20261223060000_catalog_rebuild_speed.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_reception.catalog_speed_saved_defs loop execute d; end loop;
end $$;
drop index clinic_reception.reception_service_code_version;
drop table clinic_reception.catalog_speed_saved_defs;
-- <<< rollback <<<
commit;
