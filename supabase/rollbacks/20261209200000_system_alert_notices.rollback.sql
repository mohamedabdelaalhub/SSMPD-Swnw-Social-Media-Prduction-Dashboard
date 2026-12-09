-- Rollback of 20261209200000_system_alert_notices.sql: the bell chain goes back to the layer below; the RPCs, the fan-out, the
-- recipients list and the table are dropped. ops_private itself stays (other features use it). The whatsapp-alert edge function must
-- be redeployed without the system_kind call too (it ignores a failing call, so the order does not matter).
begin;

do $$ declare inner_def text; top_def text; begin
  if to_regprocedure('clinic_finance.home_inbox_before_system_alerts()') is not null then
    inner_def := case when to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null
                      then pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')) end;
    top_def := case when to_regprocedure('public.personal_home_inbox()') is not null
                    then pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')) end;
    if coalesce(inner_def, '') like '%system_alert_inbox_merge%' then
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_system_alerts() rename to home_inbox_before_unread_daily;
    elsif coalesce(top_def, '') like '%system_alert_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_system_alerts() set schema public;
      alter function public.home_inbox_before_system_alerts() rename to personal_home_inbox;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      raise exception 'سلسلة الجرس اتغيّرت بعد الملف ده — راجعها يدوي';
    end if;
  end if;
end $$;

drop function if exists public.system_alert_notice(uuid);
drop function if exists ops_private.system_alert_inbox_merge(jsonb);
drop function if exists ops_private.system_alert_notices_feed();
drop function if exists public.system_alert_notify(text, text);
drop function if exists ops_private.system_alert_fanout(text, text);
drop function if exists ops_private.system_alert_recipients();
drop table if exists ops_private.system_alert_extra;
do $$ begin
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'system_alert_notices') then
    execute 'alter publication supabase_realtime drop table public.system_alert_notices';
  end if;
end $$;
drop table if exists public.system_alert_notices;
do $$ begin
  if to_regclass('public.personal_notice_reads') is not null then delete from public.personal_notice_reads where notice_key like 'sys:%'; end if;
end $$;

commit;
