-- A full rebuild of the reception catalogue must fit in the staff limit (8 s). It runs on the first reception load after a price list changes
-- or starts / ends: every service gets a new version. Measured 25 s on the server, so that load would time out, roll back, and repeat.
-- For EACH service the sync switched off every old version again (also the ones already off, each firing its row triggers) and looked up the
-- service's versions by code without an index. Two changes, same result:
--   1. an index on (workspace_id, code, version);
--   2. the switch-off line touches only the version that is still active (one anchored patch, old body saved).
-- Rollback: supabase/rollbacks/20261223060000_catalog_rebuild_speed.rollback.sql — live dry-run (before / after timing): tests/catalog-rebuild-speed-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ declare n int; begin
  if to_regclass('clinic_reception.catalog_speed_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'clinic_reception' and position('update clinic_reception.services set active=false where workspace_id=p_workspace and (pricing_service_id=x.id or code=x.booking_code);' in p.prosrc) > 0;
  if n <> 1 then raise exception 'سطر إيقاف النسخة القديمة في مزامنة الكتالوج موجود في % دالة (المتوقع 1)', n; end if;
end $$;
-- >>> body >>>
create table clinic_reception.catalog_speed_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.catalog_speed_saved_defs enable row level security;
revoke all on clinic_reception.catalog_speed_saved_defs from public, anon, authenticated;
create index reception_service_code_version on clinic_reception.services(workspace_id, code, version desc);
do $$ declare fn oid; d text; a constant text := 'update clinic_reception.services set active=false where workspace_id=p_workspace and (pricing_service_id=x.id or code=x.booking_code);';
  b constant text := 'update clinic_reception.services set active=false where workspace_id=p_workspace and active and (pricing_service_id=x.id or code=x.booking_code);'; begin
  select p.oid into fn from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'clinic_reception' and position(a in p.prosrc) > 0;
  d := pg_get_functiondef(fn);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'السطر مكرر جوه الدالة'; end if;
  insert into clinic_reception.catalog_speed_saved_defs values (fn::regprocedure::text, d);
  execute replace(d, a, b);
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
