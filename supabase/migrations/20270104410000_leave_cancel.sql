-- A leave that did not happen (check of the staff area, fault F-F03, the leave part).
-- Before: nobody could undo an approved leave. A person who came to work on the day stayed «on leave» and lost the day's pay; «رجع بدري» refused the
--   first day, so a one-day leave had no way at all. And the person who asked could not take back a request still waiting for its review.
-- Both answers below wait for a choice: each works only when its switch is on (staff_rule_switches.leave_cancel_whole, request_withdraw). OFF = as today.
-- With the rule of «رجع بدري من الإجازة» as it is (owner 2026-12-06: HR writes it, another HR person approves, a super admin alone):
--   * «back on the first day» = the leave is cancelled as a whole: all its days go back to the balance, its days are ordinary work days again, and what
--     a sent salary had cut for it comes back as the same addition waiting for review. It keeps its dates and says «cancelled» (it is not deleted).
--   * hr_command('request_cancel'): a request still waiting is taken back by who wrote it or whose it is, or by HR (the rule of hr_mission 'cancel').
-- Not here (an owner decision): cancelling an approved outside mission. Nothing saved is touched.
-- Rollback: supabase/rollbacks/20270104410000_leave_cancel.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_leave_return(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_leave_return(text,jsonb)'::regprocedure)) <> '2296daeff5ada91c6ee4bf1641bbe2ff' then raise exception 'نص الدالة public.hr_leave_return على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('clinic_people.leave_return_apply(uuid,uuid,text)') is null or md5(pg_get_functiondef('clinic_people.leave_return_apply(uuid,uuid,text)'::regprocedure)) <> '7e6d5773fcabfca1625389bb7e2f655b' then raise exception 'نص الدالة clinic_people.leave_return_apply على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_command(text,jsonb)'::regprocedure)) <> 'f56790a7f3a4aafc3759beac4abf4743' then raise exception 'نص الدالة public.hr_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.hr_leave_return
-- grant-decision: clinic_people.leave_return_apply
-- grant-decision: public.hr_command
CREATE OR REPLACE FUNCTION public.hr_leave_return(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); sup boolean := coalesce(public.is_super(), false); r clinic_people.requests%rowtype;
        today date := (now() at time zone 'Africa/Cairo')::date; v_ret date; v_back numeric; v_max numeric; v_note text; res jsonb;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  if not clinic_people.manage() then raise exception 'قطع الإجازة للموارد البشرية' using errcode = '42501'; end if;
  v_note := btrim(coalesce(p_payload->>'note', p_payload->>'reason', ''));
  if p_action = 'list' then
    return jsonb_build_object('can_manage', true, 'is_super', sup, 'cancel_on', public.staff_rules()->'leave_cancel_whole', 'me', me, 'today', today,
      'leaves', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'person_id', q.person_id, 'name', pe.full_name, 'code', pe.code,
          'department', pe.department, 'leave_type', q.leave_type, 'from_date', q.from_date, 'to_date', q.to_date, 'units', q.units, 'note', q.note,
          'return_date', q.return_date, 'return_units_back', q.return_units_back, 'return_reason', q.return_reason, 'return_status', q.return_status,
          'return_by', q.return_by, 'return_by_name', (select name from public.admins where id = q.return_by), 'return_at', q.return_at,
          'return_review_note', q.return_review_note, 'original_to_date', q.original_to_date, 'original_units', q.original_units,
          'can_review', q.return_status = 'pending' and (q.return_by <> me or sup), 'can_cancel', q.return_status = 'pending' and (q.return_by = me or sup))
          order by (q.return_status = 'pending') desc, q.to_date desc)
        from clinic_people.requests q join clinic_people.people pe on pe.id = q.person_id
       where q.kind = 'leave' and q.status = 'approved' and clinic_people.visible(q.person_id)
         and (q.return_status = 'pending' or q.to_date >= today - 31)), '[]'::jsonb));
  end if;

  select * into r from clinic_people.requests where id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or r.kind <> 'leave' or not clinic_people.visible(r.person_id) then raise exception 'الإجازة مش موجودة'; end if;

  if p_action = 'request' then
    if r.status <> 'approved' then raise exception 'رجع بدري بيتسجل على إجازة معتمدة بس'; end if;
    if r.return_status = 'pending' then raise exception 'فيه طلب رجوع مستني على الإجازة دي'; end if;
    v_ret := nullif(p_payload->>'return_date', '')::date;
    if v_ret = r.from_date and not (public.staff_rules()->>'leave_cancel_whole')::boolean then
      raise exception 'يوم الرجوع لازم يكون بعد أول يوم في الإجازة (%) ولحد آخر يوم فيها (%)', r.from_date, r.to_date; end if;
    if v_ret is null or v_ret < r.from_date or v_ret > r.to_date then
      raise exception 'يوم الرجوع لازم يكون من أول يوم في الإجازة (%) لحد آخر يوم فيها (%)', r.from_date, r.to_date; end if;
    -- back on the first day = the leave did not happen; the absence deduction already given back for it was given back because of the leave
    if v_ret = r.from_date and r.refund_adjustment_id is not null then raise exception 'الإجازة دي اترد بسببها خصم غياب في المرتب. راجع البند ده في المرتبات الأول'; end if;
    if length(v_note) < 3 then raise exception 'اكتب سبب الرجوع'; end if;
    v_max := least(r.units, (r.to_date - v_ret + 1)::numeric);
    v_back := coalesce(nullif(p_payload->>'units_back', '')::numeric, v_max);
    if v_back < 0 or v_back > v_max or r.units - v_back > (v_ret - r.from_date)::numeric then
      raise exception 'الأيام اللي ترجع للرصيد من % لـ %', greatest(r.units - (v_ret - r.from_date), 0), v_max; end if;
    update clinic_people.requests set return_date = v_ret, return_units_back = v_back, return_reason = left(v_note, 500), return_status = 'pending',
           return_by = me, return_at = now(), return_reviewed_by = null, return_review_note = null, return_refund_id = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_request', r.id, jsonb_build_object('to_date', r.to_date, 'units', r.units),
            jsonb_build_object('return_date', v_ret, 'units_back', v_back, 'reason', left(v_note, 500), 'super_admin', sup));
    if sup then
      res := clinic_people.leave_return_apply(r.id, me, 'سوبر أدمن — اعتماد مباشر');
      return res || jsonb_build_object('status', 'approved');
    end if;
    return jsonb_build_object('id', r.id, 'status', 'pending', 'return_date', v_ret, 'units_back', v_back);

  elsif p_action = 'review' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by = me and not sup then raise exception 'طلب الرجوع محتاج حد تاني من الموارد البشرية يعتمده'; end if;
    if p_payload->>'decision' not in ('approved', 'rejected') then raise exception 'اختار اعتماد أو رفض'; end if;
    if p_payload->>'decision' = 'rejected' and length(v_note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if p_payload->>'decision' = 'approved' then
      return clinic_people.leave_return_apply(r.id, me, nullif(left(v_note, 500), '')) || jsonb_build_object('status', 'approved');
    end if;
    update clinic_people.requests set return_status = 'rejected', return_reviewed_by = me, return_review_note = left(v_note, 500) where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_reject', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back), jsonb_build_object('note', left(v_note, 500)));
    return jsonb_build_object('id', r.id, 'status', 'rejected');

  elsif p_action = 'cancel' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by <> me and not sup then raise exception 'اللي سجّل طلب الرجوع بس اللي يلغيه'; end if;
    update clinic_people.requests set return_date = null, return_units_back = null, return_reason = null, return_status = null, return_by = null, return_at = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_cancel', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back, 'reason', r.return_reason), '{}'::jsonb);
    return jsonb_build_object('id', r.id, 'status', 'cancelled');
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
CREATE OR REPLACE FUNCTION clinic_people.leave_return_apply(p_id uuid, p_actor uuid, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare r clinic_people.requests%rowtype; a clinic_people.requests%rowtype; p clinic_people.people%rowtype;
        new_to date; new_units numeric; m date; amt numeric := 0; n_months int := 0; adj uuid;
begin
  select * into r from clinic_people.requests where id = p_id for update;
  if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
  if r.status <> 'approved' or r.kind <> 'leave' then raise exception 'الإجازة مش معتمدة'; end if;
  if r.return_date < r.from_date or r.return_date > r.to_date then raise exception 'يوم الرجوع لازم يكون من أول يوم في الإجازة لحد آخر يوم فيها'; end if;
  new_to := r.return_date - 1; new_units := r.units - r.return_units_back;
  if new_units < 0 or new_units > new_to - r.from_date + 1 then raise exception 'عدد الأيام اللي هترجع للرصيد مش مظبوط'; end if;
  select * into p from clinic_people.people where id = r.person_id;
  -- salary already sent to finance for an affected month → refund the unpaid-leave deduction that is no longer due
  if r.leave_type <> 'excused' and p.finance_subject is not null then
    m := date_trunc('month', r.return_date)::date;
    while m <= r.to_date loop
      if exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject
                  and b.status in ('pending', 'approved') and (b.payload->>'month')::date = m) then
        amt := amt + (clinic_people.leave_unpaid_days(r.from_date, r.to_date, r.units, m) - clinic_people.leave_unpaid_days(r.from_date, new_to, new_units, m))
                     * clinic_people.day_wage(r.person_id, m);
        n_months := n_months + 1;
      end if;
      m := (m + interval '1 month')::date;
    end loop;
    if round(amt, 2) > 0 then
      insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, created_by)
      values (r.person_id, date_trunc('month', now() at time zone 'Africa/Cairo')::date, 'bonus', round(amt, 2),
              'LEAVE-RETURN-' || r.id || '-' || r.return_date,
              case when r.return_date = r.from_date then 'رد خصم إجازة بدون أجر بعد إلغاء الإجازة (' || r.from_date || ' — ' || r.to_date || ')؛ مرتب الشهر كان اتبعت للحسابات'
                   else 'رد خصم إجازة بدون أجر بعد الرجوع بدري يوم ' || r.return_date || ' (الإجازة كانت لحد ' || r.to_date || ')؛ مرتب الشهر كان اتبعت للحسابات' end, p_actor)
      returning id into adj;
    end if;
  end if;
  if r.return_date = r.from_date then   -- the whole leave: it keeps its dates and stops counting
    update clinic_people.requests set status = 'cancelled', return_status = 'approved', return_reviewed_by = p_actor, return_review_note = p_note, return_refund_id = adj
     where id = r.id returning * into a;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (p_actor, 'leave_cancel', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('refund', round(amt, 2), 'refund_adjustment_id', adj));
    return jsonb_build_object('id', r.id, 'cancelled', true, 'units', 0, 'units_back', r.return_units_back, 'refund', round(amt, 2), 'refund_months', n_months);
  end if;
  update clinic_people.requests set to_date = new_to, units = new_units,
         original_to_date = coalesce(original_to_date, r.to_date), original_units = coalesce(original_units, r.units),
         return_status = 'approved', return_reviewed_by = p_actor, return_review_note = p_note, return_refund_id = adj
   where id = r.id returning * into a;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (p_actor, 'leave_return', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('refund', round(amt, 2), 'refund_adjustment_id', adj));
  return jsonb_build_object('id', r.id, 'to_date', new_to, 'units', new_units, 'units_back', r.return_units_back, 'refund', round(amt, 2), 'refund_months', n_months);
end $function$;
CREATE OR REPLACE FUNCTION public.hr_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();m boolean:=clinic_people.manage();pid uuid:=nullif(p_payload->>'person_id','')::uuid;v uuid;oldp clinic_people.people%rowtype;r clinic_people.requests%rowtype;a clinic_people.attendance%rowtype;prior jsonb;afterj jsonb;balance numeric;brk text[];begin
 if me is null then raise exception 'سجل الدخول';end if;
 if p_action='person' then
  if not m then raise exception 'لا تملك إدارة الموارد البشرية';end if;
  v:=nullif(p_payload->>'id','')::uuid;
  if v is not null then select * into oldp from clinic_people.people where id=v for update;if not found or oldp.revision<>coalesce((p_payload->>'revision')::int,0) then raise exception 'الملف تغير؛ أعد تحميله قبل الحفظ';end if;prior:=to_jsonb(oldp);end if;
  if length(trim(coalesce(p_payload->>'full_name','')))<3 or trim(p_payload->>'full_name') !~ '[[:space:]]' then raise exception 'اكتب الاسم الثنائي على الأقل';end if;
  if nullif(p_payload->>'doctor_key','') is not null and not exists(select 1 from clinic_finance.doctor_contracts where doctor_key=p_payload->>'doctor_key') then raise exception 'اختر كود الطبيب الموجود في الحسابات';end if;
  if nullif(p_payload->>'finance_subject','') is not null and not exists(select 1 from clinic_finance.business_requests where kind='employment' and status='approved' and subject=p_payload->>'finance_subject') then raise exception 'اختر معرف الموظف من عقد الحسابات المعتمد';end if;
  if nullif(p_payload->>'manager_id','') is not null then
   if exists(with recursive chain as(select id,manager_id from clinic_people.people where id=(p_payload->>'manager_id')::uuid union select p.id,p.manager_id from clinic_people.people p join chain c on p.id=c.manager_id) select 1 from chain where id=v) then raise exception 'التبعية الإدارية دائرية';end if;
  end if;
  if v is null then insert into clinic_people.people(full_name,created_by) values(trim(p_payload->>'full_name'),me) returning id into v;end if;
  update clinic_people.people set full_name=trim(p_payload->>'full_name'),admin_id=nullif(p_payload->>'admin_id','')::uuid,phone=coalesce(p_payload->>'phone',''),email=coalesce(p_payload->>'email',''),kind=coalesce(p_payload->>'kind','employee'),doctor_key=nullif(p_payload->>'doctor_key',''),finance_subject=nullif(p_payload->>'finance_subject',''),department=coalesce(p_payload->>'department',''),job_title=coalesce(p_payload->>'job_title',''),branch=coalesce(p_payload->>'branch',''),manager_id=nullif(p_payload->>'manager_id','')::uuid,start_date=nullif(p_payload->>'start_date','')::date,end_date=nullif(p_payload->>'end_date','')::date,birth_date=nullif(p_payload->>'birth_date','')::date,emergency_name=coalesce(p_payload->>'emergency_name',''),emergency_phone=coalesce(p_payload->>'emergency_phone',''),status=coalesce(p_payload->>'status','active'),notes=coalesce(p_payload->>'notes',''),revision=revision+1,updated_at=now() where id=v returning to_jsonb(clinic_people.people.*) into afterj;
 elsif p_action='document' then
  if not m then raise exception 'إضافة المستندات لإدارة الموارد البشرية';end if;
  insert into clinic_people.documents(person_id,title,document_url,expires_on,created_by) values(pid,p_payload->>'title',p_payload->>'document_url',nullif(p_payload->>'expires_on','')::date,me) returning id,to_jsonb(clinic_people.documents.*) into v,afterj;
 elsif p_action='request' then
  if not clinic_people.visible(pid) or not exists(select 1 from clinic_people.people where id=pid and status<>'ended') then raise exception 'ملف الموظف غير متاح';end if;
  if p_payload->>'kind'='leave_credit' and not m then raise exception 'إضافة رصيد الإجازات للموارد البشرية';end if;
  if p_payload->>'kind' in ('leave','leave_credit') and ((p_payload->>'units')::numeric>1+(p_payload->>'to_date')::date-(p_payload->>'from_date')::date or extract(year from (p_payload->>'from_date')::date)<>extract(year from (p_payload->>'to_date')::date)) then raise exception 'راجع عدد أيام الإجازة وسنة الرصيد';end if;
  insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,created_by,leave_type,notice_reason) values(pid,p_payload->>'kind',(p_payload->>'from_date')::date,(p_payload->>'to_date')::date,(p_payload->>'units')::numeric,p_payload->>'note',me,case when p_payload->>'kind'='leave' then coalesce(nullif(p_payload->>'leave_type',''),'annual') end,nullif(trim(coalesce(p_payload->>'notice_reason','')),'')) returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 elsif p_action='request_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.status<>'pending' or r.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الطلب يحتاج مراجعًا آخر وسبب القرار';end if;
  perform 1 from clinic_people.people where id=r.person_id for update;
  if p_payload->>'decision'='approved' and r.kind='leave' then
   -- Leave rules (20261116100000): only annual and casual leave use the annual balance (Labor Law 14/2025 art. 128).
   -- unpaid leave balance 20261117020000: every leave type except excused uses one yearly unpaid balance; over it → owner-level only.
   if r.leave_type<>'excused' then
    select clinic_people.leave_allowance(extract(year from r.from_date)::int)+coalesce(sum(case when kind='leave_credit' then units when kind='leave' and leave_type<>'excused' then -units else 0 end),0) into balance from clinic_people.requests where person_id=r.person_id and status='approved' and extract(year from from_date)=extract(year from r.from_date);
    if balance<r.units and not clinic_people.is_owner_level() then raise exception 'الطلب أكتر من رصيد الأجازات (المتاح % يوم)؛ محتاج اعتماد المدير العام أو السوبر أدمن',greatest(balance,0);end if;
   end if;
   -- Out-of-rule requests: the reviewer's reason is the written exception. Sick leave without a certificate within 48 h,
   -- late sick leave and excused absences need an owner-level reviewer (super admin or general manager).
   brk:=r.rule_breaks||case when r.leave_type='sick' and (r.certificate_url is null or r.certificate_at>r.created_at+interval '48 hours') then array['no_certificate'] else '{}'::text[] end||case when r.leave_type<>'excused' and balance<r.units then array['over_balance'] else '{}'::text[] end;
   if brk&&array['sick_retroactive','no_certificate','excused'] and not clinic_people.is_owner_level() then raise exception 'الطلب ده محتاج اعتماد استثنائي من المدير العام أو السوبر أدمن (%)',array_to_string(clinic_people.leave_break_labels(brk),'، ');end if;
   if exists(select 1 from clinic_people.requests where person_id=r.person_id and kind='leave' and status='approved' and daterange(from_date,to_date,'[]')&&daterange(r.from_date,r.to_date,'[]')) then raise exception 'توجد إجازة متداخلة';end if;
  end if;
  prior:=to_jsonb(r);update clinic_people.requests set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note',exception_by=case when p_payload->>'decision'='approved' and cardinality(coalesce(brk,'{}'))>0 then me end where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
  if p_payload->>'decision'='approved' and r.kind='leave' then perform clinic_people.leave_refund(r.id,me);select to_jsonb(q) into afterj from clinic_people.requests q where q.id=r.id;end if;
 elsif p_action='request_cancel' then
  -- taken back before its review, by who wrote it or whose it is, or by HR (the rule of hr_mission 'cancel'); only when the switch is on
  if not (public.staff_rules()->>'request_withdraw')::boolean then raise exception 'إجراء غير متاح';end if;
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or not (m or r.created_by=me or exists(select 1 from clinic_people.people where id=r.person_id and admin_id=me)) then raise exception 'الطلب غير موجود';end if;
  if r.status<>'pending' then raise exception 'الطلب اتراجع خلاص، فمش هينفع يتسحب. كلّم الموارد البشرية';end if;
  prior:=to_jsonb(r);update clinic_people.requests set status='cancelled',review_note=coalesce(nullif(left(btrim(coalesce(p_payload->>'note','')),500),''),'اتسحب قبل المراجعة') where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 elsif p_action='attendance' then
  if not m then raise exception 'تسجيل الحضور للموارد البشرية';end if;
  insert into clinic_people.attendance(person_id,day,scheduled_start,scheduled_end,actual_start,actual_end,note,created_by) values(pid,(p_payload->>'day')::date,(p_payload->>'scheduled_start')::timestamptz,(p_payload->>'scheduled_end')::timestamptz,nullif(p_payload->>'actual_start','')::timestamptz,nullif(p_payload->>'actual_end','')::timestamptz,coalesce(p_payload->>'note',''),me) returning id,to_jsonb(clinic_people.attendance.*) into v,afterj;
 elsif p_action='attendance_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into a from clinic_people.attendance where id=(p_payload->>'id')::uuid for update;
  if not found or a.status<>'pending' or a.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الحضور يحتاج مراجعًا آخر وسبب القرار';end if;
  prior:=to_jsonb(a);update clinic_people.attendance set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=a.id returning id,to_jsonb(clinic_people.attendance.*) into v,afterj;
 elsif p_action='sick_certificate' then
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.kind<>'leave' or r.leave_type<>'sick' or r.status<>'pending' or not clinic_people.visible(r.person_id) then raise exception 'اختر إجازة مرضية قيد المراجعة';end if;
  if coalesce(p_payload->>'certificate_url','') !~ '^https://[^[:space:]]{8,}$' then raise exception 'الصق رابط الشهادة الطبية (يبدأ بـ https://)';end if;
  prior:=to_jsonb(r);update clinic_people.requests set certificate_url=p_payload->>'certificate_url',certificate_at=now() where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 else raise exception 'إجراء غير متاح';end if;
 insert into clinic_people.audit(actor_id,action,record_id,before_data,after_data) values(me,p_action,v,prior,afterj);return v;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
