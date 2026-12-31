-- «إلغاء واسترداد» of every service of a patient who CAME: the booking is «ملغي» with its reason, not «لم يحضر».
-- Before: the booking of a visit that closed with nothing left on it became 'no_show', so a patient who was there (and maybe paid and took his money back) counted in the
--   absence numbers, and his lead was told «المريض ماجاش للحجز».
-- Now: the same step writes 'cancelled' and the reason that was picked in the window. A laser follow-up this booking held goes back to «مطلوبة»: with 'no_show' the
--   follow-up engine reopened it as a missed session, and it must not stay tied to a cancelled booking.
-- Unchanged: the money, the visit (closed with its note), a real «لم يحضر» from the board, «الزيارة اتسجلت غلط» (the patient did not come), a wrongly entered service (the visit stays open).
-- One line of public.clinic_reception_cancel_refund, patched on an exact anchor. Past bookings are not touched.
-- Rollback: supabase/rollbacks/20261231750000_came_then_cancelled.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.clinic_reception_cancel_refund$',
       $a$update clinic_reception.appointments set status = 'no_show' where id = v.appointment_id and status in ('booked', 'arrived');$a$,
       $b$update clinic_reception.appointments set status = 'cancelled', cancel_reason = left(label, 500) where id = v.appointment_id and status in ('booked', 'arrived');
        with x1 as (update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, updated_at = now()
                     where booked_appointment_id = v.appointment_id and kind = 'laser' and status = 'booked' returning id)
          insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select x1.id, 'reopened', v.appointment_id::text, me from x1;$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
