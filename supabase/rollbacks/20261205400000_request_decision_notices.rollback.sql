-- Rollback of 20261205400000_request_decision_notices.sql: the bell chain goes back to the layer below, the triggers, the table,
-- the RPC and the helpers are dropped. Nothing else is touched (the request tables and their data stay as they are).
begin;

do $$ declare t text; inner_def text; top_def text; begin
  foreach t in array array['clinic_reception.requests', 'clinic_reception.discount_requests', 'clinic_reception.legacy_package_requests',
                            'clinic_reception.family_legacy_visits', 'clinic_reception.source_fixes', 'clinic_reception.patient_note_requests',
                            'clinic_reception.follow_up_extensions', 'clinic_reception.pharmacy_purchases', 'clinic_finance.doctor_payouts',
                            'clinic_finance.drawer_requests'] loop
    if to_regclass(t) is not null then execute format('drop trigger if exists trg_request_decision_notify on %s', t); end if;
  end loop;
  if to_regprocedure('clinic_finance.home_inbox_before_request_decisions()') is not null then
    inner_def := case when to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null
                      then pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')) end;
    top_def := case when to_regprocedure('public.personal_home_inbox()') is not null
                    then pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')) end;
    if coalesce(inner_def, '') like '%request_decision_inbox_merge%' then
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_request_decisions() rename to home_inbox_before_unread_daily;
    elsif coalesce(top_def, '') like '%request_decision_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_request_decisions() set schema public;
      alter function public.home_inbox_before_request_decisions() rename to personal_home_inbox;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      raise exception 'سلسلة الجرس اتغيّرت بعد الملف ده — راجعها يدوي';
    end if;
  end if;
end $$;

drop function if exists public.clinic_reception_decision_notice(uuid);
drop function if exists clinic_reception.request_decision_inbox_merge(jsonb);
drop function if exists clinic_reception.request_decision_notices_feed();
drop function if exists clinic_reception.decision_message(public.request_decision_notices);
drop function if exists clinic_reception.request_decision_notify();
drop function if exists clinic_reception.decision_patient_label(uuid);
do $$ begin
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'request_decision_notices') then
    execute 'alter publication supabase_realtime drop table public.request_decision_notices';
  end if;
end $$;
drop table if exists public.request_decision_notices;

delete from public.personal_notice_reads where notice_key like 'rqd:%';

commit;
