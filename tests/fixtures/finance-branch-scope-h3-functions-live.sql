CREATE OR REPLACE FUNCTION public.clinic_finance_business_command(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v uuid; pid uuid; mon date; due numeric := 0; ids uuid[]; r clinic_finance.business_requests%rowtype;
begin
  if p_action = 'request' and p_payload->>'kind' = 'payroll'
     and not exists (select 1 from clinic_finance.business_requests where token = p_token and created_by = public.my_admin_id()) then
    select id into pid from clinic_people.people where finance_subject = p_payload->>'subject';
    mon := nullif(p_payload->>'month', '')::date;
    if pid is not null and mon is not null then
      perform clinic_finance.employee_debt_materialize(pid);
      select coalesce(sum(i.amount), 0), array_agg(i.id) into due, ids
        from clinic_finance.employee_debt_installments i join clinic_finance.employee_debts d on d.id = i.debt_id
       where d.person_id = pid and d.status = 'approved' and i.payroll_id is null and i.month <= mon;
      if due > 0 then
        p_payload := p_payload || jsonb_build_object('recovery', round(coalesce(nullif(p_payload->>'recovery', '')::numeric, 0) + due, 2), 'employee_debt', due);
      end if;
    end if;
  end if;
  if p_action = 'review' then select * into r from clinic_finance.business_requests where id = nullif(p_payload->>'id', '')::uuid; end if;
  v := clinic_finance.business_command_before_employee_debt(p_action, p_payload, p_token);
  if due > 0 then update clinic_finance.employee_debt_installments set payroll_id = v where id = any(ids) and payroll_id is null; end if;
  if p_action = 'review' and r.kind = 'payroll'
     and exists (select 1 from clinic_finance.business_requests where id = r.id and status = 'rejected') then
    update clinic_finance.employee_debt_installments set payroll_id = null where payroll_id = r.id;
  end if;
  return v;
end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.business_command_before_employee_debt(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v uuid;r clinic_finance.business_requests%rowtype;c clinic_finance.business_requests%rowtype;ded numeric:=0;begin
 if p_action='request' and p_payload->>'kind'='payroll' then
  ded:=coalesce((p_payload->>'salary_deduction')::numeric,0);
  if ded<0 or ded::text in ('NaN','Infinity','-Infinity') or ded<>round(ded,2) then raise exception 'خصم مرتب غير صالح';end if;
  select * into c from clinic_finance.business_requests where id=(p_payload->>'contract_id')::uuid;
  if ded+coalesce((p_payload->>'tax')::numeric,0)+coalesce((p_payload->>'insurance')::numeric,0)+coalesce((p_payload->>'recovery')::numeric,0)>c.amount+coalesce((p_payload->>'allowance')::numeric,0) then raise exception 'الاستقطاعات تتجاوز إجمالي المرتب';end if;
 end if;
 if p_action='review' then
  perform clinic_finance.require_access('review');perform clinic_finance.lock_day();
  select * into r from clinic_finance.business_requests where id=(p_payload->>'id')::uuid for update;
 end if;
 v:=clinic_people.finance_business_v1(p_action,p_payload,p_token);
 if p_action='review' and r.kind='payroll' and r.status='pending' and coalesce((p_payload->>'approve')::boolean,false) then
  ded:=coalesce((r.payload->>'salary_deduction')::numeric,0);
  if ded>0 then perform clinic_finance.post('payroll_attendance_deduction',v,'استقطاع مرتب موثق '||r.subject,null,'2131','5211',ded);end if;
 end if;return v;
end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_people.finance_business_v1(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=clinic_finance.require_access('create');r clinic_finance.business_requests%rowtype;c clinic_finance.business_requests%rowtype;v uuid;k text:=p_payload->>'kind';sub text:=trim(p_payload->>'subject');a numeric;ded numeric;val numeric;used numeric;debit text;credit text;sh uuid;mon date;months integer;j text;
begin perform clinic_finance.lock_day();
if p_action='request' then
 select * into r from clinic_finance.business_requests where created_by=me and token=p_token;if found then if r.payload<>p_payload then raise exception 'مفتاح الطلب مستخدم لبيانات أخرى';end if;return r.id;end if;
 if coalesce(length(trim(p_payload->>'reference')),0)<2 or coalesce(length(trim(p_payload->>'note')),0)<3 or coalesce(length(sub),0)<2 then raise exception 'المعرف والمرجع وشرح المستند مطلوبة';end if;
 foreach j in array array['amount','base','allowance','tax','insurance','recovery','residual'] loop if p_payload ? j and (p_payload->>j is null or (p_payload->>j)::numeric<0 or (p_payload->>j)::numeric<>round((p_payload->>j)::numeric,2) or p_payload->>j in ('NaN','Infinity','-Infinity')) then raise exception 'مبلغ غير صالح: %',j;end if;end loop;
 a:=coalesce((p_payload->>'amount')::numeric,0);
 if k='employment' then if nullif(p_payload->>'base','') is null or nullif(p_payload->>'from','') is null or nullif(p_payload->>'to','') is null or (p_payload->>'base')::numeric<=0 or nullif(p_payload->>'employee_name','') is null or (p_payload->>'to')::date<(p_payload->>'from')::date then raise exception 'بيانات عقد الموظف غير صالحة';end if;a:=(p_payload->>'base')::numeric;
 elsif k='payroll' then select * into c from clinic_finance.business_requests where id=(p_payload->>'contract_id')::uuid and kind='employment' and status='approved' and subject=sub;if not found then raise exception 'اختر عقد موظف معتمد';end if;mon:=(p_payload->>'month')::date;if mon is null or mon<>date_trunc('month',mon)::date or mon>date_trunc('month',now())::date or mon<date_trunc('month',(c.payload->>'from')::date)::date or mon>date_trunc('month',(c.payload->>'to')::date)::date then raise exception 'شهر المرتب خارج العقد أو في المستقبل';end if;
 a:=c.amount+coalesce((p_payload->>'allowance')::numeric,0);ded:=coalesce((p_payload->>'tax')::numeric,0)+coalesce((p_payload->>'insurance')::numeric,0)+coalesce((p_payload->>'recovery')::numeric,0);if ded>a then raise exception 'الاستقطاعات تتجاوز الإجمالي';end if;
 elsif k='asset' then if p_payload->>'residual' is null or p_payload->>'months' is null or a<=0 or (p_payload->>'residual')::numeric>=a or (p_payload->>'months')::integer not between 1 and 1200 or (p_payload->>'start')::date is null then raise exception 'تكلفة الأصل وعمره وقيمته المتبقية غير صالحة';end if;
 elsif k='depreciation' then select * into c from clinic_finance.business_requests where id=(p_payload->>'asset_id')::uuid and kind='asset' and status='approved';if not found then raise exception 'الأصل غير معتمد';end if;sub:=c.subject;mon:=(p_payload->>'month')::date;select count(*),coalesce(sum(amount),0) into months,used from clinic_finance.business_requests where kind='depreciation' and status='approved' and payload->>'asset_id'=c.id::text;months:=months+coalesce((c.payload->>'opening_elapsed')::integer,0);used:=used+coalesce((c.payload->>'opening_accumulated')::numeric,0);
 if mon is null or mon<>date_trunc('month',mon)::date or mon>date_trunc('month',now())::date or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب الإهلاك شهرًا بشهر بدءًا من شهر التشغيل';end if;
 a:=least(case when months=(c.payload->>'months')::integer-1 then c.amount-(c.payload->>'residual')::numeric-used else round((c.amount-(c.payload->>'residual')::numeric)/(c.payload->>'months')::integer,2) end,c.amount-(c.payload->>'residual')::numeric-used);if a<=0 or months>=(c.payload->>'months')::integer then raise exception 'الأصل وصل حد الإهلاك';end if;
 elsif k in ('salary_payment','advance','tax','tax_payment','statutory_payment') then if a<=0 then raise exception 'المبلغ يجب أن يكون موجبًا';end if;
 else raise exception 'نوع الطلب غير معروف';end if;
 if k='advance' and not exists(select 1 from clinic_finance.business_requests where kind='employment' and status='approved' and subject=sub) then raise exception 'لا يوجد عقد معتمد لمعرف الموظف';end if;
 if k in ('salary_payment','advance','asset','tax_payment','statutory_payment') then if p_payload->>'method' not in ('cash','bank','instapay') or p_payload->>'method' is null then raise exception 'اختر قناة الصرف';end if;if p_payload->>'method'='cash' then perform clinic_finance.check_shift((p_payload->>'shift_id')::uuid);perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,'pay');end if;end if;
 if k='tax' and coalesce(p_payload->>'direction','') not in ('payable','recoverable') then raise exception 'حدد ضريبة مستحقة أو قابلة للاسترداد حسب المستند';end if;
 insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token) values(k,sub,trim(p_payload->>'reference'),a,p_payload,me,p_token) returning id into v;
elsif p_action='review' then
 perform clinic_finance.require_access('review');select * into r from clinic_finance.business_requests where id=(p_payload->>'id')::uuid for update;if not found or r.status<>'pending' or r.created_by=me or length(trim(p_payload->>'note'))<3 then raise exception 'يلزم طلب معلق ومراجع آخر وسبب القرار';end if;v:=r.id;k:=r.kind;a:=r.amount;sub:=r.subject;
 if (p_payload->>'approve')::boolean then
 if k='employment' then if exists(select 1 from clinic_finance.business_requests x where kind='employment' and status='approved' and subject=sub and daterange((x.payload->>'from')::date,(x.payload->>'to')::date,'[]')&&daterange((r.payload->>'from')::date,(r.payload->>'to')::date,'[]')) then raise exception 'يوجد عقد موظف متداخل';end if;
 elsif k='payroll' then
 val:=coalesce((r.payload->>'recovery')::numeric,0);if val>clinic_finance.employee_advance(sub) then raise exception 'استرداد السلفة يتجاوز رصيد الموظف';end if;
 perform clinic_finance.post('payroll_gross',v,'استحقاق مرتب '||sub||' '||(r.payload->>'month'),null,'5211','2131',a);
 foreach j in array array['tax','insurance','recovery'] loop val:=coalesce((r.payload->>j)::numeric,0);if val>0 then perform clinic_finance.post('payroll_'||j,v,'استقطاع موثق من المرتب '||sub,null,'2131',case j when 'tax' then '2142' when 'insurance' then '2143' else '1142' end,val);end if;end loop;
 elsif k='depreciation' then
 select * into c from clinic_finance.business_requests where id=(r.payload->>'asset_id')::uuid;select count(*),coalesce(sum(amount),0) into months,used from clinic_finance.business_requests where kind='depreciation' and status='approved' and payload->>'asset_id'=c.id::text;months:=months+coalesce((c.payload->>'opening_elapsed')::integer,0);used:=used+coalesce((c.payload->>'opening_accumulated')::numeric,0);
 if (r.payload->>'month')::date<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date or a>c.amount-(c.payload->>'residual')::numeric-used then raise exception 'تغير رصيد أو تسلسل الإهلاك';end if;perform clinic_finance.post('depreciation',v,'إهلاك '||sub||' '||(r.payload->>'month'),null,'5221','1291',a);
 elsif k='tax' then perform clinic_finance.post('tax_assessment',v,'إثبات ضريبة '||r.reference,null,case when r.payload->>'direction'='recoverable' then '1143' else '5231' end,case when r.payload->>'direction'='recoverable' then '5231' else '2144' end,a);
 else
 sh:=null;if r.payload->>'method'='cash' then sh:=(r.payload->>'shift_id')::uuid;perform clinic_finance.check_shift(sh,false);end if;credit:=case r.payload->>'method' when 'cash' then '1111' else '1112' end;
 if k='salary_payment' then if a>clinic_finance.employee_due(sub) then raise exception 'الصرف يتجاوز صافي المرتبات المستحقة';end if;debit:='2131';
 elsif k='advance' then debit:='1142';
 elsif k='asset' then debit:='1211';
 elsif k='statutory_payment' then debit:=r.payload->>'account';if debit not in ('2141','2142','2143') or debit is null then raise exception 'اختر حساب ضريبة الأجور أو التأمينات';end if;select coalesce(sum(l.credit-l.debit),0) into used from clinic_finance.lines l where l.account=r.payload->>'account';if a>used then raise exception 'السداد يتجاوز الالتزام المثبت';end if;
 elsif k='tax_payment' then select * into c from clinic_finance.business_requests where id=(r.payload->>'tax_id')::uuid and kind='tax' and status='approved' and payload->>'direction'='payable';if not found then raise exception 'اختر ضريبة مستحقة معتمدة';end if;select coalesce(sum(amount),0) into used from clinic_finance.business_requests where kind='tax_payment' and status='approved' and payload->>'tax_id'=c.id::text;if a>c.amount-used then raise exception 'السداد يتجاوز الضريبة المستحقة';end if;debit:='2144';end if;
 perform clinic_finance.post('business_'||k,v,r.reference||' — '||sub,sh,debit,credit,a);
 end if;end if;
 update clinic_finance.business_requests set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end,reviewed_by=me,review_note=p_payload->>'note' where id=v;
else raise exception 'إجراء غير معروف';end if;
insert into clinic_finance.audit(actor,action,entity_id) values(me,'business_'||p_action,v);return v;end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.post(p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$declare v_id uuid;begin
perform clinic_finance.lock_day();if public.my_admin_id() is null or p_amount is null or p_amount<=0 or p_amount::text in ('NaN','Infinity','-Infinity') or p_amount<>round(p_amount,2) then raise exception 'المبلغ أو المستخدم غير صالح';end if;
if p_debit='1111' or p_credit='1111' then perform clinic_finance.check_shift(p_shift,false);end if;
-- Opening/funding and bank deposits move custody, while operational receipts/payouts follow the register direction.
if p_shift is not null then
if p_source in ('collection','advance_receipt') or p_debit='1111' and p_source not in ('opening','fund') then perform clinic_finance.register_direction(p_shift,'receive');end if;
if p_credit='1111' and p_source<>'deposit' and not (p_source='pharmacy_purchase' and clinic_finance.pharmacy_drawer_ok(p_source_id,p_shift,p_amount)) and not (p_source='drawer_payout' and clinic_finance.drawer_payout_ok(p_source_id,p_shift,p_amount)) and not (p_source='shift_instapay_deposit' and clinic_finance.instapay_deposit_ok(p_source_id,p_shift,p_amount)) and not (p_source='float_refill' and clinic_finance.float_refill_ok(p_source_id,p_shift,p_amount)) and not clinic_finance.intermediate_pay_ok(p_source,p_source_id,p_shift,p_amount) and not clinic_finance.platform_custody_pay_ok(p_source,p_source_id,p_shift,p_amount) and p_source<>'shift_expense' and not (p_source='doctor_payment' and clinic_finance.desk_payout_from_collection(p_source_id,p_shift)) then perform clinic_finance.register_direction(p_shift,'pay');end if;end if;
if p_credit='1111' and p_amount>clinic_finance.cash_limit(p_shift) then raise exception 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا';end if;
insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values(p_source,p_source_id,p_description,p_shift,public.my_admin_id()) returning id into v_id;
insert into clinic_finance.lines(entry_id,account,debit,credit) values(v_id,p_debit,p_amount,0),(v_id,p_credit,0,p_amount);return v_id;end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.stamp_branch()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare b uuid; s uuid; r uuid;
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id and coalesce(current_setting('ssmpd.branch_move', true), '') <> 'on' then
      raise exception 'فرع الحركة ثابت ولا يتغير'; end if;
    return new; end if;
  case tg_table_name
    when 'registers' then
      if to_jsonb(new)->>'parent_register_id' is not null then select branch_id into b from clinic_finance.registers where id = (to_jsonb(new)->>'parent_register_id')::uuid; end if;
      if b is not null and new.branch_id is not null and new.branch_id <> b then raise exception 'الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع'; end if;
      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());
    when 'shifts' then
      select branch_id into strict b from clinic_finance.registers where id = new.register_id; new.branch_id := b;
    when 'entries' then
      if new.shift_id is not null then select r.branch_id into b from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = new.shift_id; end if;
      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());
    when 'lines' then
      if new.branch_id is null then select branch_id into strict b from clinic_finance.entries where id = new.entry_id; new.branch_id := b; end if;
    when 'invoices' then
      new.branch_id := coalesce(new.branch_id, public.write_branch_id());
    when 'payments' then
      select branch_id into strict r from clinic_finance.invoices where id = new.invoice_id;
      if new.shift_id is not null then select x.branch_id into b from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = new.shift_id;
        if b is distinct from r then raise exception 'الفاتورة تخص فرع تاني؛ التحصيل لازم يكون من خزنة نفس الفرع'; end if; end if;
      new.branch_id := r;
    when 'requests' then
      if new.shift_id is not null then select x.branch_id into b from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = new.shift_id; end if;
      if b is null and new.invoice_id is not null then select branch_id into b from clinic_finance.invoices where id = new.invoice_id; end if;
      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());
    when 'treasury_transfers' then
      select x.branch_id into strict b from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = new.from_shift;
      select branch_id into strict r from clinic_finance.registers where id = new.to_register;
      if b <> r then raise exception 'التحويل بين خزن فرعين مختلفين يتم من «الحساب الجاري بين الفروع»'; end if;
      new.branch_id := b;
    else new.branch_id := coalesce(new.branch_id, public.write_branch_id());
  end case;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  return new;
end $function$
