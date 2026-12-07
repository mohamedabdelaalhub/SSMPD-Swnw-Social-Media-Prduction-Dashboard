-- Rollback of 20261207700000_reception_assistant_pending.sql («✦ مساعد الاستقبال» pending step).
-- Held bookings still pending are cancelled first (their slot comes back); confirmed bookings and payments stay as normal records
-- (only the ✦ tag columns go away).
begin;
do $$ begin
  if to_regclass('cron.job') is not null then
    if exists (select 1 from cron.job where jobname = 'reception-assistant-sweep-1m') then perform cron.unschedule('reception-assistant-sweep-1m'); end if;
  end if;
end $$;
update clinic_reception.assistant_actions set expires_at = now() - interval '1 second' where state = 'pending';
select clinic_reception.assistant_sweep();
drop function if exists public.clinic_reception_assistant(uuid, text, jsonb);
drop function if exists public.clinic_reception_assistant_budget(numeric);
drop function if exists public.clinic_reception_assistant_usage_record(bigint, bigint, bigint, bigint);
drop function if exists public.clinic_reception_assistant_usage_take();
drop function if exists clinic_reception.assistant_today();
do $$
declare d text := (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_notifications_kind_check'
                     and c.conrelid = to_regclass('public.staff_notifications'));
begin
  if to_regclass('public.staff_notifications') is not null then delete from public.staff_notifications where kind = 'assistant_budget'; end if;
  if d is not null and position(', ''assistant_budget''::text' in d) > 0 then
    alter table public.staff_notifications drop constraint staff_notifications_kind_check;
    execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check ' || replace(d, ', ''assistant_budget''::text', '');
  end if;
end $$;
drop table if exists clinic_reception.assistant_usage_daily;
drop table if exists clinic_reception.assistant_settings;
drop function if exists clinic_reception.assistant_source_check(jsonb);
drop function if exists clinic_reception.assistant_can(uuid, text);
drop function if exists clinic_reception.assistant_sweep();
drop function if exists clinic_reception.assistant_system_command(uuid, text, jsonb, uuid);
alter table clinic_reception.payments drop column if exists assistant_action_id;
alter table clinic_reception.appointments drop column if exists assistant_action_id, drop column if exists assistant_pending,
  drop column if exists assistant_confirmed_by;
drop table if exists clinic_reception.assistant_actions;
commit;
