-- «إلغاء واسترداد» of every service of a patient who CAME can leave the booking «ملغي» with its reason, not «لم يحضر». OFF until the medical director answers:
--   clinic_reception.came_then_cancelled_on() is false = as today («لم يحضر»). What follows describes it switched on.
-- Before: the booking of a visit that closed with nothing left on it became 'no_show', so a patient who was there (and maybe paid and took his money back) counted in the
--   absence numbers, and his lead was told «المريض ماجاش للحجز».
-- Now: the same step writes 'cancelled' and the reason that was picked in the window. A laser follow-up this booking held goes back to «مطلوبة»: with 'no_show' the
--   follow-up engine reopened it as a missed session, and it must not stay tied to a cancelled booking.
-- Unchanged: the money, the visit (closed with its note), a real «لم يحضر» from the board, «الزيارة اتسجلت غلط» (the patient did not come), a wrongly entered service (the visit stays open).
-- One line of public.clinic_reception_cancel_refund, patched on an exact anchor. Past bookings are not touched.
-- Rollback: supabase/rollbacks/20270104305000_came_then_cancelled.rollback.sql — live test: tests/desk-fix-came-cancelled-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: a visit cancelled in full leaves the booking «لم يحضر»
create function clinic_reception.came_then_cancelled_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_reception.came_then_cancelled_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)', array['93c5e21418d4312dcdf92855129cdc88'], array['cc0d9d0cc2732834e92f342115edf307'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)', $q$update clinic_reception.appointments set status = 'no_show' where id = v.appointment_id and status in ('booked', 'arrived');$q$,
     $q$update clinic_reception.appointments set status = case when clinic_reception.came_then_cancelled_on() then 'cancelled' else 'no_show' end, cancel_reason = case when clinic_reception.came_then_cancelled_on() then left(label, 500) else cancel_reason end where id = v.appointment_id and status in ('booked', 'arrived');
        with x1 as (update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, updated_at = now()
                     where clinic_reception.came_then_cancelled_on() and booked_appointment_id = v.appointment_id and kind = 'laser' and status = 'booked' returning id)
          insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select x1.id, 'reopened', v.appointment_id::text, me from x1;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
