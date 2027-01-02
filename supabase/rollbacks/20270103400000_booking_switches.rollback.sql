-- Rollback of 20270103400000_booking_switches: its own table and three functions. The two files that lean on it go first.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.booking_order_settings') is null then raise exception 'الملف مش مطبق'; end if;
  if to_regclass('clinic_reception.booking_documents') is not null or to_regclass('clinic_reception.booking_mix_settings') is not null then
    raise exception 'ارجع عن 20270103420000 و20270103410000 الأول'; end if;
end $$;
drop function public.clinic_reception_booking_switches(uuid, text, jsonb);
drop function clinic_reception.booking_switch_users(jsonb);
drop function clinic_reception.booking_switch_mine(uuid[]);
drop table clinic_reception.booking_order_settings;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
