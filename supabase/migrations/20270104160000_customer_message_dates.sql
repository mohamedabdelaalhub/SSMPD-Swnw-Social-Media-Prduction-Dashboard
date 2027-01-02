-- The date in the customer's booking messages, in words (full screen check 2026-12-31). The confirmation / change-of-time texts carried the database's own
-- format: «تم تأكيد حجزك في عيادات سونو: …، 2026-12-31 20:55، …». Now: «…، يوم الخميس 31 ديسمبر الساعة 8:55 م، …» (Egypt time, English digits), with
-- the existing meetings.when_txt(). A booking without a name no longer says «المريض» to the customer (owner 2026-12-31: that word is internal).
-- Two function bodies change in those pieces only (md5 before and after); signatures, rights, triggers, kinds and versions stay. Messages already prepared are
-- not rewritten, the doctors' messages stay as they are, and nothing is sent by this file.
-- Rollback: supabase/rollbacks/20270104160000_customer_message_dates.rollback.sql · PGlite: tests/customer-message-dates-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare q text := pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure);
        r text := pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure);
begin
  if md5(q) = 'e7ea50405db942531095d6f57222c45a' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('meetings.when_txt(timestamptz)') is null then raise exception 'طبّق 20261215700000 الأول'; end if;
  if md5(q) <> '133e5316456736cd103c338ca4cb4ca1' or md5(r) <> '53bf1364280516ac64074592deffd283' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  q := replace(q, $a$||coalesce(v_patient,'المريض')||'، '
      ||to_char(new.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')||'، '$a$, $b$||coalesce(v_patient||'، ','')
      ||'يوم '||replace(meetings.when_txt(new.starts_at),' · ',' الساعة ')||'، '$b$);
  r := replace(r, $a$to_char(a.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')$a$, $b$'يوم '||replace(meetings.when_txt(a.starts_at),' · ',' الساعة ')$b$);
  execute q; execute r;
  if md5(pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure)) <> 'e7ea50405db942531095d6f57222c45a' or md5(pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure)) <> 'd241224bcbe80861fd3ee1cf8b29a40c' then
    raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
