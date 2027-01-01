-- Live dry-run of 20261231910000_customer_message_dates: ONE transaction that ends in ROLLBACK. Nothing is kept and nothing is sent.
-- The migration body and the rollback body are copied verbatim (tests/customer-message-dates-sql.cjs checks it). No row is read or written.
begin;
create temp table _r(n serial, step text, ok boolean, detail text);
create temp table _defs as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, p.prosecdef s, p.proacl::text g
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_reception', 'meetings') and p.prokind = 'f';
-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare q text := pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure);
        r text := pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure);
begin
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
-- <<< body <<<
insert into _r(step, ok, detail) select '1 two functions changed, rights the same', count(*) filter (where p.d <> b.d) = 2 and bool_and(p.s = b.s and p.g is not distinct from b.g), string_agg(b.sig, ', ') filter (where p.d <> b.d)
  from _defs b join (select q.oid::regprocedure::text sig, md5(pg_get_functiondef(q.oid)) d, q.prosecdef s, q.proacl::text g from pg_proc q join pg_namespace s on s.oid = q.pronamespace
    where s.nspname in ('public', 'clinic_reception', 'meetings') and q.prokind = 'f') p using (sig);
insert into _r(step, ok, detail) select '2 the words of a date', x = 'يوم الخميس 31 ديسمبر الساعة 8:55 م', x from (select 'يوم ' || replace(meetings.when_txt('2026-12-31 20:55 Africa/Cairo'), ' · ', ' الساعة ') x) t;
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
insert into _r(step, ok, detail) select '3 the rollback puts both back, letter for letter', count(*) = 0, string_agg(b.sig, ', ')
  from _defs b join pg_proc p on p.oid::regprocedure::text = b.sig where md5(pg_get_functiondef(p.oid)) <> b.d;
insert into _r(step, ok, detail) select '99 all rows', bool_and(ok is true) and count(*) = 3, null from _r;
select n, step, ok, detail from _r order by n;
rollback;
