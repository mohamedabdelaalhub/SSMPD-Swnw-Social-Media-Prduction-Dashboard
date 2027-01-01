-- After midnight, nursing can work the patient who has just arrived (Dr. Dina 2026-12-29, request 85).
-- The working day changes at the cutoff (clinic_reception.today(), 04:00). A visit booked and arrived at 01:25 carries the new date, so until 04:00 it was in no
-- nursing list. Between midnight and the cutoff only:
--   * clinic_reception_nursing('day') also gives the bookings of the current calendar date that have ARRIVED (or are already finished); a booking of the new date
--     that has not arrived is not shown. Asking for a named date is unchanged.
--   * clinic_reception_performer('today') also gives the services of the visits opened since midnight (a visit is opened by the arrival), so step 3 works.
-- One condition of each query. At any other hour the calendar date is the working day and both answers are the same as before; at the cutoff the visit is in the
-- list by its own date, once. today(), business_day(), the rights and every other list, count, report and money function: unchanged.
-- Independent of 20261228160000 (either order). Rollback: supabase/rollbacks/20261228170000_nursing_after_midnight.rollback.sql · Live dry-run: tests/nursing-after-midnight-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text; r record;
begin
  -- 1 = the list of clinic_reception_nursing('day'), in whichever layer holds it · 2 = clinic_reception_performer('today'). One transaction: both or none.
  for r in select * from (values
      (1, $a$where a2.workspace_id = p_workspace and (a2.starts_at at time zone 'Africa/Cairo')::date = day$a$,
          $b$where a2.workspace_id = p_workspace and ((a2.starts_at at time zone 'Africa/Cairo')::date = day
                       -- after midnight, before the working day changes: also who already arrived on the new date
                       or (nullif(p->>'date', '') is null and (now() at time zone 'Africa/Cairo')::date > day and (a2.starts_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date and a2.status in ('arrived', 'completed')))$b$),
      (2, $a$and (v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()$a$,
          $b$and ((v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()
             -- after midnight, before the working day changes: also the visits opened since midnight
             or ((now() at time zone 'Africa/Cairo')::date > clinic_reception.today() and (v2.opened_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))$b$)) v(k, a, b) order by k loop
    select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f'
       and case r.k when 1 then p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%' else p.proname = 'clinic_reception_performer' or p.proname like 'performer\_before\_%' end
       and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة)', r.k, n; end if;
    d := pg_get_functiondef(f);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة)', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
commit;
