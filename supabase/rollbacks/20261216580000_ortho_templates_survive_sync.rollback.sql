-- Rollback of 20261216580000: restores sync_catalog byte-for-byte. The ORTHO-% templates stay as they are (the next sync retires them again).
begin;
do $$ begin
  if to_regclass('clinic_reception.ortho_sync_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  execute (select def from clinic_reception.ortho_sync_saved_defs where name = 'sync_catalog');
end $$;
drop table clinic_reception.ortho_sync_saved_defs;
commit;
