-- Exact way back of 20270104305000_came_then_cancelled.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)', array['cc0d9d0cc2732834e92f342115edf307'], array['93c5e21418d4312dcdf92855129cdc88'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)', $q$update clinic_reception.appointments set status = case when clinic_reception.came_then_cancelled_on() then 'cancelled' else 'no_show' end, cancel_reason = case when clinic_reception.came_then_cancelled_on() then left(label, 500) else cancel_reason end where id = v.appointment_id and status in ('booked', 'arrived');
        with x1 as (update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, updated_at = now()
                     where clinic_reception.came_then_cancelled_on() and booked_appointment_id = v.appointment_id and kind = 'laser' and status = 'booked' returning id)
          insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select x1.id, 'reopened', v.appointment_id::text, me from x1;$q$,
     $q$update clinic_reception.appointments set status = 'no_show' where id = v.appointment_id and status in ('booked', 'arrived');$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.came_then_cancelled_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
