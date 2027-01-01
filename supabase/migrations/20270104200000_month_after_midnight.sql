-- A new month starts at midnight in Cairo, not at 02:00 (03:00 in summer).
-- Before: entering payroll, a month's depreciation and an old asset compared the month with date_trunc('month', now()), which is the month in UTC. Between 00:00 and 02:00 Cairo time
--   (03:00 in summer) on day 1 the new month was refused as «في المستقبل».
-- Now the three use the Cairo date, like the month checks next to them (insurance and tax payments, supplier discount, month-end accounts). The Cairo date, not the work day that turns at 04:00:
--   with the work day the refusal would last until 04:00. The day an entry is posted on and the month it is charged to (20270101500000) are not changed.
-- clinic_finance.cairo_month(p_now) has the clock as a parameter, so that a test can set it. No row is changed.
-- Rollback: supabase/rollbacks/20270104200000_month_after_midnight.rollback.sql — live test: tests/month-after-midnight-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
create function clinic_finance.cairo_month(p_now timestamptz default now()) returns date language sql stable set search_path = pg_catalog as $$
  select date_trunc('month', p_now at time zone 'Africa/Cairo')::date $$;
revoke all on function clinic_finance.cairo_month(timestamptz) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', array['2fef6e455803db2d940a4e16ad333fec'], array['22550f138c6eda95b47215d8c45ca2c8']),
    ('public.clinic_finance_month_depreciation(text,jsonb)', array['a813c474cd4dd1d23546424cd6dea461'], array['7125704c69e9a91c93f625c98256b7d8']),
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', array['348d46e5a6e35c2d54771fbc1c4f0bf2'], array['504b41fe25cd47a90dd757e733b5dd59'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>date_trunc('month',now())::date or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$,
     $q$mon>clinic_finance.cairo_month() or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>date_trunc('month',now())::date or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$,
     $q$mon>clinic_finance.cairo_month() or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$),
    ('public.clinic_finance_month_depreciation(text,jsonb)', $q$this_month date := date_trunc('month', now())::date;$q$,
     $q$this_month date := clinic_finance.cairo_month();$q$),
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', $q$make_interval(months=>elapsed))::date>date_trunc('month',now())::date$q$,
     $q$make_interval(months=>elapsed))::date>clinic_finance.cairo_month()$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
