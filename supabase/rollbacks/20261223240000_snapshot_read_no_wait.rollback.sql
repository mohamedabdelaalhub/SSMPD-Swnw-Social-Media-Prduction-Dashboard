-- Rollback of 20261223240000_snapshot_read_no_wait: both sync functions come back exactly as saved.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $do$
declare r record; m text;
begin
  if to_regclass('clinic_reception.read_no_wait_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  select md5(prosrc) into m from pg_proc where oid = 'clinic_reception.sync_catalog_for_read_before_supervisor(uuid)'::regprocedure;
  if m <> '358a97861b6d461381818e02b17ed4d1' then raise exception 'دالة القراءة اتغيّرت بعد التطبيق (md5 %) — راجع الفرق الأول', m; end if;
  if (select count(*) from clinic_reception.read_no_wait_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_reception.read_no_wait_saved_defs loop execute r.def; end loop;
end $do$;
drop function clinic_reception.native_links_differ(uuid);
drop table clinic_reception.read_no_wait_saved_defs;
commit;
