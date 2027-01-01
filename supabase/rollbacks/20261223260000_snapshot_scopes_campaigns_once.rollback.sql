-- Rollback of 20261223260000_snapshot_scopes_campaigns_once: both functions come back exactly as saved.
begin;
set local lock_timeout = '3s';
do $do$ declare r record; begin
  if to_regclass('clinic_reception.snapshot_once_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select * from clinic_reception.snapshot_once_saved_defs loop
    if (select md5(prosrc) from pg_proc where oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد التطبيق — راجع الفرق الأول', r.name; end if;
    execute r.def;
  end loop;
end $do$;
drop table clinic_reception.snapshot_once_saved_defs;
commit;
