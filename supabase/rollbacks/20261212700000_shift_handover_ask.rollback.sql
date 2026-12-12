-- Rollback of 20261212700000_shift_handover_ask.sql: the bell chain, the manager list and the employee state go back to the layer below;
-- the ask / open RPCs and the asks table are dropped (the asks themselves are only reminders: nothing else reads them).
begin;

do $$ declare inner_def text; top_def text; begin
  if to_regprocedure('clinic_finance.home_inbox_before_handover_ask()') is not null then
    inner_def := case when to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null
                      then pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')) end;
    top_def := case when to_regprocedure('public.personal_home_inbox()') is not null
                    then pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')) end;
    if coalesce(inner_def, '') like '%handover_ask_inbox_merge%' then
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_handover_ask() rename to home_inbox_before_unread_daily;
    elsif coalesce(top_def, '') like '%handover_ask_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_handover_ask() set schema public;
      alter function public.home_inbox_before_handover_ask() rename to personal_home_inbox;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      raise exception 'سلسلة الجرس اتغيّرت بعد الملف ده — راجعها يدوي';
    end if;
  end if;
end $$;

do $$ begin
  if to_regprocedure('clinic_reception.shift_watch_before_handover_ask()') is not null then
    drop function if exists public.clinic_reception_shift_watch();
    alter function clinic_reception.shift_watch_before_handover_ask() set schema public;
    alter function public.shift_watch_before_handover_ask() rename to clinic_reception_shift_watch;
    revoke all on function public.clinic_reception_shift_watch() from public, anon;
    grant execute on function public.clinic_reception_shift_watch() to authenticated;
  end if;
  if to_regprocedure('clinic_reception.shift_guard_before_handover_ask()') is not null then
    drop function if exists public.clinic_reception_shift_guard();
    alter function clinic_reception.shift_guard_before_handover_ask() set schema public;
    alter function public.shift_guard_before_handover_ask() rename to clinic_reception_shift_guard;
    revoke all on function public.clinic_reception_shift_guard() from public, anon;
    grant execute on function public.clinic_reception_shift_guard() to authenticated;
  end if;
end $$;

drop function if exists clinic_reception.handover_ask_inbox_merge(jsonb);
drop function if exists clinic_reception.handover_ask_feed();
drop function if exists public.clinic_reception_handover_ask_open(uuid);
drop function if exists public.clinic_reception_handover_ask(uuid);
drop function if exists clinic_reception.handover_ask_current(uuid);
drop table if exists clinic_reception.handover_asks;
do $$ begin
  if to_regclass('public.personal_notice_reads') is not null then delete from public.personal_notice_reads where notice_key like 'hoask:%'; end if;
end $$;

commit;
