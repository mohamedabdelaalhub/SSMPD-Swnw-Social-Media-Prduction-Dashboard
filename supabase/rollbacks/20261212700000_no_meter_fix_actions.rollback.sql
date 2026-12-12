-- Rollback of 20261212700000_no_meter_fix_actions.sql: the bell chain goes back to the layer below, the report and the last-reading
-- function go back to their saved bodies (20261127300000), the actions / helpers are dropped.
-- The device rows keep the readings people fixed (they are the right numbers); the review / ask tables are dropped with their history
-- (the audit rows 'no_meter_fix' / 'no_meter_ok' / 'no_meter_undo' / 'no_meter_ask' stay). «في غلطة» reports already filed stay.
begin;

do $$ begin
  if to_regclass('clinic_reception.no_meter_fix_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
end $$;

do $$ declare inner_def text; top_def text; begin
  if to_regprocedure('clinic_finance.home_inbox_before_no_meter_asks()') is not null then
    inner_def := case when to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null
                      then pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')) end;
    top_def := case when to_regprocedure('public.personal_home_inbox()') is not null
                    then pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')) end;
    if coalesce(inner_def, '') like '%no_meter_ask_inbox_merge%' then
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_no_meter_asks() rename to home_inbox_before_unread_daily;
    elsif coalesce(top_def, '') like '%no_meter_ask_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_no_meter_asks() set schema public;
      alter function public.home_inbox_before_no_meter_asks() rename to personal_home_inbox;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      raise exception 'سلسلة الجرس اتغيّرت بعد الملف ده — راجعها يدوي';
    end if;
  end if;
end $$;
do $$ begin
  if to_regclass('public.personal_notice_reads') is not null then delete from public.personal_notice_reads where notice_key like 'nma:%'; end if;
end $$;

do $$ declare n text; begin
  foreach n in array array['no_meter_sessions', 'device_last_reading'] loop
    execute (select def from clinic_reception.no_meter_fix_saved_defs where name = n);
  end loop;
end $$;
revoke all on function public.clinic_reception_no_meter_sessions(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_no_meter_sessions(uuid, date, date) to authenticated;

drop function if exists public.clinic_reception_no_meter_review(uuid, text, jsonb);
drop function if exists clinic_reception.no_meter_ask_inbox_merge(jsonb);
drop function if exists clinic_reception.no_meter_ask_feed();
drop function if exists clinic_reception.no_meter_row(uuid);
drop function if exists clinic_reception.no_meter_num(numeric);
drop function if exists clinic_reception.no_meter_name(uuid);
drop function if exists clinic_reception.no_meter_manager(uuid);
drop table if exists clinic_reception.no_meter_asks;
drop table if exists clinic_reception.no_meter_reviews;
drop table clinic_reception.no_meter_fix_saved_defs;

commit;
