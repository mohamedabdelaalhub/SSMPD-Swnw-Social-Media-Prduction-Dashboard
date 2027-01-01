-- A reception message that is too old is never sent (2026-12-24, before any sender is connected).
-- Cause: no message was ever delivered (no sender exists yet) and 2,390 approved messages are waiting, most of them about visits that
-- are over. clinic_reception_message_claim checks the date of confirmation / reminder / reschedule / doctor_booking / money_returned
-- only; feedback_request, journey_arrived, queue_called and the others have NO age limit there. The day a sender is connected,
-- patients would get «دورك دلوقتي» or «قيّم تجربتك» about visits from weeks ago.
-- Now ONE rule, clinic_reception.message_still_useful, is asked at both doors: when the sender takes a message
-- (clinic_reception_message_claim) and again just before sending (clinic_reception_message_validate):
--   queue_called                                              30 minutes after it was written
--   journey_arrived / doctor_arrival                          2 hours
--   doctor_delay / help_ack                                   the same Cairo day only
--   feedback_request / result_ready / followup_reminder /
--   followup_booking_offer / money_returned                   2 days (the limit money_returned already has)
--   confirmation / reminder / reschedule / doctor_booking     until the visit starts (as today)
--   cancellation                                              until the end of the visit's Cairo day
--   any kind not listed here                                  not sent (a new kind must be given its limit)
-- It only narrows: every check that is there today stays. No message row is changed or deleted, nothing is sent by this file.
-- Rollback: supabase/rollbacks/20261223320000_reception_message_expiry.rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$ declare d text; begin
  if to_regprocedure('clinic_reception.message_still_useful(text,timestamptz,timestamptz)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_message_claim(integer)') is null
     or to_regprocedure('public.clinic_reception_message_validate(uuid,uuid)') is null then
    raise exception 'دوال رسائل الاستقبال غير موجودة'; end if;
  d := pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure);
  if (length(d) - length(replace(d, 'o.attempts<5 and ', ''))) / length('o.attempts<5 and ') <> 2 then
    raise exception 'clinic_reception_message_claim اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure);
  if (length(d) - length(replace(d, 'o.delivered_at is null and ', ''))) / length('o.delivered_at is null and ') <> 1 then
    raise exception 'clinic_reception_message_validate اتغيّرت (md5 %)', md5(d); end if;
end $$;

create function clinic_reception.message_still_useful(p_kind text, p_written timestamptz, p_visit timestamptz) returns boolean
language sql stable set search_path = pg_catalog, public as $$
  select coalesce(case
    when p_kind = 'queue_called' then p_written > now() - interval '30 minutes'
    when p_kind in ('journey_arrived', 'doctor_arrival') then p_written > now() - interval '2 hours'
    when p_kind in ('doctor_delay', 'help_ack') then
      (p_written at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date
    when p_kind in ('feedback_request', 'result_ready', 'followup_reminder', 'followup_booking_offer', 'money_returned') then
      p_written > now() - interval '2 days'
    when p_kind in ('confirmation', 'reminder', 'reschedule', 'doctor_booking') then p_visit > now()
    when p_kind = 'cancellation' then
      (p_visit at time zone 'Africa/Cairo')::date >= (now() at time zone 'Africa/Cairo')::date
    else false end, false)
$$;
revoke all on function clinic_reception.message_still_useful(text, timestamptz, timestamptz) from public, anon, authenticated;

do $$ begin
  execute replace(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure),
    'o.attempts<5 and ', 'o.attempts<5 and clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ');
  execute replace(pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure),
    'o.delivered_at is null and ', 'o.delivered_at is null and clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ');
end $$;
-- <<< body <<<
commit;
