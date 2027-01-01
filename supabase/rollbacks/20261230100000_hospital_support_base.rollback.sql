-- Rollback of 20261230100000_hospital_support_base: the five public functions and the schema «hospital» go; nothing else was changed.
-- The services' own migrations are rolled back first (their public functions stop this file). It refuses when a branch left setup mode.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
  if exists (select 1 from hospital.services) then raise exception 'ارجع عن ملفات الخدمات الأول'; end if;
end $$;
drop function public.hospital_file(uuid, uuid, text), public.hospital_home(), public.hospital_admin(uuid), public.hospital_admin_act(uuid, text, jsonb), public.hospital_notice_seen(uuid, bigint);
drop schema hospital cascade;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
