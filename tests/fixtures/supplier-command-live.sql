CREATE OR REPLACE FUNCTION public.clinic_finance_supplier_command(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid;v uuid;r clinic_finance.supplier_actions%rowtype;m public.inventory_movements%rowtype;sup uuid;k text:=p_payload->>'kind';qty numeric;amount numeric;v_cost numeric;credit numeric;approval boolean;refund clinic_finance.requests%rowtype;
begin perform clinic_finance.lock_day();
 if p_action='request' then me:=clinic_finance.require_access('create');select * into r from clinic_finance.supplier_actions where created_by=me and token=p_token;if found then if r.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return r.id;end if;
 if k is null or k not in ('supplier_payment','supplier_refund','supplier_return','patient_return') or length(trim(coalesce(p_payload->>'reference','')))<2 or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'راجع نوع الطلب ومرجعه وسببه';end if;
 if k in ('supplier_payment','supplier_refund') then if coalesce(p_payload->>'method','') not in ('cash','bank','instapay') then raise exception 'حدد طريقة السداد';end if;
  sup:=(p_payload->>'supplier_id')::uuid;amount:=(p_payload->>'amount')::numeric;
  if amount is null or amount<=0 or amount::text in ('NaN','Infinity','-Infinity') or amount<>round(amount,2) or not exists(select 1 from public.inventory_suppliers where id=sup and active) then raise exception 'المورد أو المبلغ غير صالح';end if;
  if p_payload->>'method'='cash' then perform clinic_finance.check_shift((p_payload->>'shift_id')::uuid);perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,case when k='supplier_refund' then 'receive' else 'pay' end);end if;
 else
  select * into m from public.inventory_movements where id=(p_payload->>'movement_id')::uuid;qty:=(p_payload->>'quantity')::numeric;
  if not found or qty is null or qty<=0 or qty::text in ('NaN','Infinity','-Infinity') or qty<>round(qty,3) or not public.inventory_location_can(m.location_id,'manage') then raise exception 'راجع الحركة والكمية وصلاحية إدارة المخزن';end if;
  if k='supplier_return' then
   select supplier_id into sup from clinic_finance.supplier_events where movement_id=m.id;if sup is null or m.movement_type<>'receipt' then raise exception 'اختر توريدا مربوطا بمورد';end if;
  else
   select * into refund from clinic_finance.requests where id=(p_payload->>'refund_id')::uuid and kind='refund' and status='approved';
   if not found or m.movement_type<>'sale' or m.reference_type<>'clinic_invoice' or refund.invoice_id<>m.reference_id or not exists(select 1 from clinic_finance.invoices where id=m.reference_id and (created_by=me or clinic_finance.allowed('review'))) then raise exception 'المرتجع يحتاج صرف فاتورة واستردادا ماليا معتمدا لنفس الفاتورة';end if;
   if qty*m.unit_sale_price+coalesce((select sum(quantity*x.unit_sale_price) from clinic_finance.supplier_actions a join public.inventory_movements x on x.id=a.movement_id where a.refund_id=refund.id and a.status in ('pending','approved')),0)>refund.amount then raise exception 'الكمية تتجاوز مبلغ الاسترداد المعتمد';end if;
  end if;
  if qty+coalesce((select sum(quantity) from clinic_finance.supplier_actions where movement_id=m.id and status in ('pending','approved')),0)>abs(m.quantity_delta) then raise exception 'المرتجع يتجاوز الكمية الأصلية';end if;amount:=0;
 end if;
 insert into clinic_finance.supplier_actions(kind,supplier_id,movement_id,refund_id,quantity,amount,method,shift_id,reference,note,payload,created_by,token) values(k,sup,case when k in ('supplier_return','patient_return') then m.id end,case when k='patient_return' then refund.id end,qty,amount,case when k in ('supplier_payment','supplier_refund') then p_payload->>'method' end,case when p_payload->>'method'='cash' and k in ('supplier_payment','supplier_refund') then (p_payload->>'shift_id')::uuid end,trim(p_payload->>'reference'),p_payload->>'note',p_payload,me,p_token) returning id into v;
 elsif p_action='review' then me:=clinic_finance.require_access('review');select * into r from clinic_finance.supplier_actions where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or r.created_by=me or r.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'الطلب غير متاح أو لا يمكنك اعتماد طلبك';end if;
 if approval then
  if r.kind='supplier_payment' then if r.amount>clinic_finance.supplier_balance(r.supplier_id) then raise exception 'السداد يتجاوز رصيد المورد';end if;perform clinic_finance.post('supplier_payment',r.id,'سداد مورد — '||r.reference,r.shift_id,'2111',case when r.method='cash' then '1111' else '1112' end,r.amount);
  elsif r.kind='supplier_refund' then if r.amount> -clinic_finance.supplier_balance(r.supplier_id) then raise exception 'المبلغ يتجاوز المسترد من المورد';end if;perform clinic_finance.post('supplier_refund',r.id,'رد مورد — '||r.reference,r.shift_id,case when r.method='cash' then '1111' else '1112' end,'2111',r.amount);
  else
   select * into m from public.inventory_movements where id=r.movement_id;perform 1 from public.inventory_items where id=m.item_id for update;
   if not public.inventory_location_can(m.location_id,'manage') then raise exception 'المراجعة تحتاج صلاحية إدارة المخزن';end if;
   if r.kind='supplier_return' then
    if public.inventory_location_balance(m.location_id,m.item_id,m.lot_id,false)<r.quantity then raise exception 'رصيد التشغيلة لا يكفي للمرتجع';end if;
    v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);credit:=round(r.quantity*m.unit_cost,2);
    insert into public.inventory_movements(item_id,location_id,lot_id,movement_type,quantity_delta,unit_cost,reference_type,reference_id,note,created_by) values(m.item_id,m.location_id,m.lot_id,'issue',-r.quantity,v_cost,'supplier_return',r.id,r.note,me);
    insert into clinic_finance.supplier_events(supplier_id,amount,description) values(r.supplier_id,-credit,'مرتجع للمورد — '||r.reference);
    if credit>0 then perform clinic_finance.post('supplier_return_credit',r.id,r.note,null,'2111','1131',credit);end if;
    amount:=round(r.quantity*v_cost,2)-credit;if amount<>0 then perform clinic_finance.post('supplier_return_variance',r.id,r.note,null,case when amount>0 then '5122' else '1131' end,case when amount>0 then '1131' else '5122' end,abs(amount));end if;
   else
    if exists(select 1 from public.inventory_lots where id=m.lot_id and expiry_date<current_date) or coalesce((r.payload->>'sealed')::boolean,false) is not true then raise exception 'لا يعود للمخزون إلا صنف صالح غير مفتوح بعد الفحص';end if;
    v_cost:=round(r.quantity*m.unit_cost,2);insert into public.inventory_movements(item_id,location_id,lot_id,movement_type,quantity_delta,unit_cost,reference_type,reference_id,note,created_by) values(m.item_id,m.location_id,m.lot_id,'return',r.quantity,m.unit_cost,'patient_return',r.id,r.note,me);
    if v_cost>0 then perform clinic_finance.post('patient_stock_return',r.id,r.note,null,'1131','5121',v_cost);end if;
   end if;
  end if;
 end if;
 update clinic_finance.supplier_actions set status=case when approval then 'approved' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note',cost=case when kind='patient_return' then coalesce(v_cost,0) when kind='supplier_return' then coalesce(round(quantity*v_cost,2),0) else 0 end where id=r.id;v:=r.id;
 if approval and r.kind='patient_return' then
  update clinic_finance.doctor_allocations a set returned_deduction=coalesce((select sum(case a.terms->>'deduction' when 'cost' then x.cost when 'sale' then x.quantity*sm.unit_sale_price else 0 end) from clinic_finance.supplier_actions x join public.inventory_movements sm on sm.id=x.movement_id where x.kind='patient_return' and x.status='approved' and sm.reference_id=a.invoice_id),0) where a.invoice_id=m.reference_id;
  perform clinic_finance.doctor_sync(m.reference_id);
 end if;
 else raise exception 'إجراء غير معروف';end if;
 insert into clinic_finance.audit(actor,action,entity_id,detail) values(me,'supplier_'||p_action,v,jsonb_build_object('note',p_payload->>'note'));return v;
end $function$
