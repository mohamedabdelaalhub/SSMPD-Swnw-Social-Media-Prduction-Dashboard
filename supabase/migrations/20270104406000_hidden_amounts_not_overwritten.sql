-- An amount hidden from an account is never overwritten by it (check of the staff area, fault F-F13).
-- An HR-only account (HR access without a money role) gets the HR screens without amounts. Before:
--   * the leave balance (days) was hidden with the amounts because its name has «balance» in it: the file read «undefined يوم»;
--   * saving an insurance number wrote 0 over the monthly deduction the form could not show; a tax base left empty was cleared.
-- Now: leave_balance is shown; in the three «update» actions (insurance, custody, tax) an amount that is not sent stays as it is, and the 0
--   an open old insurance form still sends from such an account is refused with a clear sentence.
-- Unchanged: who may see amounts, who may change them, creating a row, the reason asked for a changed amount.
-- Rollback: supabase/rollbacks/20270104406000_hidden_amounts_not_overwritten.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.money_strip_keys(jsonb,text)') is null or md5(pg_get_functiondef('public.money_strip_keys(jsonb,text)'::regprocedure)) <> 'f0b1abaf1ca3c6594b568f798901a6b7' then raise exception 'نص الدالة public.money_strip_keys على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_insurance_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_insurance_command(text,jsonb)'::regprocedure)) <> 'ca41a633ee4c821d1df1653c05f8304d' then raise exception 'نص الدالة public.hr_insurance_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_custody_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_custody_command(text,jsonb)'::regprocedure)) <> '99762289773d21d9457093f4fe154762' then raise exception 'نص الدالة public.hr_custody_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_tax_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_tax_command(text,jsonb)'::regprocedure)) <> '670665aec3e22ec0838f8ce2839da990' then raise exception 'نص الدالة public.hr_tax_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.money_strip_keys
-- grant-decision: public.hr_insurance_command
-- grant-decision: public.hr_custody_command
-- grant-decision: public.hr_tax_command
CREATE OR REPLACE FUNCTION public.money_strip_keys(j jsonb, p_pat text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, public.money_strip_keys(e.value, p_pat)) from jsonb_each(j) e
      where not (e.key ~* p_pat and e.key <> 'leave_balance'  -- days, not money
                 and e.key !~* '(^|_)(days?|hours?|minutes?|months?|count|counts|percent|pct|no|number|id|date|at|qty|quantity|units?)($|_)'
                 and (jsonb_typeof(e.value) = 'number' or (jsonb_typeof(e.value) = 'string' and e.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$')))), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(public.money_strip_keys(a.v, p_pat) order by a.n) from jsonb_array_elements(j) with ordinality a(v, n)), '[]'::jsonb)
    else j end
$function$;
CREATE OR REPLACE FUNCTION public.hr_insurance_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  e clinic_people.insurance_enrollments%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid;
  rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  pid uuid := nullif(p_payload->>'person_id', '')::uuid;
  nt text := trim(coalesce(p_payload->>'note', ''));
  ded numeric; share numeric; d date; dl date;
  prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل التأمينات لإدارة الموارد البشرية'; end if;
  if p_action not in ('create', 'update', 'stop') then raise exception 'إجراء غير متاح'; end if;

  if p_action = 'create' then
    if rid is not null then select id into v from clinic_people.insurance_enrollments where request_id = rid; if found then return v; end if; end if;
    if not exists(select 1 from clinic_people.people where id = pid and status <> 'ended') then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if coalesce(p_payload->>'insurance_type', '') not in ('social', 'medical') then raise exception 'اختر نوع التأمين'; end if;
    ded := coalesce(nullif(p_payload->>'employee_deduction', '')::numeric, 0); share := coalesce(nullif(p_payload->>'center_share', '')::numeric, 0);
    if ded < 0 or share < 0 or ded >= 100000000 or share >= 100000000 or ded::text in ('NaN', 'Infinity') or share::text in ('NaN', 'Infinity') or ded <> round(ded, 2) or share <> round(share, 2) then raise exception 'راجع قيمة الاستقطاع وحصة المركز'; end if;
    d := nullif(p_payload->>'started_on', '')::date; if d is null then raise exception 'اكتب تاريخ بدء الاشتراك'; end if;
    if exists(select 1 from clinic_people.insurance_enrollments where person_id = pid and insurance_type = p_payload->>'insurance_type' and status = 'active') then raise exception 'للموظف اشتراك قائم من نفس النوع؛ أوقفه أولًا'; end if;
    if exists(select 1 from clinic_people.insurance_enrollments x where x.person_id = pid and x.insurance_type = p_payload->>'insurance_type' and x.stopped_on >= d) then raise exception 'يتداخل مع اشتراك سابق من نفس النوع'; end if;
    insert into clinic_people.insurance_enrollments(request_id, person_id, insurance_type, insurance_number, employee_deduction, center_share, started_on, note, created_by)
      values (rid, pid, p_payload->>'insurance_type', trim(coalesce(p_payload->>'insurance_number', '')), ded, share, d, nt, me) returning id, to_jsonb(insurance_enrollments.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'insurance_create', v, null, afterj);
    return v;
  end if;

  if v is null then raise exception 'اختر الاشتراك'; end if;
  select * into e from clinic_people.insurance_enrollments where id = v for update;
  if not found then raise exception 'الاشتراك غير موجود'; end if;
  if e.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الاشتراك تغير؛ أعد تحميله قبل الحفظ'; end if;
  prior := to_jsonb(e);

  if p_action = 'update' then
    dl := nullif(p_payload->>'notification_deadline', '')::date;
    if e.status = 'stopped' then
      -- a stopped enrollment keeps its amounts (they are history); only the notification details may be completed
      update clinic_people.insurance_enrollments set stop_reference = coalesce(p_payload->>'stop_reference', stop_reference), notification_deadline = dl,
        insurance_number = trim(coalesce(p_payload->>'insurance_number', insurance_number)), note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
    else
      -- an amount that is not sent is not changed; an account the amounts are hidden from cannot know it is writing 0 over one
      ded := coalesce(nullif(p_payload->>'employee_deduction', '')::numeric, e.employee_deduction); share := coalesce(nullif(p_payload->>'center_share', '')::numeric, e.center_share);
      if ded = 0 and e.employee_deduction <> 0 and public.money_scope() <> 'all' then raise exception 'استقطاع الموظف مخفي عن حسابك، فمش هيتكتب 0 مكانه. حدّث الصفحة وسيب الخانة فاضية علشان يفضل زي ما هو'; end if;
      if ded < 0 or share < 0 or ded >= 100000000 or share >= 100000000 or ded::text in ('NaN', 'Infinity') or share::text in ('NaN', 'Infinity') or ded <> round(ded, 2) or share <> round(share, 2) then raise exception 'راجع قيمة الاستقطاع وحصة المركز'; end if;
      if (ded is distinct from e.employee_deduction or share is distinct from e.center_share) and length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب تغيير المبلغ'; end if;
      update clinic_people.insurance_enrollments set insurance_number = trim(coalesce(p_payload->>'insurance_number', insurance_number)), employee_deduction = ded, center_share = share,
        note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
    end if;
  else -- stop
    if e.status <> 'active' then raise exception 'الاشتراك موقوف بالفعل'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d < e.started_on then raise exception 'تاريخ الإيقاف قبل تاريخ البدء'; end if;
    if d > today + 31 then raise exception 'تاريخ الإيقاف بعيد جدًا عن اليوم'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = d, stop_reference = trim(coalesce(p_payload->>'stop_reference', '')),
      notification_deadline = nullif(p_payload->>'notification_deadline', '')::date, note = coalesce(nullif(nt, ''), note), revision = revision + 1, updated_at = now() where id = v;
  end if;
  select to_jsonb(x) into afterj from clinic_people.insurance_enrollments x where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'insurance_' || p_action, v, prior, afterj);
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_custody_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  it clinic_people.custody_items%rowtype;
  hp clinic_people.people%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid;
  hid uuid := nullif(p_payload->>'holder_id', '')::uuid;
  rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  act text := p_action;
  nt text := trim(coalesce(p_payload->>'note', ''));
  d date;
  val numeric;
  prior jsonb;
  afterj jsonb;
  mv_from uuid;
  mv_to uuid;
  mv_date date;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل العهد لإدارة الموارد البشرية'; end if;
  if act not in ('create', 'issue', 'transfer', 'return', 'lost', 'damaged', 'update') then raise exception 'إجراء غير متاح'; end if;

  if act = 'create' then
    if rid is not null then select id into v from clinic_people.custody_items where request_id = rid; if found then return v; end if; end if;
    if length(trim(coalesce(p_payload->>'item_name', ''))) < 2 then raise exception 'اكتب اسم البند'; end if;
    val := coalesce(nullif(p_payload->>'value', '')::numeric, 0);
    if val < 0 or val >= 100000000 or val::text in ('NaN', 'Infinity') then raise exception 'راجع قيمة العهدة'; end if;
    insert into clinic_people.custody_items(request_id, item_name, category, description, serial_ref, value, note, created_by)
      values (rid, trim(p_payload->>'item_name'), coalesce(nullif(p_payload->>'category', ''), 'other'), coalesce(p_payload->>'description', ''), coalesce(p_payload->>'serial_ref', ''), val, coalesce(p_payload->>'note', ''), me)
      returning * into it;
    v := it.id;
    insert into clinic_people.custody_movements(item_id, action, on_date, note, actor_id) values (v, 'create', today, nt, me);
    if hid is null then
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'custody_create', v, null, to_jsonb(it));
      return v;
    end if;
    -- created together with its first holder: continue as an issue
    act := 'issue';
    prior := to_jsonb(it);
  else
    if v is null then raise exception 'اختر البند'; end if;
    select * into it from clinic_people.custody_items where id = v for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if it.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'البند تغير؛ أعد تحميله قبل الحفظ'; end if;
    prior := to_jsonb(it);
  end if;

  if act = 'issue' or act = 'transfer' then
    if act = 'issue' and it.status <> 'in_store' then raise exception 'البند ليس في المخزن؛ استخدم التحويل أو الإرجاع'; end if;
    if act = 'transfer' and it.status <> 'with_holder' then raise exception 'التحويل من عهدة قائمة فقط'; end if;
    select * into hp from clinic_people.people where id = hid;
    if not found or hp.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if hid is not distinct from it.holder_id then raise exception 'البند عند نفس الشخص بالفعل'; end if;
    d := coalesce(nullif(p_payload->>'issued_on', '')::date, today);
    if d > today then raise exception 'تاريخ التسليم لا يكون في المستقبل'; end if;
    mv_from := it.holder_id; mv_to := hid; mv_date := d;
    update clinic_people.custody_items set status = 'with_holder', holder_id = hid, came_from_id = it.holder_id,
      came_from_note = case when it.holder_id is null then coalesce(nullif(trim(p_payload->>'came_from_note'), ''), 'المخزن') else '' end,
      issued_on = d, returned_on = null, revision = revision + 1, updated_at = now() where id = v;
  elsif act = 'return' then
    if it.status = 'in_store' then raise exception 'البند في المخزن بالفعل'; end if;
    d := coalesce(nullif(p_payload->>'returned_on', '')::date, today);
    if d > today then raise exception 'تاريخ الإرجاع لا يكون في المستقبل'; end if;
    if it.issued_on is not null and d < it.issued_on then raise exception 'تاريخ الإرجاع قبل تاريخ التسليم'; end if;
    mv_from := it.holder_id; mv_to := null; mv_date := d;
    update clinic_people.custody_items set status = 'in_store', holder_id = null, came_from_id = it.holder_id, came_from_note = '',
      returned_on = d, revision = revision + 1, updated_at = now() where id = v;
  elsif act in ('lost', 'damaged') then
    if it.status <> 'with_holder' then raise exception 'التسجيل من عهدة قائمة فقط'; end if;
    if length(nt) < 3 then raise exception 'اكتب سبب الفقد أو التلف'; end if;
    mv_from := it.holder_id; mv_to := it.holder_id; mv_date := today;
    update clinic_people.custody_items set status = act, revision = revision + 1, updated_at = now() where id = v;
  elsif act = 'update' then
    if length(trim(coalesce(p_payload->>'item_name', ''))) < 2 then raise exception 'اكتب اسم البند'; end if;
    val := coalesce(nullif(p_payload->>'value', '')::numeric, it.value);   -- not sent = not changed
    if val < 0 or val >= 100000000 or val::text in ('NaN', 'Infinity') then raise exception 'راجع قيمة العهدة'; end if;
    if val is distinct from it.value and length(nt) < 3 then raise exception 'اكتب سبب تغيير القيمة'; end if;
    mv_from := null; mv_to := null; mv_date := today;
    update clinic_people.custody_items set item_name = trim(p_payload->>'item_name'), category = coalesce(nullif(p_payload->>'category', ''), category),
      description = coalesce(p_payload->>'description', description), serial_ref = coalesce(p_payload->>'serial_ref', serial_ref), value = val,
      note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
  end if;

  insert into clinic_people.custody_movements(item_id, action, from_person_id, to_person_id, on_date, note, actor_id) values (v, act, mv_from, mv_to, mv_date, nt, me);
  select to_jsonb(c) into afterj from clinic_people.custody_items c where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'custody_' || p_action, v, prior, afterj);
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_tax_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  cur date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date;
  e clinic_people.tax_entries%rowtype; p clinic_people.people%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid; pid uuid := nullif(p_payload->>'person_id', '')::uuid;
  t text := coalesce(nullif(p_payload->>'tax_type', ''), 'salary_income'); m date; amt numeric; base numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل الضريبة لإدارة الموارد البشرية'; end if;
  if p_action not in ('create', 'update') then raise exception 'إجراء غير متاح'; end if;
  if not exists(select 1 from clinic_finance.tax_types where code = t and active) then raise exception 'نوع الضريبة غير متاح'; end if;
  amt := coalesce(nullif(p_payload->>'amount', '')::numeric, case when p_action = 'update' then (select x.amount from clinic_people.tax_entries x where x.id = v) end, -1);   -- an update without an amount keeps it
  if amt < 0 or amt >= 100000000 or amt::text in ('NaN', 'Infinity') or amt <> round(amt, 2) then raise exception 'راجع مبلغ الضريبة المستقطعة'; end if;
  base := nullif(p_payload->>'taxable_base', '')::numeric;
  if base is not null and (base < 0 or base >= 100000000 or base <> round(base, 2)) then raise exception 'راجع الوعاء الخاضع'; end if;

  if p_action = 'create' then
    if rid is not null then select id into v from clinic_people.tax_entries where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = pid;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    m := date_trunc('month', nullif(p_payload->>'month', '')::date)::date;
    if m is null or m > cur then raise exception 'اختر شهرًا لم يتجاوز الشهر الحالي'; end if;
    if exists(select 1 from clinic_people.tax_entries where person_id = pid and month = m and tax_type = t) then raise exception 'مسجل لهذا الموظف في هذا الشهر؛ عدّل السجل الموجود'; end if;
    if p.finance_subject is not null and exists(select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.payload->>'month' = m::text and b.status in ('pending', 'approved')) then
      raise exception 'يوجد استحقاق مرتب لهذا الشهر؛ الضريبة تُدخل قبل إرسال المرتب أو تُصحَّح بقيد تصحيح';
    end if;
    insert into clinic_people.tax_entries(request_id, person_id, month, tax_type, amount, taxable_base, reference, note, created_by)
      values (rid, pid, m, t, amt, base, trim(coalesce(p_payload->>'reference', '')), trim(coalesce(p_payload->>'note', '')), me) returning id, to_jsonb(tax_entries.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'tax_create', v, null, afterj);
    return v;
  end if;

  select * into e from clinic_people.tax_entries where id = v for update;
  if not found then raise exception 'السجل غير موجود'; end if;
  if e.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'السجل تغير؛ أعد تحميله قبل الحفظ'; end if;
  if base is null and (not p_payload ? 'taxable_base' or public.money_scope() <> 'all') then base := e.taxable_base; end if;
  if amt is distinct from e.amount and length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب تغيير المبلغ'; end if;
  select * into p from clinic_people.people where id = e.person_id;
  if p.finance_subject is not null and exists(select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.payload->>'month' = e.month::text and b.status in ('pending', 'approved')) then
    raise exception 'يوجد استحقاق مرتب لهذا الشهر؛ لا يُعدَّل المبلغ بعد إرسال المرتب';
  end if;
  prior := to_jsonb(e);
  update clinic_people.tax_entries set amount = amt, taxable_base = base, reference = trim(coalesce(p_payload->>'reference', reference)), note = trim(coalesce(p_payload->>'note', note)), revision = revision + 1, updated_at = now() where id = v;
  select to_jsonb(x) into afterj from clinic_people.tax_entries x where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'tax_update', v, prior, afterj);
  return v;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
