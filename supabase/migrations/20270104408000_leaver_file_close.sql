-- Closing the file of a person who left (check of the staff area, faults F-F02 and F-F10). Two corrections:
-- 1. HR can close it. Before: «إغلاق ملف الموظف» on or after the last day switches the account off, and guard_admin_changes() lets only the owner
--    change an account, so the whole step was refused with «غير مسموح بتغيير الدور أو الحالة»; the automatic lock on the last day failed the same
--    way without a word. Now HR closes the file. Who switches the sign-in off is a choice (staff_rule_switches.leaver_lock_by_hr):
--      OFF (today's rule): the super admin only, by closing the file himself or by opening the leavers' screen; HR's closing leaves the account as it is;
--      ON: the guard accepts exactly one thing from a caller who may see the leavers' files: switching OFF the account of a person whose file is
--      completed, who did not come back, and whose last day has come. Nothing else may change with it; an owner's account is never touched this way.
--    A person who came back to work after an old closed file is never switched off, whoever opens the screen (before: each visit of the super admin did it).
-- 2. Nothing in his name is missed. A custody item handed to him after the statement was prepared was not looked at: now it stops the closing and is named.
--    A settlement below zero: the reference of the collection may be asked for first (staff_rule_switches.leaver_collect_first; OFF = closed as today,
--    and the closing itself now writes in the log what was still owed).
-- No new entry, no new right, no old file is touched.
-- Rollback: supabase/rollbacks/20270104408000_leaver_file_close.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.guard_admin_changes()') is null or md5(pg_get_functiondef('public.guard_admin_changes()'::regprocedure)) <> '13a1d7ac9704beaf11484123981e037d' then raise exception 'نص الدالة public.guard_admin_changes على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_offboarding_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_offboarding_command(text,jsonb)'::regprocedure)) <> 'f38a83dd52993aedf714aa8b97b48737' then raise exception 'نص الدالة public.hr_offboarding_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_offboarding_lock_due()') is null or md5(pg_get_functiondef('public.hr_offboarding_lock_due()'::regprocedure)) <> 'e5c397e740182570214cb9c6525582af' then raise exception 'نص الدالة public.hr_offboarding_lock_due على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- the account of a person whose file is completed, whose work has ended and whose last day has come; never the account of an owner. Only when the switch is on.
create function clinic_people.leaver_account(p_admin uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((public.staff_rules()->>'leaver_lock_by_hr')::boolean, false)
     and exists (select 1 from clinic_people.offboarding_cases o join clinic_people.people p on p.id = o.person_id
                  where p.admin_id = p_admin and p.status = 'ended' and o.status = 'completed' and o.last_day <= (now() at time zone 'Africa/Cairo')::date)
     and not exists (select 1 from public.admins a where a.id = p_admin and (a.role = 'super_admin'
                       or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'super_admin')))
$$;
revoke all on function clinic_people.leaver_account(uuid) from public, anon, authenticated;
-- grant-decision: public.guard_admin_changes
-- grant-decision: public.hr_offboarding_command
-- grant-decision: public.hr_offboarding_lock_due
CREATE OR REPLACE FUNCTION public.guard_admin_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o jsonb;
    n jsonb;
      k text;
      begin
        if public.is_super() then return new; end if;
          -- one exception: the account of a person who left is switched off when his closed file reaches its last day (20270104408000)
          if new.role is distinct from old.role or (new.active is distinct from old.active
             and not (old.active and not new.active and clinic_people.offboarding_view() and clinic_people.leaver_account(new.id))) then
              raise exception 'غير مسموح بتغيير الدور أو الحالة';
                end if;
                  if old.user_id is not null and new.user_id is distinct from old.user_id then
                      raise exception 'غير مسموح بتغيير ربط الحساب';
                        end if;
                          o := to_jsonb(old);
                            n := to_jsonb(new);
                              for k in select jsonb_object_keys(n) loop
                                  if (k like 'has\_%' or k like 'can\_%' or k = 'is_system_identity')
                                         and (n -> k) is distinct from (o -> k) then
                                               raise exception 'غير مسموح بتغيير الصلاحيات (%)', k;
                                                   end if;
                                                     end loop;
                                                       return new;
                                                       end $function$;
CREATE OR REPLACE FUNCTION public.hr_offboarding_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  c clinic_people.offboarding_cases%rowtype; p clinic_people.people%rowtype; l clinic_people.offboarding_lines%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  r text; d date; amt numeric; net jsonb; tid uuid; key text; n integer; bal numeric; due numeric; adv numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;

  if p_action = 'open' then
    if not clinic_people.manage() then raise exception 'فتح إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if rid is not null then select id into v from clinic_people.offboarding_cases where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = nullif(p_payload->>'person_id', '')::uuid for update;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if exists(select 1 from clinic_people.offboarding_cases where person_id = p.id and status not in ('completed', 'cancelled')) then raise exception 'يوجد إجراء إنهاء خدمة مفتوح لهذا الشخص'; end if;
    r := p_payload->>'reason'; if r not in ('resignation', 'termination', 'contract_end', 'other') then raise exception 'اختر سبب إنهاء الخدمة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    insert into clinic_people.offboarding_cases(request_id, person_id, last_day, reason, reason_note, created_by) values (rid, p.id, d, r, trim(coalesce(p_payload->>'reason_note', '')), me) returning id, to_jsonb(offboarding_cases.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_open', v, null, afterj);
    return v;
  end if;

  select * into c from clinic_people.offboarding_cases where id = v for update;
  if not found then raise exception 'الإجراء غير موجود'; end if;
  prior := to_jsonb(c);
  select * into p from clinic_people.people where id = c.person_id;

  if p_action = 'cancel' then
    if not clinic_people.manage() then raise exception 'إلغاء إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُلغى بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    update clinic_people.offboarding_cases set status = 'cancelled', cancel_reason = trim(p_payload->>'reason'), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'change_last_day' then
    if not clinic_people.manage() then raise exception 'تعديل آخر يوم لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُعدَّل آخر يوم بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    update clinic_people.offboarding_cases set last_day = d, status = 'requested', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'load_defaults' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    -- replace only the lines the system generated; manual lines and resolutions of manual lines are kept
    delete from clinic_people.offboarding_lines where case_id = c.id and source <> 'manual';
    key := p.doctor_key;
    if key is not null then
      insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by)
        select c.id, 'due_to_him', 'doctor_balance', 'رصيد الطبيب المستحق (حساب الطبيب)' || case when ob.id = public.default_branch_id() then '' else ' — ' || ob.name end, ob_amt.due_b, me
          from public.inventory_branches ob cross join lateral (select greatest(0, coalesce(clinic_finance.doctor_balance(key, array[ob.id]), 0)) due_b) ob_amt
         where ob_amt.due_b > 0 order by (ob.id = public.default_branch_id()) desc, ob.name;
    end if;
    if p.finance_subject is not null then
      due := greatest(0, coalesce(clinic_finance.employee_due(p.finance_subject), 0));
      if due > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_to_him', 'payroll', 'صافي مرتبات مستحقة لم تُصرف', due, me); end if;
      adv := greatest(0, coalesce(clinic_finance.employee_advance(p.finance_subject), 0));
      if adv > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_on_him', 'advance', 'سلف غير مستردة', adv, me); end if;
    end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, ref_id, resolution, created_by)
      select c.id, 'custody', 'custody', i.item_name || ' (' || i.code || ')' || case when i.status = 'with_holder' then '' when i.status = 'lost' then ' — مفقودة' else ' — تالفة' end, i.value, i.id, 'pending', me
      from clinic_people.custody_items i where i.holder_id = c.person_id and i.status in ('with_holder', 'lost', 'damaged');
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'add_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    r := p_payload->>'kind'; if r not in ('due_to_him', 'due_on_him', 'custody', 'document') then raise exception 'نوع البند غير معروف'; end if;
    amt := coalesce(nullif(p_payload->>'amount', '')::numeric, 0);
    if amt < 0 or amt >= 100000000 or amt <> round(amt, 2) then raise exception 'راجع المبلغ'; end if;
    if length(trim(coalesce(p_payload->>'label', ''))) < 2 then raise exception 'اكتب وصف البند'; end if;
    if r = 'document' then amt := 0; end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, resolution, created_by)
      values (c.id, r, 'manual', trim(p_payload->>'label'), amt, case when r in ('custody', 'document') then 'pending' else 'counted' end, me);
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'remove_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    delete from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id and source = 'manual';
    if not found then raise exception 'يُحذف البند اليدوي فقط؛ للبند التلقائي استخدم «تحميل البيانات» من جديد'; end if;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'resolve_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    select * into l from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id for update;
    if not found or l.kind not in ('custody', 'document') then raise exception 'البند لا يحتاج معالجة'; end if;
    r := p_payload->>'resolution';
    if r not in ('returned', 'deducted', 'waived') or (r = 'deducted' and l.kind = 'document') then raise exception 'اختر معالجة صحيحة للبند'; end if;
    if r = 'deducted' and l.amount <= 0 then raise exception 'لا تُخصم عهدة بلا قيمة'; end if;
    if r = 'waived' and length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب التنازل'; end if;
    update clinic_people.offboarding_lines set resolution = r, resolution_note = trim(coalesce(p_payload->>'note', '')) where id = l.id;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'submit_sheet' then
    perform clinic_finance.require_access('create');
    if c.status <> 'requested' then raise exception 'الكشف مرسل أو مغلق'; end if;
    if not exists(select 1 from clinic_people.offboarding_lines where case_id = c.id) then raise exception 'حمّل بيانات الكشف أو أضف بندًا قبل الإرسال'; end if;
    update clinic_people.offboarding_cases set status = 'sheet_ready', sheet_by = me, sheet_at = now(), return_note = '', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'return_sheet' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب إعادة الكشف'; end if;
    update clinic_people.offboarding_cases set status = 'requested', return_note = trim(p_payload->>'note'), sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'approve' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if c.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الكشف تغير؛ أعد تحميله قبل الاعتماد'; end if;
    if me = c.created_by or me = c.sheet_by then raise exception 'لا يعتمد المخالصة من فتح الإجراء أو أعدّ الكشف'; end if;
    if exists(select 1 from clinic_people.offboarding_lines where case_id = c.id and resolution = 'pending') then raise exception 'عالج كل العهد والمستندات (تسليم أو خصم أو تنازل) قبل الاعتماد'; end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'settlement' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للمخالصة'; end if;
    net := clinic_people.offboarding_net(c.id);
    update clinic_people.offboarding_cases set status = 'approved', approved_by = me, approved_at = now(), net_to_him = (net->>'to_him')::numeric, net_on_him = (net->>'on_him')::numeric, net_amount = (net->>'net')::numeric,
      settlement_template_id = tid, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'upload_signed' then
    if not clinic_people.manage() then raise exception 'رفع المخالصة الموقعة لإدارة الموارد البشرية'; end if;
    if c.status <> 'approved' then raise exception 'ارفع الملف بعد اعتماد المخالصة'; end if;
    if coalesce(p_payload->>'url', '') !~ '^https://' or length(p_payload->>'url') > 2000 then raise exception 'رابط الملف الموقع غير صحيح (يبدأ بـ https://)'; end if;
    update clinic_people.offboarding_cases set status = 'signed', signed_url = p_payload->>'url', signed_by = me, signed_at = now(), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'record_payment' then
    perform clinic_finance.require_access('create');
    if c.status not in ('approved', 'signed') then raise exception 'سجّل الصرف بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reference', ''))) < 2 then raise exception 'اكتب مرجع صرف صافي المخالصة'; end if;
    d := coalesce(nullif(p_payload->>'paid_on', '')::date, today);
    update clinic_people.offboarding_cases set payment_reference = trim(p_payload->>'reference'), paid_on = d, paid_by = me, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'issue_certificate' then
    if not clinic_people.manage() then raise exception 'شهادة الخبرة لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'لا تصدر الشهادة قبل اعتماد المخالصة'; end if;
    if c.signed_url is null then
      -- HARD BLOCK: the certificate unlocks only after the signed settlement file; the single exception is the owner role with a recorded reason
      if not public.has_role('super_admin') then raise exception 'لا تصدر شهادة الخبرة قبل رفع المخالصة الموقعة'; end if;
      if length(trim(coalesce(p_payload->>'override_reason', ''))) < 5 then raise exception 'استثناء المالك يحتاج سببًا مكتوبًا'; end if;
    end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'certificate' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للشهادة'; end if;
    update clinic_people.offboarding_cases set cert_issued_at = coalesce(cert_issued_at, now()), cert_issued_by = coalesce(cert_issued_by, me), cert_template_id = tid,
      cert_override_reason = case when c.signed_url is null then trim(p_payload->>'override_reason') else cert_override_reason end,
      cert_override_by = case when c.signed_url is null then me else cert_override_by end, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'stop_insurance' then
    if not clinic_people.manage() then raise exception 'إيقاف التأمينات لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'أوقف التأمينات بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d > today + 31 then raise exception 'راجع تاريخ إيقاف التأمينات'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(d, started_on), stop_reference = trim(coalesce(p_payload->>'reference', '')),
      notification_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    get diagnostics n = row_count;
    update clinic_people.offboarding_cases set insurance_stopped_on = d, insurance_reference = trim(coalesce(p_payload->>'reference', '')), insurance_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('stopped_enrollments', n);

  elsif p_action = 'complete' then
    if not clinic_people.manage() then raise exception 'إغلاق ملف الموظف لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed') then raise exception 'أغلق الملف بعد اعتماد المخالصة'; end if;
    if c.signed_url is null and c.cert_override_reason is null then raise exception 'ارفع المخالصة الموقعة أولًا (أو استثناء مسجّل من المالك)'; end if;
    if c.paid_on is null and coalesce(c.net_amount, 0) > 0 then raise exception 'سجّل صرف صافي المخالصة قبل إغلاق الملف'; end if;
    if c.paid_on is null and coalesce(c.net_amount, 0) < 0 and (public.staff_rules()->>'leaver_collect_first')::boolean then
      raise exception 'عليه % ج.م في المخالصة ولسه ما اتسجلش تحصيلهم. خلّي الحسابات تسجل مرجع التحصيل الأول، وبعدها اقفل الملف', replace(to_char(-c.net_amount, 'FM999,999,990.00'), '.00', '');
    end if;
    -- handed to him after the statement was prepared: the statement never saw it
    select string_agg(i.item_name || ' (' || i.code || ')', '، ' order by i.code) into r from clinic_people.custody_items i
     where i.holder_id = c.person_id and i.status in ('with_holder', 'lost', 'damaged')
       and not exists (select 1 from clinic_people.offboarding_lines x where x.case_id = c.id and x.kind = 'custody' and x.ref_id = i.id);
    if r is not null then raise exception 'معاه عهدة مش موجودة في كشف المخالصة: %. سجّل إرجاعها أو تحويلها من «العهد» قبل إغلاق الملف', r; end if;
    key := coalesce(p.doctor_key, p.code);
    update clinic_finance.doctor_contracts set valid_to = c.last_day where status = 'active' and doctor_key = key and valid_from <= c.last_day and valid_to > c.last_day;
    get diagnostics n = row_count;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(c.last_day, started_on), stop_reference = 'أُوقف عند إغلاق ملف الموظف', revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    update clinic_people.people set status = 'ended', end_date = c.last_day where id = c.person_id;
    update clinic_people.offboarding_cases set status = 'completed', completed_at = now(), completed_by = me, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('contracts_closed', n, 'owed_at_closing', case when c.paid_on is null and c.net_amount < 0 then -c.net_amount end);
    if c.last_day <= today and p.admin_id is not null and (public.is_super() or clinic_people.leaver_account(p.admin_id)) then
      update public.admins set active = false where id = p.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
    end if;

  else
    raise exception 'إجراء غير متاح';
  end if;

  select to_jsonb(x) || coalesce(afterj, '{}'::jsonb) into afterj from clinic_people.offboarding_cases x where id = c.id;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_' || p_action, c.id, prior, afterj);
  return c.id;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_offboarding_lock_due()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare n integer := 0; c record; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.offboarding_view() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  for c in select o.id, p.admin_id from clinic_people.offboarding_cases o join clinic_people.people p on p.id = o.person_id where o.status = 'completed' and p.status = 'ended' and o.last_day <= today and p.admin_id is not null loop
    if exists(select 1 from public.admins where id = c.admin_id and active) and (public.is_super() or clinic_people.leaver_account(c.admin_id)) then
      update public.admins set active = false where id = c.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (public.my_admin_id(), 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
      n := n + 1;
    end if;
  end loop;
  return n;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
