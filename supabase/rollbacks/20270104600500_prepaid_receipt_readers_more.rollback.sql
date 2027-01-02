-- Way back of 20270104600500_prepaid_receipt_readers_more: every changed line exactly as it was. No row was changed by the file, none is changed here; a request already made stays.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.dept_net_month(date,uuid)', '1485c537b0684637656d813133ea2c69', 'fb76ec018edaf4e5134a52921600e0ac'),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', 'a71c412cbcdf9941d9038177628eb535', '8cfd6d64c24331cabcbde7082b15f09a'),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', 'cf62adab8c0417423d5e1d7f2b93892b', '1fde198d9d27278048de634a0b4e93a5'),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', '22738de648a01ef589c3275a53867711', '614549a4c751c903f354fabea1b99160'),
    ('clinic_finance.workday_case(uuid)', 'f6168ed95cf84371cd3e50ebb2126bed', '44fe65e4c78ebfea7cdc35896030a12e'),
    ('clinic_finance.workday_case_before_opener(uuid)', 'c334cfe03c42a85735f5bbb3d1afc500', 'edf515d92edd1299eac488957e557f4b')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'هذا الملف غير مطبَّق'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.workday_case_before_opener(uuid)', $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$),
    ('clinic_finance.workday_case(uuid)', $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.receipt_pays al$q$,
     $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.allocations al$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$and exists (select 1 from clinic_reception.receipt_pays al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$,
     $q$and exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', $q$select py.* into v_pay from clinic_reception.receipt_pays al$q$,
     $q$select py.* into v_pay from clinic_reception.allocations al$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$where id = (select invoice_id from clinic_reception.receipt_pays where payment_id = pay.id);$q$,
     $q$where id = (select invoice_id from clinic_reception.allocations where payment_id = pay.id);$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$select al.amount into amt from clinic_reception.receipt_pays al where$q$,
     $q$select al.amount into amt from clinic_reception.allocations al where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.receipt_pays where payment_id = pay.id) <> 1$q$,
     $q$(select count(*) from clinic_reception.allocations where payment_id = pay.id) <> 1$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.receipt_pays a3 where$q$,
     $q$(select count(*) from clinic_reception.allocations a3 where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$sum(a2.amount) amount, count(*) c from clinic_reception.receipt_pays a2$q$,
     $q$sum(a2.amount) amount, count(*) c from clinic_reception.allocations a2$q$),
    ('clinic_finance.dept_net_month(date,uuid)', $q$    left join clinic_reception.receipt_pays al on al.payment_id = p.id and (al.via = 'direct' or m0 >= date '2027-01-01')   -- also paid before it was posted; earlier months as they were (20270104600500)
$q$,
     $q$    left join clinic_reception.allocations al on al.payment_id = p.id
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
