-- Exact way back of 20270104221000_refund_report_close.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', array['bf48de9d18948ab55e7c6302c727b746'], array['614549a4c751c903f354fabea1b99160'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$'step', case when e.status = 'open' then 'no_fix' when coalesce((p->>'keep_credit')::boolean, false) then 'kept_credit' else 'refunded' end,$q$,
     $q$'step', case when e.status = 'open' then 'no_fix' else 'refunded' end,$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$    if clinic_finance.refund_report_checked_on() and e.status = 'refund_due' and not coalesce((p->>'keep_credit')::boolean, false) and clinic_reception.report_credit_left(e.id) > 0 then
      raise exception 'الفلوس لسه ما اترجعتش: % جنيه لسه رصيد للمريض. رجّعها من الاستقبال الأول، أو علّم إن المريض سايبها رصيد', trim_scale(clinic_reception.report_credit_left(e.id)) using hint = 'still_credit'; end if;
    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$,
     $q$    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.report_credit_left(uuid);
drop function clinic_finance.refund_report_checked_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
