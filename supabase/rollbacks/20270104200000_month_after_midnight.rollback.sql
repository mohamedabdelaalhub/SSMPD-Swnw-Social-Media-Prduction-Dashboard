-- Exact way back of 20270104200000_month_after_midnight.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', array['504b41fe25cd47a90dd757e733b5dd59'], array['348d46e5a6e35c2d54771fbc1c4f0bf2']),
    ('public.clinic_finance_month_depreciation(text,jsonb)', array['7125704c69e9a91c93f625c98256b7d8'], array['a813c474cd4dd1d23546424cd6dea461']),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', array['22550f138c6eda95b47215d8c45ca2c8'], array['2fef6e455803db2d940a4e16ad333fec'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', $q$make_interval(months=>elapsed))::date>clinic_finance.cairo_month()$q$,
     $q$make_interval(months=>elapsed))::date>date_trunc('month',now())::date$q$),
    ('public.clinic_finance_month_depreciation(text,jsonb)', $q$this_month date := clinic_finance.cairo_month();$q$,
     $q$this_month date := date_trunc('month', now())::date;$q$),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>clinic_finance.cairo_month() or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$,
     $q$mon>date_trunc('month',now())::date or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>clinic_finance.cairo_month() or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$,
     $q$mon>date_trunc('month',now())::date or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.cairo_month(timestamptz);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
