-- Rollback for 20261205270000_contracts_owner_override.sql: restores the two function bodies exactly as they were live before
-- (md5 8fa4f7627ef8774a34e92636e26124b3 / 3a4b0ca5616e16334bc3b95c88096b9d) and drops the override table and functions.
-- Contracts the owner already self-approved stay approved (their note and audit rows stay as the record).
begin;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_command_before_departments(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare o clinic_finance.doctor_contracts%rowtype;me uuid;v_id uuid;c clinic_finance.doctor_contracts%rowtype;r clinic_finance.doctor_payouts%rowtype;amount numeric;tax numeric;approval boolean;
begin perform clinic_finance.lock_day();
 if p_action='contract' then me:=clinic_finance.require_access('create');select * into c from clinic_finance.doctor_contracts where created_by=me and token=p_token;if found then if c.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return c.id;end if;
 if length(trim(coalesce(p_payload->>'doctor_key','')))<2 or length(trim(coalesce(p_payload->>'doctor_name','')))<2 or length(trim(coalesce(p_payload->>'scope','')))<2 or length(trim(coalesce(p_payload->>'reference','')))<2 or (p_payload->>'rate')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'راجع بيانات الطبيب والعقد والنسبة';end if;
 insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token) values(trim(p_payload->>'doctor_key'),trim(p_payload->>'doctor_name'),trim(p_payload->>'scope'),(p_payload->>'from')::date,(p_payload->>'to')::date,(p_payload->>'rate')::numeric,p_payload->>'basis',p_payload->>'base_scope',p_payload->>'deduction',p_payload->>'refund_policy',trim(p_payload->>'reference'),p_payload,me,p_token) returning id into v_id;
 elsif p_action='contract_review' then me:=clinic_finance.require_access('review');select * into c from clinic_finance.doctor_contracts where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or c.created_by=me or c.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'العقد غير متاح أو لا يمكنك اعتماد عقدك';end if;
  if approval and c.supersedes is not null then
  select * into o from clinic_finance.doctor_contracts where id=c.supersedes for update;
  if o.status<>'active' then raise exception 'العقد الأصلي لم يعد معتمدًا؛ ارفض هذا التعديل وسجّل تعديلًا جديدًا';end if;
  if c.valid_from<=(now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ سريان التعديل مضى؛ ارفضه وسجّل تعديلًا بتاريخ لاحق';end if;
  if o.valid_to>=c.valid_from then
   update clinic_finance.doctor_contracts set superseded_valid_to=o.valid_to where id=c.id;
   if c.valid_from>o.valid_from then update clinic_finance.doctor_contracts set valid_to=c.valid_from-1 where id=o.id;
   else update clinic_finance.doctor_contracts set status='superseded' where id=o.id;end if;
  end if;
 end if;
 if approval and exists(select 1 from clinic_finance.doctor_contracts where doctor_key=c.doctor_key and service_scope=c.service_scope and status='active' and valid_from<=c.valid_to and valid_to>=c.valid_from) then raise exception 'فترة العقد تتداخل مع عقد معتمد لنفس الطبيب والخدمة';end if;
 update clinic_finance.doctor_contracts set status=case when approval then 'active' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=c.id;v_id:=c.id;
  elsif p_action='contract_revise' then me:=clinic_finance.require_access('create');select * into c from clinic_finance.doctor_contracts where created_by=me and token=p_token;if found then if c.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return c.id;end if;
 select * into o from clinic_finance.doctor_contracts where id=nullif(p_payload->>'supersedes','')::uuid for update;
 if not found or o.status<>'active' then raise exception 'يمكن تعديل عقد معتمد فقط';end if;
 if length(trim(coalesce(p_payload->>'reference','')))<2 or (p_payload->>'rate')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'راجع النسبة ومرجع التعديل';end if;
 if (p_payload->>'from')::date<=(now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ سريان التعديل لازم يكون بعد النهارده';end if;
 if (p_payload->>'from')::date<o.valid_from or (p_payload->>'from')::date>o.valid_to then raise exception 'تاريخ سريان التعديل لازم يقع داخل فترة العقد الحالي';end if;
 insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token,supersedes) values(o.doctor_key,o.doctor_name,o.service_scope,(p_payload->>'from')::date,(p_payload->>'to')::date,(p_payload->>'rate')::numeric,p_payload->>'basis',p_payload->>'base_scope',p_payload->>'deduction','proportional_revenue',trim(p_payload->>'reference'),p_payload,me,p_token,o.id) returning id into v_id;
elsif p_action='payout' then me:=clinic_finance.require_access('create');select * into r from clinic_finance.doctor_payouts where created_by=me and token=p_token;if found then if r.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return r.id;end if;
 amount:=(p_payload->>'gross')::numeric;tax:=(p_payload->>'withheld')::numeric;
 if amount is null or amount<=0 or amount::text in ('NaN','Infinity','-Infinity') or amount<>round(amount,2) or tax is null or tax<0 or tax>amount or tax<>round(tax,2) then raise exception 'راجع مبالغ التسوية';end if;
 if length(trim(coalesce(p_payload->>'reference','')))<2 then raise exception 'مرجع السداد لازم يكون حرفين على الأقل (مثلاً رقم الإيصال أو التحويل)';end if;
 if amount+coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key=p_payload->>'doctor_key' and status='pending'),0)>clinic_finance.doctor_balance(p_payload->>'doctor_key') then raise exception 'المبلغ يتجاوز رصيد الطبيب المتاح';end if;
 if p_payload->>'method'='cash' then perform clinic_finance.check_shift((p_payload->>'shift_id')::uuid);perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,'pay');end if;
 insert into clinic_finance.doctor_payouts(doctor_key,gross,withheld,method,shift_id,reference,period_from,period_to,payload,created_by,token) values(p_payload->>'doctor_key',amount,tax,p_payload->>'method',case when p_payload->>'method'='cash' then (p_payload->>'shift_id')::uuid end,trim(p_payload->>'reference'),(p_payload->>'from')::date,(p_payload->>'to')::date,p_payload,me,p_token) returning id into v_id;
 elsif p_action='payout_review' then me:=clinic_finance.require_access('review');select * into r from clinic_finance.doctor_payouts where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or r.created_by=me or r.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'التسوية غير متاحة أو لا يمكنك اعتماد طلبك';end if;
 if approval then if r.gross>clinic_finance.doctor_balance(r.doctor_key) then raise exception 'رصيد الطبيب تغير؛ أعد مراجعة التسوية';end if;
 if r.gross>r.withheld then perform clinic_finance.post('doctor_payment',r.id,'صرف مستحقات طبيب — '||r.reference,r.shift_id,'2120',case when r.method='cash' then '1111' else '1112' end,r.gross-r.withheld);end if;
 if r.withheld>0 then perform clinic_finance.post('doctor_withholding',r.id,'ضريبة مستقطعة موثقة — '||r.reference,null,'2120','2141',r.withheld);end if;end if;
 update clinic_finance.doctor_payouts set status=case when approval then 'approved' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=r.id;v_id:=r.id;
 else raise exception 'إجراء غير معروف';end if;
 insert into clinic_finance.audit(actor,action,entity_id,detail) values(me,'doctor_'||p_action,v_id,jsonb_build_object('note',p_payload->>'note'));return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_contract_end(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid;
  c clinic_finance.doctor_contracts%rowtype;
  today date := (now() at time zone 'Africa/Cairo')::date;
  v_last date;
  v_reason text;
  v_ok boolean;
begin
  if p_action = 'request' then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p_payload->>'id','')::uuid for update;
    if not found then raise exception 'العقد غير موجود'; end if;
    if c.end_request_token = p_token and c.end_requested_by = me then return c.id; end if;
    if c.status <> 'active' then raise exception 'يمكن إنهاء عقد معتمد فقط'; end if;
    if c.end_request_last_day is not null then raise exception 'فيه طلب إنهاء للعقد ده مستني المراجعة'; end if;
    if exists (select 1 from clinic_finance.doctor_contracts r where r.supersedes = c.id and r.status = 'pending') then
      raise exception 'فيه تعديل للعقد ده مستني المراجعة؛ راجعه الأول';
    end if;
    v_last := nullif(p_payload->>'last_day','')::date;
    v_reason := trim(coalesce(p_payload->>'reason',''));
    if v_last is null then raise exception 'اختار آخر يوم يسري فيه العقد'; end if;
    if v_last < today then raise exception 'آخر يوم لازم يكون النهارده أو بعده؛ مفيش إنهاء بأثر رجعي'; end if;
    if v_last >= c.valid_to then raise exception 'العقد بينتهي أصلًا يوم %؛ اختار يوم قبله', c.valid_to; end if;
    if length(v_reason) < 5 then raise exception 'اكتب سبب الإنهاء (٥ حروف على الأقل)'; end if;
    update clinic_finance.doctor_contracts
       set end_request_last_day = v_last, end_request_reason = v_reason, end_requested_by = me, end_requested_at = now(), end_request_token = p_token
     where id = c.id;
    return c.id;

  elsif p_action = 'review' then
    me := clinic_finance.require_access('review');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p_payload->>'id','')::uuid for update;
    if not found then raise exception 'العقد غير موجود'; end if;
    if c.end_request_last_day is null then raise exception 'مفيش طلب إنهاء مستني للعقد ده'; end if;
    if c.end_requested_by = me then raise exception 'منشئ طلب الإنهاء لا يعتمد طلبه؛ لازم حساب تاني'; end if;
    v_ok := (p_payload->>'approve')::boolean;
    if v_ok is null then raise exception 'حدد القرار'; end if;
    if v_ok then
      if c.status <> 'active' then raise exception 'العقد لم يعد معتمدًا؛ ارفض الطلب'; end if;
      if c.end_request_last_day < today then raise exception 'آخر يوم في الطلب مضى؛ ارفضه وسجّل طلب جديد'; end if;
      if exists (select 1 from clinic_finance.doctor_contracts r where r.supersedes = c.id and r.status = 'pending') then
        raise exception 'فيه تعديل للعقد ده مستني المراجعة؛ راجعه الأول';
      end if;
      update clinic_finance.doctor_contracts
         set valid_to = case when c.end_request_last_day >= c.valid_from then c.end_request_last_day else c.valid_to end,
             status = case when c.end_request_last_day < c.valid_from then 'superseded' else c.status end,
             ended_by = me, ended_at = now(), end_reason = c.end_request_reason || coalesce(' — ' || nullif(trim(p_payload->>'note'),''), ''),
             end_request_last_day = null, end_request_reason = null, end_requested_by = null, end_requested_at = null, end_request_token = null
       where id = c.id;
    else
      update clinic_finance.doctor_contracts
         set end_request_last_day = null, end_request_reason = null, end_requested_by = null, end_requested_at = null, end_request_token = null
       where id = c.id;
    end if;
    return c.id;
  end if;
  raise exception 'إجراء غير معروف';
end $function$;

drop function public.clinic_finance_owner_override();
drop function clinic_finance.is_owner_override();
drop table clinic_finance.owner_override;

do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'clinic_finance.doctor_command_before_departments(text,jsonb,uuid)'::regprocedure) <> '8fa4f7627ef8774a34e92636e26124b3'
    or (select md5(prosrc) from pg_proc where oid = 'public.clinic_finance_doctor_contract_end(text,jsonb,uuid)'::regprocedure) <> '3a4b0ca5616e16334bc3b95c88096b9d'
    then raise exception 'الاسترجاع مش مطابق للنسخة الأصلية'; end if;
end $$;

commit;
