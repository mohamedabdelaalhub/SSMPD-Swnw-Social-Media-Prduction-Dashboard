-- «بلاغات الغلطات»: a report waiting for a refund («الفلوس هترجع») is not closed as refunded while the money is still the patient's credit. OFF until the financial manager answers.
-- Today a note is enough, whatever happened to the money. clinic_finance.refund_report_checked_on() is false = as today. True = closing is refused when the patient's credit still covers the
-- amount of this report and nothing of that size was paid back out of it since the correction was approved (credit used on a service is not money given back); if the patient chose to leave it as credit the window says so (keep_credit) and the
-- history keeps it. Reports already closed are not touched.
-- Rollback: supabase/rollbacks/20270104221000_refund_report_close.rollback.sql — live test: tests/check-fix-refund-report-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: a report waiting for a refund closes with a note
create function clinic_finance.refund_report_checked_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.refund_report_checked_on() from public, anon, authenticated;
-- what a «refund due» report still has to give back: its amount, when the patient's credit still covers it and nothing of that size was paid out of the credit since the approval; else 0. Credit used on a service («تنفيذ» or «إنهاء الزيارة») is not money given back
create function clinic_reception.report_credit_left(p_report uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select x.owed from (
    select (e.impact->>'credit')::numeric owed, -clinic_reception.balance(e.workspace_id, '2150', 'patient_id', a.patient_id::text) credit,
           (select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
             where j.workspace_id = e.workspace_id and l.account = '2150' and j.dimensions->>'patient_id' = a.patient_id::text and j.created_at > coalesce(e.decided_at, e.handled_at)
               and j.source <> 'credit_apply') gone
      from clinic_reception.error_reports e join clinic_reception.appointments a on a.id = e.appointment_id
     where e.id = p_report and e.status = 'refund_due') x where x.owed > 0 and x.credit >= x.owed and x.gone < x.owed), 0) $$;
revoke all on function clinic_reception.report_credit_left(uuid) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', array['614549a4c751c903f354fabea1b99160'], array['bf48de9d18948ab55e7c6302c727b746'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$,
     $q$    if clinic_finance.refund_report_checked_on() and e.status = 'refund_due' and not coalesce((p->>'keep_credit')::boolean, false) and clinic_reception.report_credit_left(e.id) > 0 then
      raise exception 'الفلوس لسه ما اترجعتش: % جنيه لسه رصيد للمريض. رجّعها من الاستقبال الأول، أو علّم إن المريض سايبها رصيد', trim_scale(clinic_reception.report_credit_left(e.id)) using hint = 'still_credit'; end if;
    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$'step', case when e.status = 'open' then 'no_fix' else 'refunded' end,$q$,
     $q$'step', case when e.status = 'open' then 'no_fix' when coalesce((p->>'keep_credit')::boolean, false) then 'kept_credit' else 'refunded' end,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
