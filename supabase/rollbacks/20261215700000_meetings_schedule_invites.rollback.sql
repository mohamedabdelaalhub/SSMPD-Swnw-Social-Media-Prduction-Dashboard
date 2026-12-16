-- Rollback of 20261215700000_meetings_schedule_invites.sql («الاجتماعات» الجزء التاني: تحديد الاجتماع، الدعوات، التذكير، الحضور).
-- DROPS the scheduled meetings, invites, answers, join times and their notices (export them first if needed). Part 1 (summaries,
-- checklists, tasks) stays as it is. The 🔔 bell goes back to the function it wrapped.
begin;
do $$ begin
  if to_regprocedure('cron.unschedule(text)') is not null then
    begin perform cron.unschedule('meetings-tick-1m'); exception when others then null; end;
  end if;
end $$;
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_meetings()') is null then return; end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'clinic_finance' and p.proname = 'home_inbox_before_unread_daily'
             and p.prosrc like '%meetings.inbox_merge%') then
    drop function clinic_finance.home_inbox_before_unread_daily();
    alter function clinic_finance.home_inbox_before_meetings() rename to home_inbox_before_unread_daily;
  elsif exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'personal_home_inbox'
             and p.prosrc like '%meetings.inbox_merge%') then
    drop function public.personal_home_inbox();
    alter function clinic_finance.home_inbox_before_meetings() set schema public;
    alter function public.home_inbox_before_meetings() rename to personal_home_inbox;
    grant execute on function public.personal_home_inbox() to authenticated;
  end if;
end $$;
drop function if exists public.meeting_schedule_options();
drop function if exists public.meeting_schedule_save(jsonb);
drop function if exists public.meeting_schedule_cancel(uuid);
drop function if exists public.meeting_schedules();
drop function if exists public.meeting_schedule_detail(uuid);
drop function if exists public.meeting_schedule_link(uuid, uuid);
drop function if exists public.meeting_nudge_late(uuid);
drop function if exists public.meeting_my();
drop function if exists public.meeting_invite(uuid);
drop function if exists public.meeting_rsvp(uuid, boolean, text);
drop function if exists public.meeting_join(uuid);
drop function if exists public.meeting_late(uuid);
drop function if exists public.meeting_absent(uuid, text);
drop function if exists public.meeting_notice_done(uuid[]);
drop function if exists meetings.inbox_merge(jsonb);
drop function if exists meetings.inbox_feed();
drop function if exists meetings.maybe_tick();
drop function if exists meetings.tick();
drop function if exists meetings.schedule_row(meetings.schedules);
drop function if exists meetings.invite_row(meetings.invites, meetings.schedules);
drop function if exists meetings.notify(uuid, text, boolean);
drop function if exists meetings.carry(timestamptz, uuid);
drop function if exists meetings.kind_txt(text);
drop function if exists meetings.active(uuid);
drop function if exists meetings.when_txt(timestamptz);
drop function if exists meetings.time_txt(timestamptz);
drop table if exists meetings.notices;
drop table if exists meetings.invites;
drop table if exists meetings.ticker;
drop table if exists meetings.schedules;
notify pgrst, 'reload schema';
commit;
