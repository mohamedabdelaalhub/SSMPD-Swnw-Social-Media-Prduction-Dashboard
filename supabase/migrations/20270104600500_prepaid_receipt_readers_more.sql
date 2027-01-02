-- Needs 20270104600000. The other readers that looked only for invoices paid DIRECTLY by a receipt now read clinic_reception.receipt_pays (directly, or through the credit its invoice used):
--   1) clinic_finance.dept_net_month (and staff_net_ratio, staff_net_breakdown from it): the doctor's fee, the cuts and the supplies are set against the receipt that paid them. From January 2027 on: an
--      earlier month reads exactly as it did, so no past target or bonus moves.
--   2) clinic_finance.employee_debt_before_arrival: a cash receipt taken before «إنهاء» can be turned into «على حساب الموظف», by the same rules (cash, one line, not refunded, the same two people).
--   3) clinic_reception.refund_settlement_quote: the receipt, its drawer, its method and the timing of the refund.
--   4) clinic_reception.corrections_before_case_doctor («بلاغات الغلطات»): the visit's receipts are listed and can be corrected from the report.
--   5) clinic_finance.workday_case and workday_case_before_opener: when no shift is found by time, the shift of the receipt.
-- Nothing is posted and no row is changed. A receipt that pays its invoice directly reads exactly as before.
-- Rollback: supabase/rollbacks/20270104600500_prepaid_receipt_readers_more.rollback.sql — live test: tests/prepaid-readers-more-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.receipt_pays') is null then raise exception 'طبّق 20270104600000 أولًا — لم يُطبَّق أي شيء'; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.dept_net_month(date,uuid)', 'fb76ec018edaf4e5134a52921600e0ac', '1485c537b0684637656d813133ea2c69'),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', '8cfd6d64c24331cabcbde7082b15f09a', 'a71c412cbcdf9941d9038177628eb535'),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', '1fde198d9d27278048de634a0b4e93a5', 'cf62adab8c0417423d5e1d7f2b93892b'),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', '614549a4c751c903f354fabea1b99160', '22738de648a01ef589c3275a53867711'),
    ('clinic_finance.workday_case(uuid)', '44fe65e4c78ebfea7cdc35896030a12e', 'f6168ed95cf84371cd3e50ebb2126bed'),
    ('clinic_finance.workday_case_before_opener(uuid)', 'edf515d92edd1299eac488957e557f4b', 'c334cfe03c42a85735f5bbb3d1afc500')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.dept_net_month(date,uuid)', $q$    left join clinic_reception.allocations al on al.payment_id = p.id
$q$,
     $q$    left join clinic_reception.receipt_pays al on al.payment_id = p.id and (al.via = 'direct' or m0 >= date '2027-01-01')   -- also paid before it was posted; earlier months as they were (20270104600500)
$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$sum(a2.amount) amount, count(*) c from clinic_reception.allocations a2$q$,
     $q$sum(a2.amount) amount, count(*) c from clinic_reception.receipt_pays a2$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.allocations a3 where$q$,
     $q$(select count(*) from clinic_reception.receipt_pays a3 where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.allocations where payment_id = pay.id) <> 1$q$,
     $q$(select count(*) from clinic_reception.receipt_pays where payment_id = pay.id) <> 1$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$select al.amount into amt from clinic_reception.allocations al where$q$,
     $q$select al.amount into amt from clinic_reception.receipt_pays al where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$where id = (select invoice_id from clinic_reception.allocations where payment_id = pay.id);$q$,
     $q$where id = (select invoice_id from clinic_reception.receipt_pays where payment_id = pay.id);$q$),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', $q$select py.* into v_pay from clinic_reception.allocations al$q$,
     $q$select py.* into v_pay from clinic_reception.receipt_pays al$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$and exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$,
     $q$and exists (select 1 from clinic_reception.receipt_pays al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.allocations al$q$,
     $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.receipt_pays al$q$),
    ('clinic_finance.workday_case(uuid)', $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$),
    ('clinic_finance.workday_case_before_opener(uuid)', $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
