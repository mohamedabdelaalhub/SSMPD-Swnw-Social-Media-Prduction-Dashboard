-- Rollback of 20261231910000_customer_message_dates.sql: both functions go back letter for letter (md5 checked). No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare q text := pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure);
        r text := pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure);
begin
  if md5(q) <> 'e7ea50405db942531095d6f57222c45a' or md5(r) <> 'd241224bcbe80861fd3ee1cf8b29a40c' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  q := replace(q, $b$||coalesce(v_patient||'، ','')
      ||'يوم '||replace(meetings.when_txt(new.starts_at),' · ',' الساعة ')||'، '$b$, $a$||coalesce(v_patient,'المريض')||'، '
      ||to_char(new.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')||'، '$a$);
  r := replace(r, $b$'يوم '||replace(meetings.when_txt(a.starts_at),' · ',' الساعة ')$b$, $a$to_char(a.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')$a$);
  execute q; execute r;
  if md5(pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure)) <> '133e5316456736cd103c338ca4cb4ca1' or md5(pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure)) <> '53bf1364280516ac64074592deffd283' then
    raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
