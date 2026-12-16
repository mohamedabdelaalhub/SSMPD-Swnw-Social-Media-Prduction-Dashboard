-- Rollback of 20261212970000_reception_home_speed.sql: the reception read syncs the catalog every time again, and the bell's tasks / staff-KPI
-- parts go back to their exact previous bodies.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.speed_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  for r in select def from clinic_reception.speed_saved_defs order by name loop execute r.def; end loop;
  for r in select t.tgname, t.tgrelid::regclass tbl from pg_trigger t where t.tgname in ('catalog_input_changed', 'catalog_input_truncated') and not t.tgisinternal loop
    execute format('drop trigger %I on %s', r.tgname, r.tbl);
  end loop;
end $$;
drop function clinic_reception.sync_catalog_for_read(uuid);
drop function clinic_reception.catalog_input_changed();
drop function public.staff_in_scope_ids(uuid, uuid[]);
drop table clinic_reception.catalog_read_syncs;
drop sequence clinic_reception.catalog_input_epoch;
drop table clinic_reception.speed_saved_defs;
commit;
