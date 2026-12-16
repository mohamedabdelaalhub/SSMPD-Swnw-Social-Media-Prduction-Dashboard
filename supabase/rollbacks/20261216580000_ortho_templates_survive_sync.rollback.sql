-- Rollback of 20261216580000: puts ONLY the retire line back (replace, not a saved full copy — so another patch of sync_catalog,
-- e.g. #1510's price line, is kept). The ORTHO-% templates stay as they are (the next sync retires them again).
begin;
do $$ declare d text := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure);
  n constant text := 'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and not (r.pricing_package_id is null and coalesce(r.orthodontic,false)) and (r.pricing_package_id is null or not exists(';
  o constant text := 'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists(';
begin
  if to_regclass('clinic_reception.ortho_sync_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  if (length(d) - length(replace(d, n, ''))) / length(n) <> 1 then raise exception 'سطر الإيقاف المعدّل مش موجود مرة واحدة (md5 %)', md5(d); end if;
  execute replace(d, n, o);
end $$;
drop table clinic_reception.ortho_sync_saved_defs;
commit;
