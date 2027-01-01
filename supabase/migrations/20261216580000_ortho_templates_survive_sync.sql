-- Ortho plan templates survive the catalog sync (2026-12-16). After #1511 the 4 manual templates ORTHO-0000131..134 (owner «عندنا انواع
-- التقويم في لايحة الاسعار») were created active, then switched off by the next clinic_reception.sync_catalog run: it retires every
-- template whose pricing_package_id is null or whose pricing package is gone (main chat 9, live verify 82342cba).
-- Fix: ONE anchored patch of that retire line — a MANUAL orthodontic template (pricing_package_id null AND orthodontic) is left alone.
-- Every other template behaves exactly as before. Then the latest version of each ORTHO-% manual orthodontic template is re-activated.
-- Retiring one by hand still works (the 'template' command / a direct update), only the sync no longer does it.
-- Rollback: supabase/rollbacks/20261216580000_ortho_templates_survive_sync.rollback.sql
begin;

do $$ declare d text; a constant text := 'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists('; begin
  if to_regclass('clinic_reception.ortho_sync_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'package_templates' and column_name = 'orthodontic') then
    raise exception 'عمود orthodontic مش موجود'; end if;
  d := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then
    raise exception 'سطر إيقاف القوالب في sync_catalog اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.ortho_sync_saved_defs(name text primary key, def text not null);
alter table clinic_reception.ortho_sync_saved_defs enable row level security;
revoke all on clinic_reception.ortho_sync_saved_defs from public, anon, authenticated;
insert into clinic_reception.ortho_sync_saved_defs values ('sync_catalog', pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure));

do $$ declare d text := pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure); begin
  execute replace(d,
    'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists(',
    'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and not (r.pricing_package_id is null and coalesce(r.orthodontic,false)) and (r.pricing_package_id is null or not exists(');
end $$;

-- the latest version of each manual ortho template comes back (they were switched off by the sync, not by a person)
update clinic_reception.package_templates t set active = true
 where t.code like 'ORTHO-%' and t.pricing_package_id is null and t.orthodontic and not t.active
   and t.version = (select max(x.version) from clinic_reception.package_templates x where x.workspace_id = t.workspace_id and x.code = t.code)
   and not exists (select 1 from clinic_reception.package_templates y where y.workspace_id = t.workspace_id and y.code = t.code and y.active);
commit;
