-- Rollback of 20261206110000_app_toasts.sql: the trigger, the functions and the two tables go. Bookings and request decisions are
-- untouched (the 🔔 bell keeps working as before).
begin;
drop trigger if exists trg_booking_notice on clinic_reception.appointments;
drop function if exists clinic_reception.booking_notice_on_insert();
drop function if exists public.app_toasts_dismiss(text, uuid[]);
drop function if exists public.app_toasts_feed();
drop table if exists public.app_toast_dismissals;
do $$ begin
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'booking_notices') then
    execute 'alter publication supabase_realtime drop table public.booking_notices';
  end if;
end $$;
drop table if exists public.booking_notices;
drop function if exists public.booking_notice_visible(text);
commit;
