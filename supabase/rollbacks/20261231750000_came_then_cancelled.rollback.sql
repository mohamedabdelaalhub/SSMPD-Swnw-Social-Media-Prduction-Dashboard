-- Rollback of 20261231750000_came_then_cancelled: the booking becomes «لم يحضر» again. Bookings cancelled meanwhile keep «ملغي» with their reason.
begin;
-- >>> rollback >>>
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
          insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select x1.id, 'reopened', v.appointment_id::text, me from x1;$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
