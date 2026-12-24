-- Rollback of 20261223270000_command_one_service_sync: both functions come back exactly as saved. Run it BEFORE the rollback of 20261223240000.
begin;
set local lock_timeout = '3s';
do $do$ declare r record; begin
  if to_regclass('clinic_reception.one_service_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select * from clinic_reception.one_service_saved_defs loop
    if (select md5(prosrc) from pg_proc where oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد التطبيق — راجع الفرق الأول', r.name; end if;
    execute r.def;
  end loop;
end $do$;
drop function clinic_reception.sync_catalog_for_command(uuid, text, jsonb);
drop function clinic_reception.sync_catalog_scoped(uuid, uuid[], uuid[]);
drop table clinic_reception.one_service_saved_defs;
commit;
