-- LIVE bodies (read 2026-12-10 through the mailbox) of the 14 functions 20261210130000_branch_main_treasury patches, plus
-- clinic_finance.stamp_branch (unchanged). One statement per function, separated by a line «-- ---».
CREATE OR REPLACE FUNCTION clinic_finance.handover_booking_base(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$declare v jsonb:=clinic_finance.treasury_booking_snapshot_base(p_from,p_to);begin
 v:=v||jsonb_build_object('treasury_main',(select jsonb_build_object('id',id,'name',name) from clinic_finance.registers where treasury_kind='main'),'treasury_transfers',(select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object('from_register',r.name,'to_register_name',rt.name) order by t.created_at desc),'[]') from clinic_finance.treasury_transfers t join clinic_finance.shifts sh on sh.id=t.from_shift join clinic_finance.registers r on r.id=sh.register_id join clinic_finance.registers rt on rt.id=t.to_register where t.created_by=public.my_admin_id() and (t.status='pending' or (t.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)));
 v:=jsonb_set(v,'{shifts}',(select coalesce(jsonb_agg(x||jsonb_build_object('cashier_id',sh.cashier_id,'register_id',sh.register_id)),'[]') from jsonb_array_elements(v->'shifts') x join clinic_finance.shifts sh on sh.id=(x->>'id')::uuid));
 return jsonb_set(v,'{registers}',(select coalesce(jsonb_agg(x),'[]') from jsonb_array_elements(v->'registers')x join clinic_finance.registers r on r.id=(x->>'id')::uuid where clinic_finance.allowed('review') or r.assigned_to=public.my_admin_id() or (r.treasury_kind='unconfigured' and not exists(select 1 from clinic_finance.registers where treasury_kind='main')) or exists(select 1 from clinic_finance.shifts sh where sh.register_id=r.id and sh.cashier_id=public.my_admin_id() and sh.status<>'reviewed')));
end $function$;
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.handover_snapshot_base(p_from date, p_to date, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$declare v jsonb:=clinic_finance.treasury_snapshot_base(p_from,p_to,p_offset);reviewer boolean:=clinic_finance.allowed('review');begin
 v:=jsonb_set(v,'{registers}',(select coalesce(jsonb_agg(to_jsonb(r)||case when reviewer then jsonb_build_object('balance',clinic_finance.treasury_balance(r.id)) else '{}'::jsonb end order by r.name),'[]') from clinic_finance.registers r where reviewer or r.assigned_to=public.my_admin_id() or (r.treasury_kind='unconfigured' and not exists(select 1 from clinic_finance.registers where treasury_kind='main')) or exists(select 1 from clinic_finance.shifts sh where sh.register_id=r.id and sh.cashier_id=public.my_admin_id() and sh.status<>'reviewed')));
 if reviewer then v:=jsonb_set(v,'{finance_accounts}',(select coalesce(jsonb_agg(to_jsonb(a)||to_jsonb(c)||jsonb_build_object('level',clinic_finance.account_level(a.code),'used',clinic_finance.account_in_use(a.code)) order by a.code),'[]') from clinic_finance.accounts a join clinic_finance.account_config c on c.code=a.code));end if;
 return v||jsonb_build_object('treasury_staff',case when reviewer then(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name) order by name),'[]') from public.admins where active) else '[]'::jsonb end,'treasury_main',(select jsonb_build_object('id',id,'name',name) from clinic_finance.registers where treasury_kind='main'),'treasury_transfers',(select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object('from_register',r.name,'to_register_name',rt.name) order by t.created_at desc),'[]') from clinic_finance.treasury_transfers t join clinic_finance.shifts s on s.id=t.from_shift join clinic_finance.registers r on r.id=s.register_id join clinic_finance.registers rt on rt.id=t.to_register where (reviewer or t.created_by=public.my_admin_id()) and (t.status='pending' or (t.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)));
end $function$;
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.treasury_command_before_platform(p_action text, p_payload jsonb, p_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=clinic_finance.booking_access('create');s clinic_finance.shifts%rowtype;t clinic_finance.treasury_transfers%rowtype;op clinic_finance.journal_operations%rowtype;j record;total numeric:=0;v jsonb;target uuid;expected numeric;begin
 perform clinic_finance.lock_day();
 if p_action='reopen_end' then
 if p_token is null then raise exception 'مفتاح العملية مطلوب';end if;
 select * into s from clinic_finance.shifts where id=(p_payload->>'shift_id')::uuid for update;
 if not found or s.cashier_id<>me or s.status<>'open' or s.ended_at is null or exists(select 1 from clinic_finance.treasury_transfers where from_shift=s.id and status='pending') or exists(select 1 from clinic_finance.treasury_transfers where from_shift=s.id and status='approved') then raise exception 'إعادة الجرد متاحة لصاحب الوردية بعد رفض التسليم فقط';end if;
 update clinic_finance.shifts set ended_at=null,end_counted=null,end_expected=null,end_counts=null where id=s.id;
 insert into clinic_finance.audit(actor,action,entity_id) values(me,'shift_recount_after_rejection',s.id);return jsonb_build_object('shift_id',s.id);
 end if;
 if p_action='transfer_request' and exists(select 1 from clinic_finance.shifts where id=(p_payload->>'from_shift')::uuid and ended_at is not null) then raise exception 'تسليم نهاية الوردية مسجل بالفعل';end if;
 if p_action<>'end_shift' then
 if exists(select 1 from clinic_finance.journal_operations where actor=me and token=p_token) then return clinic_finance.handover_command_base(p_action,p_payload,p_token);end if;
 v:=clinic_finance.handover_command_base(p_action,p_payload,p_token);
 if p_action='register_save' and p_payload ? 'notes' then update clinic_finance.registers set notes=left(coalesce(p_payload->>'notes',''),1000) where id=(v->>'id')::uuid;select to_jsonb(r) into v from clinic_finance.registers r where id=(v->>'id')::uuid;end if;
 if p_action='transfer_review' and (p_payload->>'approve')::boolean then
 select * into t from clinic_finance.treasury_transfers where id=(p_payload->>'id')::uuid;
 select * into s from clinic_finance.shifts where id=t.from_shift for update;
 if s.ended_at is not null and s.status='open' then
 update clinic_finance.shifts set status='submitted',closed_at=now(),counted=0,denominations='{"1":0}',close_event_no=(select coalesce(max(event_no),0) from clinic_finance.entries) where id=s.id;
 if s.end_counted<>s.end_expected then insert into clinic_finance.cash_cases(shift_id,difference) values(s.id,s.end_counted-s.end_expected) on conflict(shift_id) do nothing;end if;
 end if;
 end if;return v;
 end if;
 if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'طلب غير صالح';end if;
 select * into op from clinic_finance.journal_operations where actor=me and token=p_token;
 if found then if op.action<>'treasury_end_shift' or op.payload<>p_payload then raise exception 'مفتاح مكرر لبيانات مختلفة';end if;return op.result;end if;
 select * into s from clinic_finance.shifts where id=(p_payload->>'shift_id')::uuid for update;
 if not found or s.cashier_id<>me or s.status<>'open' or s.ended_at is not null or s.is_main then raise exception 'اختر وردية تحصيل مفتوحة تخصك';end if;
 if clinic_finance.has_pending_shift(s.id) or exists(select 1 from clinic_finance.treasury_transfers where from_shift=s.id and status='pending') then raise exception 'راجع طلبات الوردية المعلقة أولًا';end if;
 if jsonb_typeof(p_payload->'counts') is distinct from 'object' or p_payload->'counts'='{}'::jsonb then raise exception 'أدخل جرد الفئات النقدية';end if;
 for j in select key,value from jsonb_each_text(p_payload->'counts') loop
 if j.key not in('200','100','50','20','10','5','1','0.5','0.25') or j.value is null or j.value!~'^[0-9]{1,7}$' then raise exception 'فئات أو أعداد غير صالحة';end if;total:=total+j.key::numeric*j.value::numeric;
 end loop;
 select id into target from clinic_finance.registers where treasury_kind='main' and id<>s.register_id;
 if target is null then raise exception 'جهّز الخزينة الرئيسية أولًا';end if;
 expected:=clinic_finance.shift_cash(s.id);

 update clinic_finance.shifts set ended_at=now(),end_counted=total,end_expected=expected,end_counts=p_payload->'counts',note=left(coalesce(p_payload->>'note',''),1000) where id=s.id;
 if total>0 then
 insert into clinic_finance.treasury_transfers(from_shift,to_register,amount,reference,reason,created_by) values(s.id,target,total,'SHIFT-'||s.id::text||'-'||p_token::text,'تسليم نهاية الوردية',me) returning * into t;
 else
 update clinic_finance.shifts set status='submitted',closed_at=now(),counted=0,denominations='{"1":0}',close_event_no=(select coalesce(max(event_no),0) from clinic_finance.entries) where id=s.id;
 if expected<>0 then insert into clinic_finance.cash_cases(shift_id,difference) values(s.id,-expected) on conflict(shift_id) do nothing;end if;
 end if;
 v:=jsonb_build_object('shift_id',s.id,'transfer_id',t.id,'counted',total,'expected',expected,'difference',total-expected,'status',case when total>0 then 'awaiting_receipt' else 'submitted' end);
 insert into clinic_finance.journal_operations values(me,p_token,'treasury_end_shift',p_payload,v,now());
 insert into clinic_finance.audit(actor,action,entity_id,detail) values(me,'shift_ended_for_handover',s.id,v);return v;
end $function$;
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.clinic_finance_month_end_before_audit(p_action text, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); fin boolean; mgr boolean; rec boolean; m date; m_end date; pt clinic_finance.month_end_parties%rowtype;
  st clinic_finance.month_end_settlements%rowtype; it clinic_finance.month_end_items%rowtype; amt numeric; tok uuid; left_ numeric; e uuid; cashacct text; sh uuid; ok boolean;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  fin := public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  rec := public.has_role('reception') or public.has_role('customer_service');
  p := coalesce(p, '{}'::jsonb);
  begin m := date_trunc('month', coalesce((p->>'month')::date, (now() at time zone 'Africa/Cairo')::date))::date; exception when others then raise exception 'الشهر غير صالح'; end;
  m_end := (m + interval '1 month' - interval '1 day')::date;

  if p_action = 'statement' then
    if not fin then raise exception 'حسابات آخر الشهر للحسابات والإدارة' using errcode = '42501'; end if;
    return jsonb_build_object('month', m, 'can_rate', public.has_role('financial_manager') or public.has_role('super_admin'),
      'can_request', public.has_role('accountant') or public.has_role('financial_manager'), 'can_review', mgr,
      'main_shift', (select s.id from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1),
      'parties', (select coalesce(jsonb_agg(x order by x.sort), '[]'::jsonb) from (
        select q.key, q.name, q.direction, q.percent, q.sort, l.n count, l.total accrued,
               coalesce((select sum(amount) from clinic_finance.month_end_settlements z where z.party = q.key and z.month = m and z.status = 'approved'), 0) settled,
               coalesce((select sum(amount) from clinic_finance.month_end_settlements z where z.party = q.key and z.month = m and z.status = 'pending'), 0) pending,
               l.total - coalesce((select sum(amount) from clinic_finance.month_end_settlements z where z.party = q.key and z.month = m and z.status in ('approved', 'pending')), 0) remaining
        from clinic_finance.month_end_parties q
        cross join lateral (select count(*)::int n, coalesce(sum(amount), 0) total from clinic_finance.month_end_lines(q.key, m, m_end)) l) x),
      'settlements', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'party', z.party, 'amount', z.amount, 'method', z.method, 'reference', z.reference, 'note', z.note,
               'status', z.status, 'by', (select name from public.admins where id = z.created_by), 'mine', z.created_by = me, 'at', z.created_at,
               'reviewed_by', (select name from public.admins where id = z.reviewed_by), 'review_note', z.review_note) order by z.created_at desc), '[]'::jsonb)
        from clinic_finance.month_end_settlements z where z.month = m));

  elsif p_action = 'lines' then
    if not fin then raise exception 'حسابات آخر الشهر للحسابات والإدارة' using errcode = '42501'; end if;
    if not exists (select 1 from clinic_finance.month_end_parties where key = p->>'party') then raise exception 'الجهة غير موجودة'; end if;
    return jsonb_build_object('party', p->>'party', 'month', m, 'lines', (select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'ref', l.ref, 'description', l.description, 'base', l.base, 'amount', l.amount) order by l.day, l.ref), '[]'::jsonb)
        from (select * from clinic_finance.month_end_lines(p->>'party', m, m_end) limit 2000) l),
      'items', case when p->>'party' in ('dental_lab', 'tahera') then (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'day', i.day, 'ref', i.ref, 'description', i.description, 'amount', i.amount,
               'voided', i.voided_at is not null, 'void_reason', i.void_reason, 'by', (select name from public.admins where id = i.created_by)) order by i.day, i.created_at), '[]'::jsonb)
        from clinic_finance.month_end_items i where i.party = p->>'party' and i.day between m and m_end) end);

  elsif p_action = 'my_items' then
    if not (fin or rec) then raise exception 'مش متاح' using errcode = '42501'; end if;
    return jsonb_build_object('tahera_percent', (select percent from clinic_finance.month_end_parties where key = 'tahera'),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'party', i.party, 'day', i.day, 'ref', i.ref, 'description', i.description, 'amount', i.amount,
         'voided', i.voided_at is not null) order by i.created_at desc), '[]'::jsonb)
       from (select * from clinic_finance.month_end_items where created_by = me and created_at > now() - interval '2 days' order by created_at desc limit 20) i));

  elsif p_action = 'set_rate' then
    if not (public.has_role('financial_manager') or public.has_role('super_admin')) then raise exception 'النسب يحددها المدير المالي أو السوبر أدمن' using errcode = '42501'; end if;
    select * into pt from clinic_finance.month_end_parties where key = p->>'party' for update;
    if not found or pt.key in ('lab', 'dental_lab') then raise exception 'الجهة دي مالهاش نسبة'; end if;
    begin amt := nullif(p->>'percent', '')::numeric; exception when others then raise exception 'النسبة غير صالحة'; end;
    if amt is not null and (amt < 0 or amt > 100) then raise exception 'النسبة من 0 لـ 100'; end if;
    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_rate', null, jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt));
    return jsonb_build_object('party', pt.key, 'percent', amt);

  elsif p_action = 'add_item' then
    perform clinic_finance.lock_day();
    if p->>'party' = 'tahera' and not (fin or rec) then raise exception 'تسجيل التحويلات للاستقبال أو الحسابات' using errcode = '42501'; end if;
    if p->>'party' = 'dental_lab' and not (fin or rec) then raise exception 'تسجيل فواتير معمل الأسنان للاستقبال أو الحسابات' using errcode = '42501'; end if;
    if coalesce(p->>'party', '') not in ('tahera', 'dental_lab') then raise exception 'الجهة غير صالحة'; end if;
    begin amt := (p->>'amount')::numeric; tok := (p->>'token')::uuid; exception when others then raise exception 'راجع المبلغ'; end;
    if amt is null or amt <= 0 or amt <> round(amt, 2) then raise exception 'المبلغ غير صالح'; end if;
    select * into it from clinic_finance.month_end_items where created_by = me and token = tok;
    if found then return to_jsonb(it); end if;
    insert into clinic_finance.month_end_items(party, day, ref, description, amount, created_by, token)
      values (p->>'party', coalesce((p->>'day')::date, (now() at time zone 'Africa/Cairo')::date), btrim(coalesce(p->>'ref', '')), btrim(coalesce(p->>'description', '')), amt, me, tok) returning * into it;
    if it.day > (now() at time zone 'Africa/Cairo')::date then raise exception 'التاريخ في المستقبل'; end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item', it.id, jsonb_build_object('party', it.party, 'amount', it.amount));
    return to_jsonb(it);

  elsif p_action = 'void_item' then
    if not fin then raise exception 'الإلغاء للحسابات' using errcode = '42501'; end if;
    select * into it from clinic_finance.month_end_items where id = (p->>'id')::uuid for update;
    if not found or it.voided_at is not null then raise exception 'السطر مش موجود'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    update clinic_finance.month_end_items set voided_by = me, voided_at = now(), void_reason = btrim(p->>'reason') where id = it.id returning * into it;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void', it.id, jsonb_build_object('reason', it.void_reason));
    return to_jsonb(it);

  elsif p_action = 'settle_request' then
    perform clinic_finance.lock_day();
    if not (public.has_role('accountant') or public.has_role('financial_manager')) then raise exception 'طلب السداد للمحاسب أو المدير المالي' using errcode = '42501'; end if;
    select * into pt from clinic_finance.month_end_parties where key = p->>'party';
    if not found then raise exception 'الجهة غير موجودة'; end if;
    begin amt := (p->>'amount')::numeric; tok := (p->>'token')::uuid; exception when others then raise exception 'راجع المبلغ'; end;
    if amt is null or amt <= 0 or amt <> round(amt, 2) then raise exception 'المبلغ غير صالح'; end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank', 'wallet') then raise exception 'اختار طريقة السداد'; end if;
    select * into st from clinic_finance.month_end_settlements where created_by = me and token = tok;
    if found then return to_jsonb(st); end if;
    select coalesce(sum(amount), 0) into left_ from clinic_finance.month_end_lines(pt.key, m, m_end);
    left_ := left_ - coalesce((select sum(amount) from clinic_finance.month_end_settlements where party = pt.key and month = m and status in ('approved', 'pending')), 0);
    if amt > left_ then raise exception 'المبلغ أكبر من المتبقي للشهر ده (%)', greatest(left_, 0); end if;
    if p->>'method' = 'cash' then
      select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
      if sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    end if;
    insert into clinic_finance.month_end_settlements(party, month, amount, method, shift_id, reference, note, created_by, token)
      values (pt.key, m, amt, p->>'method', sh, btrim(coalesce(p->>'reference', '')), nullif(btrim(coalesce(p->>'note', '')), ''), me, tok) returning * into st;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_settle_request', st.id, jsonb_build_object('party', st.party, 'amount', st.amount, 'month', m));
    return to_jsonb(st);

  elsif p_action = 'settle_review' then
    perform clinic_finance.lock_day();
    if not mgr then raise exception 'اعتماد السداد للمدير المالي أو المدير العام أو السوبر أدمن' using errcode = '42501'; end if;
    select * into st from clinic_finance.month_end_settlements where id = (p->>'id')::uuid for update;
    if not found or st.status <> 'pending' then raise exception 'الطلب اتراجع قبل كده'; end if;
    if st.created_by = me then raise exception 'مينفعش تعتمد طلب انت عامله' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.month_end_settlements set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = st.id returning * into st;
    else
      select * into pt from clinic_finance.month_end_parties where key = st.party;
      cashacct := case st.method when 'cash' then '1111' when 'bank' then '1112' else '1115' end;
      if st.method = 'cash' and not exists (select 1 from clinic_finance.shifts where id = st.shift_id and status = 'open' and ended_at is null) then raise exception 'وردية الخزينة الرئيسية اتقفلت — اعمل طلب جديد'; end if;
      if pt.direction = 'payable' then
        e := clinic_finance.post('month_end_settlement', st.id, 'سداد ' || pt.name || ' — ' || to_char(st.month, 'YYYY-MM') || ' — ' || st.reference, case when st.method = 'cash' then st.shift_id end, pt.account, cashacct, st.amount);
      else
        e := clinic_finance.post('month_end_settlement', st.id, 'تحصيل نسبة ' || pt.name || ' — ' || to_char(st.month, 'YYYY-MM') || ' — ' || st.reference, case when st.method = 'cash' then st.shift_id end, cashacct, pt.account, st.amount);
      end if;
      update clinic_finance.month_end_settlements set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''), entry_id = e where id = st.id returning * into st;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_settle_review', st.id, jsonb_build_object('ok', ok, 'entry', st.entry_id));
    return to_jsonb(st);
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_month_end(p_action text, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); fin boolean; mgr boolean; reqr boolean; r jsonb; pt clinic_finance.month_end_parties%rowtype;
  au clinic_finance.platform_audits%rowtype; st clinic_finance.month_end_settlements%rowtype; f date; t date; t_end date; ours_ numeric; n int;
  amt numeric; val numeric; tok uuid; left_ numeric; e1 uuid; e2 uuid; cashacct text; sh uuid; ok boolean; dk text; da text; m date;
  plat constant text[] := array['vezeeta', 'clinidu', 'akshef', 'kafaret'];
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  fin := public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  reqr := public.has_role('accountant') or public.has_role('financial_manager');
  p := coalesce(p, '{}'::jsonb);

  -- every non-platform path is the previous function, unchanged
  if p_action = 'settle_review' then
    select * into st from clinic_finance.month_end_settlements where id = nullif(p->>'id', '')::uuid;
    if not found or not (st.party = any(plat)) then return clinic_finance.clinic_finance_month_end_before_audit(p_action, p); end if;
  elsif p_action = 'settle_request' then
    if not (coalesce(p->>'party', '') = any(plat)) then return clinic_finance.clinic_finance_month_end_before_audit(p_action, p); end if;
  elsif p_action = 'statement' then
    r := clinic_finance.clinic_finance_month_end_before_audit(p_action, p);
    return r || jsonb_build_object('parties', (select coalesce(jsonb_agg(case when x->>'key' = any(plat) then x || jsonb_build_object(
        'balance', b.balance, 'pending', b.pending, 'settled', b.settled, 'deducted', b.deducted, 'remaining', greatest(b.balance - b.pending, 0), 'audited_through', b.last_audit, 'platform', true)
        else x end order by (x->>'sort')::int), '[]'::jsonb)
      from jsonb_array_elements(r->'parties') x left join clinic_finance.platform_balances() b on b.party = x->>'key'),
      'can_audit', reqr);
  elsif p_action not in ('platforms', 'audits', 'audit_preview', 'audit_request', 'audit_review') then
    return clinic_finance.clinic_finance_month_end_before_audit(p_action, p);
  end if;

  if p_action = 'platforms' then
    if not fin then raise exception 'مستحقات المنصات للحسابات والإدارة' using errcode = '42501'; end if;
    return jsonb_build_object('can_audit', reqr, 'platforms', (select coalesce(jsonb_agg(to_jsonb(b) order by q.sort), '[]'::jsonb)
      from clinic_finance.platform_balances() b join clinic_finance.month_end_parties q on q.key = b.party));

  elsif p_action = 'audits' then
    if not fin then raise exception 'مراجعات المنصات للحسابات والإدارة' using errcode = '42501'; end if;
    return jsonb_build_object('can_audit', reqr, 'can_review', mgr,
      'income_account', jsonb_build_object('code', '4122', 'name', (select name from clinic_finance.accounts where code = '4122')),
      'audits', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'party', a.party, 'party_name', q.name, 'from', a.from_month, 'to', a.to_month,
          'ours', a.ours, 'cases', a.cases, 'theirs', a.theirs, 'theirs_ref', a.theirs_ref, 'agreed_mode', a.agreed_mode, 'agreed_value', a.agreed_value,
          'agreed', a.agreed, 'deduction', greatest(a.ours - a.agreed, 0), 'extra', greatest(a.agreed - a.ours, 0), 'reason', a.reason,
          'dest_kind', a.dest_kind, 'dest_account', a.dest_account, 'dest_name', (select name from clinic_finance.accounts where code = a.dest_account),
          'status', a.status, 'by', (select name from public.admins where id = a.created_by), 'mine', a.created_by = me, 'at', a.created_at,
          'reviewed_by', (select name from public.admins where id = a.reviewed_by), 'review_note', a.review_note) order by a.created_at desc), '[]'::jsonb)
        from (select * from clinic_finance.platform_audits order by created_at desc limit 100) a join clinic_finance.month_end_parties q on q.key = a.party));
  end if;

  if p_action in ('audit_preview', 'audit_request') then
    if not (case when p_action = 'audit_preview' then fin else reqr end) then raise exception 'مراجعة الفترة للمحاسب أو المدير المالي' using errcode = '42501'; end if;
    select * into pt from clinic_finance.month_end_parties where key = p->>'party';
    if not found or not (pt.key = any(plat)) then raise exception 'اختار منصة الحجز'; end if;
    begin f := date_trunc('month', (p->>'from')::date)::date; t := date_trunc('month', coalesce((p->>'to')::date, (p->>'from')::date))::date;
    exception when others then raise exception 'الفترة غير صالحة'; end;
    if f is null or t is null or t < f or t > (f + interval '1 month')::date then raise exception 'الفترة شهر أو شهرين بس'; end if;
    if t > date_trunc('month', (now() at time zone 'Africa/Cairo'))::date then raise exception 'الفترة لسه مجتش'; end if;
    t_end := (t + interval '1 month' - interval '1 day')::date;
    select coalesce(sum(l.amount), 0), count(*) into ours_, n from clinic_finance.month_end_lines(pt.key, f, t_end) l;
    if p_action = 'audit_preview' then
      return jsonb_build_object('party', pt.key, 'name', pt.name, 'percent', pt.percent, 'from', f, 'to', t, 'ours', ours_, 'cases', n,
        'overlap', exists (select 1 from clinic_finance.platform_audits a where a.party = pt.key and a.status in ('pending', 'approved') and a.from_month <= t and a.to_month >= f));
    end if;
    perform clinic_finance.lock_day();
    begin tok := (p->>'token')::uuid; amt := nullif(p->>'theirs', '')::numeric; val := nullif(p->>'agreed_value', '')::numeric;
    exception when others then raise exception 'راجع الأرقام'; end;
    if tok is null then raise exception 'راجع الأرقام'; end if;
    select * into au from clinic_finance.platform_audits where created_by = me and token = tok;
    if found then return to_jsonb(au); end if;
    perform 1 from clinic_finance.month_end_parties where key = pt.key for update;
    if exists (select 1 from clinic_finance.platform_audits a where a.party = pt.key and a.status in ('pending', 'approved') and a.from_month <= t and a.to_month >= f)
      then raise exception 'الفترة دي (أو جزء منها) اتراجعت قبل كده لنفس المنصة'; end if;
    if amt is null or amt < 0 or amt <> round(amt, 2) then raise exception 'اكتب رقمهم (مطالبة المنصة)'; end if;
    if length(btrim(coalesce(p->>'theirs_ref', ''))) < 2 then raise exception 'اكتب رقم فاتورتهم أو مرجع المطالبة'; end if;
    if coalesce(p->>'agreed_mode', '') not in ('amount', 'percent') then raise exception 'اختار المتفق عليه: مبلغ أو نسبة'; end if;
    if val is null or val < 0 then raise exception 'اكتب المتفق عليه'; end if;
    if p->>'agreed_mode' = 'percent' then
      if val > 200 then raise exception 'النسبة من رقمنا كبيرة أوي'; end if;
      amt := round(ours_ * val / 100, 2);
    else
      if val <> round(val, 2) then raise exception 'المبلغ المتفق عليه غير صالح'; end if;
      amt := val;
    end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الاتفاق'; end if;
    if coalesce(p->>'dest_kind', 'income') <> 'income' or coalesce(nullif(p->>'dest_account', ''), '4122') <> '4122'
      then raise exception 'خصم المراجعة بيروح لحساب الشركة بس (4122)'; end if;
    dk := null; da := null;
    if amt < ours_ then dk := 'income'; da := '4122'; end if;
    insert into clinic_finance.platform_audits(party, from_month, to_month, ours, cases, theirs, theirs_ref, agreed_mode, agreed_value, agreed, reason,
      dest_kind, dest_account, created_by, token)
      values (pt.key, f, t, ours_, n, (p->>'theirs')::numeric, btrim(p->>'theirs_ref'), p->>'agreed_mode', val, amt, btrim(p->>'reason'), dk, da, me, tok)
      returning * into au;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'platform_audit_request', au.id,
      jsonb_build_object('party', au.party, 'from', au.from_month, 'to', au.to_month, 'ours', au.ours, 'theirs', au.theirs, 'agreed', au.agreed, 'dest', au.dest_account));
    return to_jsonb(au);

  elsif p_action = 'audit_review' then
    perform clinic_finance.lock_day();
    if not mgr then raise exception 'اعتماد المراجعة للمدير المالي أو المدير العام أو السوبر أدمن' using errcode = '42501'; end if;
    select * into au from clinic_finance.platform_audits where id = nullif(p->>'id', '')::uuid for update;
    if not found or au.status <> 'pending' then raise exception 'المراجعة اتراجعت قبل كده'; end if;
    if au.created_by = me then raise exception 'مينفعش تعتمد مراجعة انت عاملها' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.platform_audits set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = au.id returning * into au;
    else
      select * into pt from clinic_finance.month_end_parties where key = au.party;
      select coalesce(sum(l.amount), 0) into ours_ from clinic_finance.month_end_lines(au.party, au.from_month, (au.to_month + interval '1 month' - interval '1 day')::date) l;
      if ours_ <> au.ours then raise exception 'رقمنا اتغيّر من وقت الطلب (% بدل %) — ارفض واعمل طلب جديد', ours_, au.ours; end if;
      e1 := null; e2 := null;
      if au.ours > 0 then
        e1 := clinic_finance.post('platform_audit', au.id, 'استحقاق ' || pt.name || ' — ' || to_char(au.from_month, 'YYYY-MM') ||
          case when au.to_month > au.from_month then ' / ' || to_char(au.to_month, 'YYYY-MM') else '' end, null, '5233', '2112', au.ours);
      end if;
      if au.agreed > au.ours then
        e2 := clinic_finance.post('platform_audit_extra', au.id, 'زيادة متفق عليها — ' || pt.name || ' — ' || au.theirs_ref, null, '5233', '2112', au.agreed - au.ours);
      elsif au.agreed < au.ours then
        e2 := clinic_finance.post('platform_audit_deduction', au.id, 'خصم مراجعة ' || pt.name || ' — ' || au.reason, null, '2112', au.dest_account, au.ours - au.agreed);
      end if;
      update clinic_finance.platform_audits set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''),
        entry_ids = array_remove(array[e1, e2], null) where id = au.id returning * into au;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'platform_audit_review', au.id, jsonb_build_object('ok', ok, 'entries', au.entry_ids));
    return to_jsonb(au);

  elsif p_action = 'settle_request' then
    perform clinic_finance.lock_day();
    if not (reqr or clinic_finance.platform_custody_own_shift(nullif(p->>'shift_id', '')::uuid)) then raise exception 'طلب السداد للمحاسب أو المدير المالي' using errcode = '42501'; end if;
    select * into pt from clinic_finance.month_end_parties where key = p->>'party';
    begin amt := (p->>'amount')::numeric; tok := (p->>'token')::uuid;
      m := date_trunc('month', coalesce((p->>'month')::date, (now() at time zone 'Africa/Cairo')::date))::date;
    exception when others then raise exception 'راجع المبلغ'; end;
    if amt is null or amt <= 0 or amt <> round(amt, 2) then raise exception 'المبلغ غير صالح'; end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank', 'wallet') then raise exception 'اختار طريقة السداد'; end if;
    select * into st from clinic_finance.month_end_settlements where created_by = me and token = tok;
    if found then return to_jsonb(st); end if;
    perform 1 from clinic_finance.month_end_parties where key = pt.key for update;
    select greatest(b.balance - b.pending, 0) into left_ from clinic_finance.platform_balances() b where b.party = pt.key;
    if amt > coalesce(left_, 0) then raise exception 'المبلغ أكبر من المستحق المعتمد للمنصة (%) — راجع الفترة الأول', coalesce(left_, 0); end if;
    sh := null;
    if p->>'method' = 'cash' then
      if nullif(p->>'shift_id', '') is not null then
        if not (clinic_finance.intermediate_own_shift((p->>'shift_id')::uuid) or clinic_finance.platform_custody_own_shift((p->>'shift_id')::uuid)) then raise exception 'السداد النقدي يا من الخزينة الرئيسية يا من خزينتك الوسيطة المفتوحة'; end if;
        sh := (p->>'shift_id')::uuid;
      else
      select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
      end if;
      if sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    end if;
    insert into clinic_finance.month_end_settlements(party, month, amount, method, shift_id, reference, note, created_by, token)
      values (pt.key, m, amt, p->>'method', sh, btrim(coalesce(p->>'reference', '')), nullif(btrim(coalesce(p->>'note', '')), ''), me, tok) returning * into st;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_settle_request', st.id, jsonb_build_object('party', st.party, 'amount', st.amount, 'month', m));
    return to_jsonb(st);

  elsif p_action = 'settle_review' then
    perform clinic_finance.lock_day();
    if not mgr then raise exception 'اعتماد السداد للمدير المالي أو المدير العام أو السوبر أدمن' using errcode = '42501'; end if;
    select * into st from clinic_finance.month_end_settlements where id = st.id for update;
    if st.status <> 'pending' then raise exception 'الطلب اتراجع قبل كده'; end if;
    if st.created_by = me then raise exception 'مينفعش تعتمد طلب انت عامله' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.month_end_settlements set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = st.id returning * into st;
    else
      select * into pt from clinic_finance.month_end_parties where key = st.party;
      if st.amount > (select b.balance from clinic_finance.platform_balances() b where b.party = st.party) then raise exception 'المبلغ أكبر من المستحق المعتمد للمنصة'; end if;
      cashacct := case st.method when 'cash' then '1111' when 'bank' then '1112' else '1115' end;
      if st.method = 'cash' and not exists (select 1 from clinic_finance.shifts where id = st.shift_id and status = 'open' and ended_at is null) then raise exception 'وردية الخزينة الرئيسية اتقفلت — اعمل طلب جديد'; end if;
      e1 := clinic_finance.post('month_end_settlement', st.id, 'سداد ' || pt.name || ' — ' || st.reference, case when st.method = 'cash' then st.shift_id end, '2112', cashacct, st.amount);
      update clinic_finance.month_end_settlements set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''), entry_id = e1 where id = st.id returning * into st;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_settle_review', st.id, jsonb_build_object('ok', ok, 'entry', st.entry_id));
    return to_jsonb(st);
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_partner(p_action text, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); see boolean; req boolean; mgr boolean; pr clinic_finance.partners%rowtype; mv clinic_finance.partner_moves%rowtype;
  amt numeric; tok uuid; sh uuid; e uuid; cashacct text; v_code text; ok boolean;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  mgr := public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  req := public.has_role('financial_manager') or public.has_role('accountant');
  see := mgr or req;
  if not see then raise exception 'حساب الشريك للحسابات والإدارة' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
   where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;

  if p_action = 'status' then
    return jsonb_build_object('can_request', req, 'can_review', mgr, 'can_add', public.has_role('super_admin'), 'main_shift', sh,
      'main_cash', case when sh is not null then clinic_finance.cash_limit(sh) end,
      'partners', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'account', x.account, 'active', x.active,
          'balance', clinic_finance.partner_balance(x.account),
          'pending', (select count(*) from clinic_finance.partner_moves m where m.partner_id = x.id and m.status = 'pending')) order by x.created_at), '[]'::jsonb) from clinic_finance.partners x),
      'pending', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'partner', x.name, 'kind', m.kind, 'amount', m.amount, 'method', m.method, 'reason', m.reason, 'reference', m.reference,
          'at', m.created_at, 'by', (select name from public.admins where id = m.created_by), 'mine', m.created_by = me) order by m.created_at), '[]'::jsonb)
        from clinic_finance.partner_moves m join clinic_finance.partners x on x.id = m.partner_id where m.status = 'pending'));

  elsif p_action = 'statement' then
    select * into pr from clinic_finance.partners where id = (p->>'partner_id')::uuid;
    if not found then raise exception 'الشريك مش موجود'; end if;
    return jsonb_build_object('partner', pr.name, 'balance', clinic_finance.partner_balance(pr.account), 'lines', (select coalesce(jsonb_agg(jsonb_build_object(
        'at', z.at, 'description', z.description, 'in', z.cr, 'out', z.dr, 'balance', z.run) order by z.at, z.id), '[]'::jsonb) from (
      select e.created_at at, e.id, e.description, l.credit cr, l.debit dr, sum(l.credit - l.debit) over (order by e.created_at, e.id) run
      from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = pr.account) z),
      'moves', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'amount', m.amount, 'method', m.method, 'reason', m.reason, 'status', m.status,
          'at', m.created_at, 'by', (select name from public.admins where id = m.created_by), 'reviewed_by', (select name from public.admins where id = m.reviewed_by), 'review_note', m.review_note) order by m.created_at desc), '[]'::jsonb)
        from (select * from clinic_finance.partner_moves where partner_id = pr.id order by created_at desc limit 100) m));

  elsif p_action = 'request' then
    perform clinic_finance.lock_day();
    if not req then raise exception 'الطلب للمدير المالي أو المحاسب' using errcode = '42501'; end if;
    select * into pr from clinic_finance.partners where id = (p->>'partner_id')::uuid and active;
    if not found then raise exception 'اختار الشريك'; end if;
    begin amt := (p->>'amount')::numeric; tok := (p->>'token')::uuid; exception when others then raise exception 'راجع المبلغ'; end;
    if amt is null or amt <= 0 or amt <> round(amt, 2) then raise exception 'المبلغ غير صالح'; end if;
    if coalesce(p->>'kind', '') not in ('deposit', 'withdrawal') then raise exception 'اختار نوع الحركة'; end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank') then raise exception 'اختار كاش أو بنك'; end if;
    if p->>'method' = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    select * into mv from clinic_finance.partner_moves where created_by = me and token = tok;
    if found then return to_jsonb(mv); end if;
    insert into clinic_finance.partner_moves(partner_id, kind, amount, method, shift_id, reason, reference, created_by, token)
      values (pr.id, p->>'kind', amt, p->>'method', case when p->>'method' = 'cash' then sh end, btrim(coalesce(p->>'reason', '')), nullif(btrim(coalesce(p->>'reference', '')), ''), me, tok) returning * into mv;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'partner_move_request', mv.id, jsonb_build_object('partner', pr.name, 'kind', mv.kind, 'amount', amt));
    return to_jsonb(mv);

  elsif p_action = 'review' then
    perform clinic_finance.lock_day();
    if not mgr then raise exception 'الاعتماد للمدير المالي أو المدير العام أو السوبر أدمن' using errcode = '42501'; end if;
    select * into mv from clinic_finance.partner_moves where id = (p->>'id')::uuid for update;
    if not found or mv.status <> 'pending' then raise exception 'الطلب اتراجع قبل كده'; end if;
    if mv.created_by = me then raise exception 'مينفعش تعتمد طلب انت عامله' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.partner_moves set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = mv.id returning * into mv;
    else
      select * into pr from clinic_finance.partners where id = mv.partner_id;
      cashacct := case mv.method when 'cash' then '1111' else '1112' end;
      if mv.method = 'cash' and not exists (select 1 from clinic_finance.shifts where id = mv.shift_id and status = 'open' and ended_at is null) then raise exception 'وردية الخزينة الرئيسية اتقفلت — اعمل طلب جديد'; end if;
      if mv.kind = 'deposit' then
        e := clinic_finance.post('partner_move', mv.id, 'توريد من الشريك ' || pr.name || ' — ' || mv.reason, case when mv.method = 'cash' then mv.shift_id end, cashacct, pr.account, mv.amount);
      else
        e := clinic_finance.post('partner_move', mv.id, 'صرف للشريك ' || pr.name || ' — ' || mv.reason, case when mv.method = 'cash' then mv.shift_id end, pr.account, cashacct, mv.amount);
      end if;
      update clinic_finance.partner_moves set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''), entry_id = e where id = mv.id returning * into mv;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'partner_move_review', mv.id, jsonb_build_object('ok', ok, 'entry', mv.entry_id));
    return to_jsonb(mv);

  elsif p_action = 'add_partner' then
    if not public.has_role('super_admin') then raise exception 'إضافة شريك للسوبر أدمن' using errcode = '42501'; end if;
    if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم الشريك'; end if;
    if exists (select 1 from clinic_finance.partners where name = btrim(p->>'name')) then raise exception 'الشريك ده موجود'; end if;
    select '33' || lpad((coalesce(max(substr(x.account, 3)::int), 10) + 1)::text, 2, '0') into v_code from clinic_finance.partners x where x.account ~ '^33[0-9]{2}$';
    if v_code is null or v_code > '3399' or exists (select 1 from clinic_finance.accounts a where a.code = v_code) then raise exception 'مفيش رقم حساب متاح'; end if;
    insert into clinic_finance.accounts(code, name, kind) values (v_code, 'جاري الشريك — ' || btrim(p->>'name'), 'equity');
    insert into clinic_finance.account_config(code, is_system) values (v_code, true) on conflict (code) do nothing;
    insert into clinic_finance.partners(name, account, created_by) values (btrim(p->>'name'), v_code, me) returning * into pr;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'partner_added', pr.id, jsonb_build_object('name', pr.name, 'account', v_code));
    return to_jsonb(pr);
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_drawer_float(p_action text, p jsonb DEFAULT '{}'::jsonb, p_token uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id(); f clinic_finance.drawer_floats%rowtype; m clinic_finance.float_moves%rowtype; sh uuid; it jsonb;
  amt numeric; why text; ev text; bal numeric; v uuid; e uuid; cnt numeric; k text; n numeric; src uuid; acc text; fr date; tt date;
  reviewer boolean; approver boolean; viewer boolean;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  select * into f from clinic_finance.drawer_floats where active order by created_at limit 1;
  if not found then raise exception 'مفيش عهدة درج متسجلة'; end if;
  reviewer := clinic_finance.allowed('review'); approver := clinic_finance.float_refill_approver(); viewer := clinic_finance.allowed('view');
  sh := clinic_finance.float_my_shift();

  if p_action = 'status' then
    if sh is null and not viewer then raise exception 'افتح ورديتك الأول' using errcode = '42501'; end if;
    bal := clinic_finance.float_balance(f.id);
    return jsonb_build_object('float', jsonb_build_object('id', f.id, 'name', f.name, 'target', f.target, 'max', f.per_spend_max,
        'holder_id', f.holder_id, 'holder_name', (select name from public.admins where id = f.holder_id)),
      'balance', bal, 'spent', greatest(f.target - bal, 0),
      'pending_refill', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'refill' and x.status = 'pending' limit 1),
      'shift', case when sh is null then null else (select jsonb_build_object('shift_id', s.id, 'register', r.name, 'cash', clinic_finance.shift_cash(s.id),
          'allowance', r.shift_expense_allowance, 'max', r.shift_expense_max, 'spent', clinic_finance.shift_expense_spent(s.id))
        from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = sh) end,
      'items', clinic_finance.shift_expense_items(),
      'incoming', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'count' and x.status = 'pending' and x.receiver_id = me limit 1),
      'outgoing', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'count' and x.status = 'pending' and x.created_by = me limit 1),
      'receivers', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]'::jsonb) from public.admins a
          where a.active and a.id <> me and exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
            where s.cashier_id = a.id and r.treasury_kind = 'collection' and s.opened_at > now() - interval '45 days')),
      'moves', (select coalesce(jsonb_agg(clinic_finance.float_row(x) order by x.created_at desc), '[]'::jsonb)
          from (select * from clinic_finance.float_moves where float_id = f.id order by created_at desc limit 8) x),
      'can_spend', sh is not null, 'can_count', (sh is not null and (f.holder_id is null or f.holder_id = me)) or reviewer,
      'can_request_refill', sh is not null or viewer);

  elsif p_action = 'spend' then
    perform clinic_finance.lock_day();
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
    if found then return jsonb_build_object('id', m.id, 'amount', m.amount, 'duplicate', true); end if;
    if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;
    perform 1 from clinic_finance.drawer_floats where id = f.id for update;
    select x into it from jsonb_array_elements(clinic_finance.shift_expense_items()) x where x->>'key' = p->>'item';
    if it is null then raise exception 'اختار البند'; end if;
    amt := round(coalesce(nullif(p->>'amount', '')::numeric, 0), 2); why := btrim(coalesce(p->>'reason', ''));
    if amt <= 0 then raise exception 'اكتب المبلغ'; end if;
    if length(why) < 3 then raise exception 'اكتب السبب / التفاصيل'; end if;
    if amt > f.per_spend_max then raise exception 'المبلغ أكبر من حد الصرف من العهدة (% جنيه) — اطلبه من الحسابات', f.per_spend_max using hint = 'over_max'; end if;
    -- owner: the float pays only when the shift's own cash cannot
    if clinic_finance.shift_cash(sh) >= amt then raise exception 'كاش ورديتك يكفي — اصرف من «مصروفات الوردية»' using hint = 'use_shift'; end if;
    bal := clinic_finance.float_balance(f.id);
    if amt > bal then raise exception 'الباقي في العهدة (% جنيه) أقل من المبلغ — اطلب تعويض', bal using hint = 'over_float'; end if;
    ev := btrim(coalesce(p->>'receipt_path', ''));
    if coalesce((it->>'no_receipt')::boolean, false) then
      if ev <> '' then raise exception 'البند ده من غير إيصال — شيل الصورة'; end if;
      if length(why) < 5 then raise exception 'اكتب سبب الإكرامية بالتفصيل (لمين وليه)'; end if;
      ev := null;
    elsif ev = '' or split_part(ev, '/', 1) <> auth.uid()::text
       or not exists (select 1 from storage.objects o where o.bucket_id = 'shift-expense-receipts' and o.name = ev) then
      raise exception 'صوّر الإيصال وارفعه الأول';
    end if;
    insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)
      values (f.id, 'spend', amt, it->>'key', it->>'label', it->>'account', left(why, 500), ev, sh, 'posted', 'pending', me, p_token) returning id into v;
    e := clinic_finance.post('float_spend', v, 'صرف من عهدة الدرج — ' || (it->>'label'), null, it->>'account', f.account_code, amt);
    update clinic_finance.float_moves set entry_id = e where id = v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_spend', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'shift', sh));
    return jsonb_build_object('id', v, 'amount', amt, 'balance', bal - amt);

  elsif p_action = 'review' then
    if not reviewer then raise exception 'مراجعة مصروفات العهدة للمدير المالي' using errcode = '42501'; end if;
    select * into m from clinic_finance.float_moves where id = nullif(p->>'id', '')::uuid and kind = 'spend' for update;
    if not found then raise exception 'المصروف مش موجود'; end if;
    if m.created_by = me then raise exception 'مينفعش تراجع مصروف إنت اللي صرفته'; end if;
    if m.post_review <> 'pending' then raise exception 'المصروف اتراجع قبل كده'; end if;
    why := btrim(coalesce(p->>'note', ''));
    if coalesce(p->>'decision', '') not in ('ok', 'rejected') then raise exception 'اختار القرار'; end if;
    if p->>'decision' = 'rejected' and length(why) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_finance.float_moves set post_review = p->>'decision', reviewed_by = me, reviewed_at = now(), review_note = nullif(why, '') where id = m.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_spend_review', m.id, jsonb_build_object('decision', p->>'decision'));
    return jsonb_build_object('id', m.id, 'post_review', p->>'decision');

  elsif p_action = 'refill_request' then
    perform clinic_finance.lock_day();
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
    if found then return jsonb_build_object('id', m.id, 'amount', m.amount, 'duplicate', true); end if;
    if sh is null and not viewer then raise exception 'طلب التعويض للريسبشن والحسابات' using errcode = '42501'; end if;
    perform 1 from clinic_finance.drawer_floats where id = f.id for update;
    if exists (select 1 from clinic_finance.float_moves where float_id = f.id and kind = 'refill' and status = 'pending') then raise exception 'فيه طلب تعويض مستني الاعتماد'; end if;
    amt := f.target - clinic_finance.float_balance(f.id);
    if amt <= 0 then raise exception 'العهدة كاملة — مفيش تعويض'; end if;
    k := coalesce(p->>'source', '');
    if k = 'shift' then
      src := coalesce(nullif(p->>'shift_id', '')::uuid, sh);
      if not exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                      where s.id = src and s.status = 'open' and s.ended_at is null and r.treasury_kind = 'collection' and not coalesce(s.is_main, false)) then
        raise exception 'اختار وردية تحصيل مفتوحة'; end if;
      if clinic_finance.shift_cash(src) < amt then raise exception 'كاش الوردية (% جنيه) أقل من مبلغ التعويض', clinic_finance.shift_cash(src); end if;
    elsif k = 'main' then
      select s.id into src from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
       where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
      if src is null then raise exception 'مفيش وردية مفتوحة على الخزينة الرئيسية'; end if;
    elsif k = 'account' then
      acc := coalesce(p->>'account', '');
      if acc not in ('1112', '1115') and not exists (select 1 from clinic_finance.partners pp where pp.account = acc and pp.active) then
        raise exception 'اختار الحساب (البنك / المحافظ / جاري شريك)'; end if;
    else raise exception 'اختار مصدر التعويض';
    end if;
    insert into clinic_finance.float_moves(float_id, kind, amount, reason, status, source, source_shift_id, credit_account, receipt_path, created_by, token)
      values (f.id, 'refill', amt, left(btrim(coalesce(p->>'note', '')), 500), 'pending', k, src, acc, nullif(btrim(coalesce(p->>'proof_path', '')), ''), me, p_token)
      returning id into v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_refill_request', v, jsonb_build_object('amount', amt, 'source', k));
    return jsonb_build_object('id', v, 'amount', amt);

  elsif p_action = 'refill_decide' then
    if not approver then raise exception 'اعتماد تعويض العهدة للمدير المالي والمحاسب' using errcode = '42501'; end if;
    select * into m from clinic_finance.float_moves where id = nullif(p->>'id', '')::uuid and kind = 'refill' for update;
    if not found then raise exception 'طلب التعويض مش موجود'; end if;
    if m.created_by = me then raise exception 'مينفعش تعتمد طلب إنت اللي عملته'; end if;
    if m.status <> 'pending' then raise exception 'الطلب اتقرر قبل كده'; end if;
    why := btrim(coalesce(p->>'note', ''));
    if coalesce((p->>'approve')::boolean, false) then
      perform clinic_finance.lock_day();
      if m.amount <> f.target - clinic_finance.float_balance(f.id) then raise exception 'رصيد العهدة اتغيّر من وقت الطلب — اعمل طلب جديد'; end if;
      update clinic_finance.float_moves set decided_by = me where id = m.id;
      if m.source in ('shift', 'main') then
        e := clinic_finance.post('float_refill', m.id, 'تعويض عهدة الدرج', m.source_shift_id, f.account_code, '1111', m.amount);
      else
        e := clinic_finance.post('float_refill', m.id, 'تعويض عهدة الدرج', null, f.account_code, m.credit_account, m.amount);
      end if;
      update clinic_finance.float_moves set status = 'approved', decided_at = now(), decision_note = nullif(why, ''), entry_id = e where id = m.id;
    else
      if length(why) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.float_moves set status = 'rejected', decided_by = me, decided_at = now(), decision_note = why where id = m.id;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_refill_decide', m.id, jsonb_build_object('approve', coalesce((p->>'approve')::boolean, false)));
    return jsonb_build_object('id', m.id, 'status', case when coalesce((p->>'approve')::boolean, false) then 'approved' else 'rejected' end);

  elsif p_action = 'count' then
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
    if found then return jsonb_build_object('id', m.id, 'duplicate', true); end if;
    if not ((sh is not null and (f.holder_id is null or f.holder_id = me)) or reviewer) then raise exception 'تسليم العهدة لماسكها أو للمدير المالي' using errcode = '42501'; end if;
    if exists (select 1 from clinic_finance.float_moves where float_id = f.id and kind = 'count' and status = 'pending') then raise exception 'فيه تسليم عهدة مستني التأكيد'; end if;
    if jsonb_typeof(p->'counts') <> 'object' then raise exception 'عدّ الفلوس بالفئات'; end if;
    cnt := 0;
    for k, n in select key, coalesce(nullif(value, '')::numeric, 0) from jsonb_each_text(p->'counts') loop
      if k not in ('200', '100', '50', '20', '10', '5', '1', '0.5', '0.25') or n < 0 or n <> trunc(n) then raise exception 'الفئات مش مظبوطة'; end if;
      cnt := cnt + k::numeric * n;
    end loop;
    src := nullif(p->>'receiver_id', '')::uuid;
    if src is null or src = me or not exists (select 1 from public.admins where id = src and active) then raise exception 'اختار اللي هيستلم العهدة'; end if;
    bal := clinic_finance.float_balance(f.id);
    insert into clinic_finance.float_moves(float_id, kind, amount, reason, shift_id, status, counts, expected, receiver_id, created_by, token)
      values (f.id, 'count', cnt, left(btrim(coalesce(p->>'note', '')), 500), sh, 'pending', p->'counts', bal, src, me, p_token) returning id into v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_count', v, jsonb_build_object('counted', cnt, 'expected', bal, 'receiver', src));
    return jsonb_build_object('id', v, 'counted', cnt, 'expected', bal, 'difference', cnt - bal);

  elsif p_action in ('receive', 'refuse') then
    select * into m from clinic_finance.float_moves where id = nullif(p->>'id', '')::uuid and kind = 'count' for update;
    if not found or m.receiver_id <> me then raise exception 'التسليم ده مش ليك'; end if;
    if m.status <> 'pending' then raise exception 'التسليم اتقرر قبل كده'; end if;
    why := btrim(coalesce(p->>'note', ''));
    if p_action = 'refuse' and length(why) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_finance.float_moves set status = case when p_action = 'receive' then 'received' else 'refused' end, decided_by = me, decided_at = now(),
      decision_note = nullif(why, '') where id = m.id;
    if p_action = 'receive' then update clinic_finance.drawer_floats set holder_id = me, updated_at = now() where id = f.id; end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_' || p_action, m.id, '{}'::jsonb);
    return jsonb_build_object('id', m.id, 'status', case when p_action = 'receive' then 'received' else 'refused' end);

  elsif p_action = 'finance' then
    if not viewer then raise exception 'تقرير العهدة للحسابات' using errcode = '42501'; end if;
    fr := coalesce(nullif(p->>'from', '')::date, ((now() at time zone 'Africa/Cairo')::date - 30));
    tt := coalesce(nullif(p->>'to', '')::date, (now() at time zone 'Africa/Cairo')::date);
    if tt < fr or tt - fr > 400 then raise exception 'اختر فترة حتى سنة'; end if;
    bal := clinic_finance.float_balance(f.id);
    return jsonb_build_object('float', jsonb_build_object('id', f.id, 'name', f.name, 'target', f.target, 'max', f.per_spend_max,
        'holder_name', (select name from public.admins where id = f.holder_id)),
      'balance', bal, 'spent', greatest(f.target - bal, 0), 'from', fr, 'to', tt, 'me', me,
      'can_review', reviewer, 'can_approve', approver, 'can_setup', public.has_role('super_admin'),
      'last_count', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'count' order by x.created_at desc limit 1),
      'moves', (select coalesce(jsonb_agg(clinic_finance.float_row(x) order by x.created_at desc), '[]'::jsonb) from clinic_finance.float_moves x
          where x.float_id = f.id and ((x.created_at at time zone 'Africa/Cairo')::date between fr and tt
            or (x.kind = 'spend' and x.post_review = 'pending') or (x.status = 'pending'))),
      'shifts', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'register', r.name, 'cashier', a.name, 'cash', clinic_finance.shift_cash(s.id)) order by r.name), '[]'::jsonb)
          from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
          where s.status = 'open' and s.ended_at is null and r.treasury_kind = 'collection' and not coalesce(s.is_main, false)),
      'accounts', (select jsonb_agg(x) from (select '1112' code, 'البنك' name union all select '1115', 'المحافظ الإلكترونية'
          union all select pp.account, 'جاري الشريك — ' || pp.name from clinic_finance.partners pp where pp.active) x));

  elsif p_action = 'setup' then
    if not public.has_role('super_admin') then raise exception 'إعداد العهدة للمالك بس' using errcode = '42501'; end if;
    amt := round(coalesce(nullif(p->>'target', '')::numeric, f.target), 2); n := round(coalesce(nullif(p->>'max', '')::numeric, f.per_spend_max), 2);
    if amt <= 0 or amt > 100000 or n <= 0 or n > amt then raise exception 'المبلغ والحد مش مظبوطين'; end if;
    update clinic_finance.drawer_floats set target = amt, per_spend_max = n, name = coalesce(nullif(btrim(p->>'name'), ''), name), updated_by = me, updated_at = now() where id = f.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_setup', f.id, jsonb_build_object('target', amt, 'max', n));
    return jsonb_build_object('target', amt, 'max', n);
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_expenses_claims(p_action text, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); st clinic_finance.ec_settings%rowtype; b clinic_finance.ec_post_batches%rowtype; mv clinic_finance.partner_moves%rowtype;
  cp clinic_finance.ec_claim_payments%rowtype; tok uuid; amt numeric; ids uuid[]; tot numeric; ctot numeric; ptot numeric; r record; e uuid; bal numeric;
  pend numeric; unwritten numeric; fbal numeric; xbal numeric; aud jsonb; cl record; ours_ numeric; n int; au clinic_finance.platform_audits%rowtype; zs clinic_finance.month_end_settlements%rowtype;
  sh uuid; pid uuid; ok boolean; pname text; res jsonb;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_finance.ec_can() then raise exception 'مصروفات ومطالبات للمالك والمدير المالي والسوبر أدمن بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  select * into st from clinic_finance.ec_settings where id;
  select s.id into sh from clinic_finance.shifts s join clinic_finance.registers rg on rg.id = s.register_id
   where rg.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;

  if p_action = 'overview' then
    -- the file's balance = what the centre owes م. محمد (charges − payments, the 4650 charges cancel with their -C mirror)
    select z.file + z.extra, z.file, z.extra into bal, fbal, xbal from clinic_finance.ec_partner_file_balance() z;
    select coalesce(sum(m.amount), 0) into unwritten from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id
      where m.status = 'approved' and not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done');
    select coalesce(sum(m.amount), 0) into pend from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id where m.status = 'pending';
    return jsonb_build_object(
      'me', me, 'can_request', true, 'can_review', true, 'main_shift', sh is not null,
      'settings', jsonb_build_object('posting_from', st.posting_from, 'center_card', st.center_card_last4, 'center_account', st.center_card_account,
        'center_account_name', (select name from clinic_finance.accounts where code = st.center_card_account),
        'partner_account', st.partner_account, 'last_sync_at', st.last_sync_at, 'last_sync_ok', st.last_sync_ok, 'last_sync_error', st.last_sync_error,
        'last_sync_counts', st.last_sync_counts, 'sheet_write_ok_at', st.sheet_write_ok_at, 'can_edit', public.has_role('super_admin'),
        'file_closing', st.file_closing, 'file_closing_month', st.file_closing_month),
      'partner', jsonb_build_object('file_balance', fbal, 'extra', xbal, 'unwritten', unwritten, 'balance', bal - unwritten, 'pending', pend,
        'ledger_balance', clinic_finance.partner_balance(st.partner_account),
        'opening_before', (select coalesce(sum(case when kind = 'charge' then amount else -amount end), 0) from clinic_finance.ec_movements()
                           where duplicate_of is null and coalesce(day, (month || '-01')::date) < st.posting_from),
        'last_payment', (select jsonb_build_object('day', day, 'amount', amount) from clinic_finance.ec_movements()
                         where class in ('payment', 'dashboard_payment') and duplicate_of is null order by day desc nulls last limit 1)),
      'center', (select jsonb_build_object('month', coalesce(sum(amount) filter (where month = to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM')), 0),
                   'all', coalesce(sum(amount), 0), 'first_day', min(day)) from clinic_finance.ec_movements() where class = 'center_card' and duplicate_of is null),
      'statement', (select coalesce(jsonb_agg(jsonb_build_object('month', y.month, 'fb', y.fb, 'other', y.other, 'paid', y.paid, 'balance', y.run)
                      order by y.month), '[]'::jsonb) from (select z.*, sum(z.fb + z.other - z.paid) over (order by z.month) run from (
                     select month, coalesce(sum(amount) filter (where class = 'partner_card' and tab = 'tx'), 0) fb,
                            coalesce(sum(amount) filter (where class = 'partner_card' and tab = 'oe'), 0) other,
                            coalesce(sum(amount) filter (where class in ('payment', 'dashboard_payment')), 0) paid
                     from clinic_finance.ec_movements() where duplicate_of is null and class <> 'center_offset' and class <> 'center_card' group by month) z) y),
      'movements', (select coalesce(jsonb_agg(to_jsonb(m) - 'match_key' order by m.day desc nulls last, m.time_text desc nulls last), '[]'::jsonb) from (
                      select * from clinic_finance.ec_movements() where class <> 'center_offset' order by day desc nulls last limit 1500) m),
      'post', jsonb_build_object(
        'eligible', (select count(*) from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and not m.posted and not m.pending_batch
                       and m.duplicate_of is null and m.day >= st.posting_from and m.debit_account is not null and m.amount > 0),
        'eligible_total', (select coalesce(sum(m.amount), 0) from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and not m.posted and not m.pending_batch
                       and m.duplicate_of is null and m.day >= st.posting_from and m.debit_account is not null and m.amount > 0),
        'unclassified', (select count(*) from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and m.debit_account is null and not m.posted),
        'changed', (select count(*) from clinic_finance.ec_movements() m where m.changed),
        'posted_missing', (select count(*) from clinic_finance.ec_row_posts rp join clinic_finance.ec_source_rows s on s.id = rp.row_id where s.missing_since is not null),
        'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'total', x.total, 'rows', cardinality(x.row_ids), 'center_total', x.center_total,
                      'partner_total', x.partner_total, 'at', x.created_at, 'by', (select name from public.admins where id = x.created_by), 'mine', x.created_by = me)
                      order by x.created_at), '[]'::jsonb) from clinic_finance.ec_post_batches x where x.status = 'pending')),
      'partner_moves', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'amount', m.amount, 'method', m.method, 'reference', m.reference, 'reason', m.reason,
                          'status', m.status, 'at', m.created_at, 'by', (select name from public.admins where id = m.created_by), 'mine', m.created_by = me,
                          'written', exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done'))
                          order by m.created_at desc), '[]'::jsonb)
                        from (select m.* from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id order by m.created_at desc limit 50) m),
      'claims', (select coalesce(jsonb_agg(to_jsonb(c) order by c.due_date nulls last, c.claim_no), '[]'::jsonb) from clinic_finance.ec_claims() c),
      'claim_payments', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'claim_id', z.claim_row_id, 'party', z.party, 'claim_no', z.claim_no, 'amount', z.amount,
                          'method', z.method, 'reference', z.reference, 'status', z.status, 'at', z.created_at, 'by', (select name from public.admins where id = z.created_by),
                          'mine', z.created_by = me, 'summary', z.summary,
                          'written', exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'claim_paid' and o.ref_id = z.id and o.status = 'done'))
                          order by z.created_at desc), '[]'::jsonb) from (select * from clinic_finance.ec_claim_payments order by created_at desc limit 50) z),
      'accounts', (select coalesce(jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name) order by a.code), '[]'::jsonb)
                   from clinic_finance.accounts a where clinic_finance.ec_expense_ok(a.code)),
      'vendor_accounts', (select coalesce(jsonb_agg(jsonb_build_object('pattern', v.pattern, 'account', v.account, 'name', a.name) order by v.pattern), '[]'::jsonb)
                          from clinic_finance.ec_vendor_accounts v join clinic_finance.accounts a on a.code = v.account),
      'outbox_pending', (select count(*) from clinic_finance.ec_sheet_outbox where status = 'pending'));

  elsif p_action = 'classify' then
    -- «محتاج تصنيف»: choose the expense account for a vendor; kept for the next rows of the same vendor
    if length(clinic_finance.ec_norm(p->>'vendor')) < 2 then raise exception 'اكتب اسم الجهة'; end if;
    if not clinic_finance.ec_expense_ok(p->>'account') then raise exception 'اختار حساب مصروف (%)', coalesce(p->>'account', ''); end if;
    insert into clinic_finance.ec_vendor_accounts(pattern, account, created_by) values (left(clinic_finance.ec_norm(p->>'vendor'), 60), p->>'account', me)
      on conflict (pattern) do update set account = excluded.account, created_by = me, created_at = now();
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_classify', me, jsonb_build_object('vendor', p->>'vendor', 'account', p->>'account'));
    return jsonb_build_object('ok', true);

  elsif p_action = 'post_request' then
    perform clinic_finance.lock_day();
    begin tok := (p->>'token')::uuid; exception when others then tok := null; end;
    if tok is null then raise exception 'حاول تاني'; end if;
    select * into b from clinic_finance.ec_post_batches where created_by = me and token = tok;
    if found then return to_jsonb(b); end if;
    perform 1 from clinic_finance.ec_settings where id for update;
    select array_agg(m.id order by m.day, m.id), sum(m.amount), coalesce(sum(m.amount) filter (where m.class = 'center_card'), 0), coalesce(sum(m.amount) filter (where m.class = 'partner_card'), 0)
      into ids, tot, ctot, ptot
      from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and not m.posted and not m.pending_batch
       and m.duplicate_of is null and m.day >= st.posting_from and m.debit_account is not null and m.amount > 0;
    if ids is null then raise exception 'مفيش سحوبات جديدة تترحّل'; end if;
    insert into clinic_finance.ec_post_batches(row_ids, total, center_total, partner_total, created_by, token) values (ids, tot, ctot, ptot, me, tok) returning * into b;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_post_request', b.id, jsonb_build_object('rows', cardinality(ids), 'total', tot));
    return to_jsonb(b);

  elsif p_action = 'post_review' then
    perform clinic_finance.lock_day();
    select * into b from clinic_finance.ec_post_batches where id = nullif(p->>'id', '')::uuid for update;
    if not found or b.status <> 'pending' then raise exception 'الدفعة اتراجعت قبل كده'; end if;
    if b.created_by = me then raise exception 'مينفعش تعتمد دفعة انت عاملها' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.ec_post_batches set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = b.id returning * into b;
    else
      n := 0;
      for r in select m.*, s.payload_hash from clinic_finance.ec_movements() m join clinic_finance.ec_source_rows s on s.id = m.id where m.id = any(b.row_ids) order by m.day, m.id loop
        if r.posted then raise exception 'سطر في الدفعة اترحّل قبل كده — ارفضها واعمل دفعة جديدة'; end if;
        if r.debit_account is null or r.credit_account is null or r.class not in ('center_card', 'partner_card') or r.duplicate_of is not null
          then raise exception 'سطر % اتغيّر في الفايل — ارفض الدفعة واعمل واحدة جديدة', coalesce(r.day::text, r.month); end if;
        e := clinic_finance.post('ec_card_charge', r.id,
          (case when r.class = 'center_card' then 'سحبة بطاقة المركز ' else 'سحبة بطاقة م. محمد ' end) || coalesce(nullif(r.card_last4, ''), '') || ' — ' ||
          coalesce(nullif(r.vendor, ''), 'Facebook') || ' — ' || coalesce(r.day::text, r.month) || coalesce(' — ' || nullif(r.op_code, ''), ''),
          null, r.debit_account, r.credit_account, r.amount);
        insert into clinic_finance.ec_row_posts(row_id, batch_id, entry_id, debit_account, credit_account, amount, posted_hash)
          values (r.id, b.id, e, r.debit_account, r.credit_account, r.amount, r.payload_hash);
        n := n + 1;
      end loop;
      if n <> cardinality(b.row_ids) then raise exception 'سطور من الدفعة اختفت من الفايل — ارفضها واعمل دفعة جديدة'; end if;
      update clinic_finance.ec_post_batches set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), '') where id = b.id returning * into b;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_post_review', b.id, jsonb_build_object('ok', ok, 'rows', cardinality(b.row_ids)));
    return to_jsonb(b);

  elsif p_action = 'pay_partner' then
    -- «سدّد لمحمد»: a «صرف للشريك» request in the existing partner account; approved by another person (pay_partner_review)
    perform clinic_finance.lock_day();
    begin amt := (p->>'amount')::numeric; tok := (p->>'token')::uuid; exception when others then raise exception 'راجع المبلغ'; end;
    if amt is null or amt <= 0 or amt <> round(amt, 2) or tok is null then raise exception 'المبلغ غير صالح'; end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank') then raise exception 'اختار كاش أو تحويل بنكي'; end if;
    if p->>'method' = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    if length(btrim(coalesce(p->>'reference', ''))) < 2 and p->>'method' = 'bank' then raise exception 'اكتب رقم التحويل'; end if;
    select * into mv from clinic_finance.partner_moves where created_by = me and token = tok;
    if found then return to_jsonb(mv); end if;
    select id into pid from clinic_finance.partners where account = st.partner_account and active;
    if pid is null then raise exception 'حساب الشريك مش متاح'; end if;
    perform 1 from clinic_finance.partners where id = pid for update;
    select z.file + z.extra, z.file, z.extra into bal, fbal, xbal from clinic_finance.ec_partner_file_balance() z;
    select coalesce(sum(m.amount), 0) into unwritten from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id
      where m.status = 'pending' or (m.status = 'approved' and not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done'));
    if amt > bal - unwritten then raise exception 'المبلغ أكبر من رصيد محمد (%)', round(bal - unwritten, 2); end if;
    insert into clinic_finance.partner_moves(partner_id, kind, amount, method, shift_id, reason, reference, created_by, token)
      values (pid, 'withdrawal', amt, p->>'method', case when p->>'method' = 'cash' then sh end,
              left('سداد لمحمد — بطاقات الإعلانات والاشتراكات' || coalesce(' — ' || nullif(btrim(p->>'note'), ''), ''), 300),
              nullif(btrim(coalesce(p->>'reference', '')), ''), me, tok) returning * into mv;
    insert into clinic_finance.ec_partner_payments(move_id) values (mv.id);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'partner_move_request', mv.id, jsonb_build_object('partner', st.partner_account, 'kind', 'withdrawal', 'amount', amt, 'from', 'expenses_claims'));
    return to_jsonb(mv);

  elsif p_action = 'pay_partner_review' then
    if not exists (select 1 from clinic_finance.ec_partner_payments where move_id = nullif(p->>'id', '')::uuid) then raise exception 'الطلب مش من الشاشة دي'; end if;
    return public.clinic_finance_partner('review', jsonb_build_object('id', p->>'id', 'ok', coalesce((p->>'ok')::boolean, false), 'note', p->>'note'));

  elsif p_action = 'claim_audit' then
    return clinic_finance.ec_claim_audit(nullif(p->>'id', '')::uuid);

  elsif p_action = 'claim_confirm' then
    -- «محتاج مراجعة»: confirm the nearest booking (or «مش هو») with one press
    if not exists (select 1 from clinic_finance.ec_source_rows where id = nullif(p->>'line_id', '')::uuid and tab = 'claim_lines') then raise exception 'السطر مش موجود'; end if;
    if nullif(p->>'appointment_id', '') is not null and not exists (select 1 from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
                                                                    where a.id = (p->>'appointment_id')::uuid) then raise exception 'الحجز مش موجود'; end if;
    insert into clinic_finance.ec_claim_links(line_id, appointment_id, first_ok, confirmed_by)
      values ((p->>'line_id')::uuid, nullif(p->>'appointment_id', '')::uuid, coalesce((p->>'first_ok')::boolean, false), me)
      on conflict (line_id) do update set appointment_id = excluded.appointment_id, first_ok = excluded.first_ok, confirmed_by = me, confirmed_at = now();
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_confirm', (p->>'line_id')::uuid,
      jsonb_build_object('appointment', p->>'appointment_id', 'first_ok', coalesce((p->>'first_ok')::boolean, false)));
    return jsonb_build_object('ok', true);

  elsif p_action = 'claim_unconfirm' then
    delete from clinic_finance.ec_claim_links where line_id = nullif(p->>'line_id', '')::uuid;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_unconfirm', nullif(p->>'line_id', '')::uuid, '{}'::jsonb);
    return jsonb_build_object('ok', true);

  elsif p_action = 'claim_pay_request' then
    -- «سدّد المستحق»: the green (first-visit) commission only; the rest stays «محل اعتراض»
    perform clinic_finance.lock_day();
    begin tok := (p->>'token')::uuid; exception when others then tok := null; end;
    if tok is null then raise exception 'حاول تاني'; end if;
    select * into cp from clinic_finance.ec_claim_payments where created_by = me and token = tok;
    if found then return to_jsonb(cp); end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank') then raise exception 'اختار كاش أو تحويل بنكي'; end if;
    if p->>'method' = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    if length(btrim(coalesce(p->>'reference', ''))) < 2 then raise exception 'اكتب المرجع (رقم التحويل / الإيصال)'; end if;
    select * into cl from clinic_finance.ec_claims() c where c.id = nullif(p->>'id', '')::uuid;
    if not found then raise exception 'المطالبة مش موجودة'; end if;
    if cl.party is null or cl.month is null then raise exception 'المنصة أو شهر المطالبة مش واضح في الفايل'; end if;
    if cl.lines = 0 then raise exception 'مفيش تفاصيل للمطالبة دي في تاب «تفاصيل المطالبات» — لازم الحالات الأول'; end if;
    perform 1 from clinic_finance.month_end_parties where key = cl.party for update;
    aud := clinic_finance.ec_claim_audit(cl.id);
    amt := (aud->'summary'->>'payable_now')::numeric;
    if amt is null or amt <= 0 then raise exception 'مفيش مستحق أخضر يتسدّد في المطالبة دي'; end if;
    insert into clinic_finance.ec_claim_payments(claim_row_id, party, month, claim_no, claim_amount, amount, summary, method, reference, note, created_by, token)
      values (cl.id, cl.party, cl.month, cl.claim_no, cl.amount, amt, aud->'summary', p->>'method', btrim(p->>'reference'), nullif(btrim(coalesce(p->>'note', '')), ''), me, tok)
      returning * into cp;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_pay_request', cp.id, jsonb_build_object('party', cp.party, 'claim', cp.claim_no, 'amount', amt));
    return to_jsonb(cp);

  elsif p_action = 'claim_pay_review' then
    perform clinic_finance.lock_day();
    select * into cp from clinic_finance.ec_claim_payments where id = nullif(p->>'id', '')::uuid for update;
    if not found or cp.status <> 'pending' then raise exception 'الطلب اتراجع قبل كده'; end if;
    if cp.created_by = me then raise exception 'مينفعش تعتمد طلب انت عامله' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.ec_claim_payments set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = cp.id returning * into cp;
    else
      aud := clinic_finance.ec_claim_audit(cp.claim_row_id);
      if (aud->'summary'->>'green')::numeric - (aud->'claim'->>'our_paid')::numeric < cp.amount then
        raise exception 'المستحق الأخضر اتغيّر من وقت الطلب — ارفض واعمل طلب جديد'; end if;
      -- 1) the period audit (existing path): one month, ours from the records, theirs = the claim, agreed = what we pay now
      select * into au from clinic_finance.platform_audits a where a.party = cp.party and a.status in ('pending', 'approved') and a.from_month <= cp.month and a.to_month >= cp.month
        order by a.created_at desc limit 1;
      if found and au.status = 'pending' then raise exception 'فيه مراجعة منصة مستنية للشهر ده في «حسابات آخر الشهر» — اعتمدها أو ارفضها الأول'; end if;
      if not found then
        select coalesce(sum(l.amount), 0), count(*) into ours_, n from clinic_finance.month_end_lines(cp.party, cp.month, (cp.month + interval '1 month' - interval '1 day')::date) l;
        insert into clinic_finance.platform_audits(party, from_month, to_month, ours, cases, theirs, theirs_ref, agreed_mode, agreed_value, agreed, reason,
            dest_kind, dest_account, created_by, token)
          values (cp.party, cp.month, cp.month, ours_, n, cp.claim_amount, left('مطالبة ' || cp.claim_no, 120), 'amount', cp.amount, cp.amount,
            left('مراجعة حالة بحالة: ' || coalesce(cp.summary->>'first', '0') || ' أول مرة، ' || coalesce(cp.summary->>'repeat', '0') || ' جه قبل كده، ' ||
                 coalesce(cp.summary->>'absent', '0') || ' ما جاش — الباقي محل اعتراض', 400),
            case when cp.amount < ours_ then 'income' end, case when cp.amount < ours_ then '4122' end, cp.created_by, cp.token)
          returning * into au;
        perform public.clinic_finance_month_end('audit_review', jsonb_build_object('id', au.id, 'ok', true, 'note', 'من «مصروفات ومطالبات»'));
      end if;
      -- 2) the settlement (existing path): Dr 2112 / Cr cash or bank
      insert into clinic_finance.month_end_settlements(party, month, amount, method, shift_id, reference, note, created_by, token)
        values (cp.party, cp.month, cp.amount, cp.method, case when cp.method = 'cash' then sh end, cp.reference,
                left('مطالبة ' || cp.claim_no || coalesce(' — ' || cp.note, ''), 300), cp.created_by, cp.token) returning * into zs;
      if cp.method = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
      perform public.clinic_finance_month_end('settle_review', jsonb_build_object('id', zs.id, 'ok', true, 'note', 'من «مصروفات ومطالبات»'));
      update clinic_finance.ec_claim_payments set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''),
        audit_id = au.id, settlement_id = zs.id where id = cp.id returning * into cp;
      select * into cl from clinic_finance.ec_claims() c where c.id = cp.claim_row_id;
      insert into clinic_finance.ec_sheet_outbox(op, ref_id, payload) values ('claim_paid', cp.id, jsonb_build_object(
        'platform', cl.platform, 'claim_no', cl.claim_no, 'paid_date', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
        'paid_total', cl.our_paid, 'method', case cp.method when 'cash' then 'كاش' else 'تحويل بنكي' end, 'account', cp.reference,
        'remaining', greatest(cl.amount - cl.our_paid, 0),
        'status', case when cl.our_paid >= cl.amount then 'مسدد' else 'مسدد جزئياً — الباقي محل اعتراض' end,
        'code', 'SSMPD-' || upper(left(replace(cp.id::text, '-', ''), 10))));
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_pay_review', cp.id, jsonb_build_object('ok', ok, 'audit', cp.audit_id, 'settlement', cp.settlement_id));
    return to_jsonb(cp);

  elsif p_action = 'settings' then
    if not public.has_role('super_admin') then raise exception 'الإعدادات للسوبر أدمن' using errcode = '42501'; end if;
    update clinic_finance.ec_settings set
      posting_from = coalesce(nullif(p->>'posting_from', '')::date, posting_from),
      center_card_last4 = coalesce(nullif(p->>'center_card', ''), center_card_last4),
      updated_by = me, updated_at = now() where id returning * into st;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_settings', me, jsonb_build_object('posting_from', st.posting_from, 'center_card', st.center_card_last4));
    return jsonb_build_object('posting_from', st.posting_from, 'center_card', st.center_card_last4);
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_main_count(p_counts jsonb, p_note text, p_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := clinic_finance.require_access('create'); op clinic_finance.journal_operations%rowtype; r clinic_finance.registers%rowtype;
  s clinic_finance.shifts%rowtype; who text; nid uuid; v_counted numeric; v_expected numeric; pl jsonb; res jsonb;
begin
  if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
  perform clinic_finance.lock_day();
  pl := jsonb_build_object('counts', p_counts, 'note', left(coalesce(p_note, ''), 1000));
  select * into op from clinic_finance.journal_operations where actor = me and token = p_token;
  if found then
    if op.action <> 'main_count' or op.payload <> pl then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
    return op.result;
  end if;
  if not clinic_finance.main_custodian() then raise exception 'جرد الخزينة الرئيسية للمدير المالي أو الإدارة المخولة فقط' using errcode = '42501'; end if;
  select * into r from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
  if not found then raise exception 'جهّز الخزينة الرئيسية أولًا'; end if;
  select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1 for update;
  if not found then raise exception 'الخزينة الرئيسية مش مفتوحة — دوس «افتح الخزينة الرئيسية» الأول'; end if;
  if s.cashier_id <> me then
    select coalesce(nullif(trim(name), ''), 'زميل') into who from public.admins where id = s.cashier_id;
    raise exception 'الخزينة الرئيسية مفتوحة باسم % — هو اللي يعمل الجرد', who;
  end if;
  v_expected := clinic_finance.shift_cash(s.id);
  perform public.clinic_finance_close_shift(s.id, p_counts, p_note);
  select counted into v_counted from clinic_finance.shifts where id = s.id;
  nid := public.clinic_finance_open_shift(r.id, md5('main-count:' || me::text || ':' || p_token::text)::uuid);
  res := jsonb_build_object('closed_shift', s.id, 'new_shift', nid, 'counted', v_counted, 'expected', v_expected,
    'difference', v_counted - v_expected, 'at', now());
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'main_count', s.id, res);
  insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'main_count', pl, res, now());
  return res;
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_main_count_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := clinic_finance.require_access('view'); r clinic_finance.registers%rowtype; s clinic_finance.shifts%rowtype;
  lc clinic_finance.shifts%rowtype; pend int; overdue int; oldest timestamptz; custodian boolean := clinic_finance.main_custodian();
  nm text;
begin
  select * into r from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
  if not found then return jsonb_build_object('configured', false); end if;
  select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1;
  select * into lc from clinic_finance.shifts where register_id = r.id and closed_at is not null order by closed_at desc, id desc limit 1;
  select count(*), count(*) filter (where closed_at < now() - interval '24 hours'), min(closed_at) into pend, overdue, oldest
    from clinic_finance.shifts where register_id = r.id and status = 'submitted';
  return jsonb_build_object('configured', true, 'register_id', r.id, 'register', r.name, 'is_custodian', custodian,
    'can_review', clinic_finance.allowed('review'),
    'open_shift', case when s.id is null then null else jsonb_build_object('id', s.id, 'opened_at', s.opened_at, 'mine', s.cashier_id = me,
      'custodian', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id)) end,
    'last_count', case when lc.id is null then null else jsonb_build_object('shift_id', lc.id, 'at', lc.closed_at, 'counted', lc.counted,
      'expected', clinic_finance.shift_cash(lc.id), 'difference', lc.counted - clinic_finance.shift_cash(lc.id), 'status', lc.status,
      'by', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = lc.cashier_id),
      'reviewed_by', (select coalesce(nullif(trim(a.name), ''), 'المراجع') from public.admins a where a.id = lc.reviewed_by)) end,
    'pending_reviews', pend, 'overdue_reviews', overdue, 'oldest_pending_at', oldest,
    'pending', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'closed_at', x.closed_at, 'counted', x.counted,
        'expected', clinic_finance.shift_cash(x.id), 'mine', x.cashier_id = me,
        'by', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = x.cashier_id)) order by x.closed_at)
      from (select * from clinic_finance.shifts where register_id = r.id and status = 'submitted' order by closed_at limit 20) x), '[]'::jsonb),
    'can_count', custodian and s.id is not null and s.cashier_id = me,
    'can_open', custodian and s.id is null);
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_main_custody(p_action text, p jsonb DEFAULT '{}'::jsonb, p_token uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := clinic_finance.require_access('view'); custodian boolean := clinic_finance.main_custodian();
  r clinic_finance.registers%rowtype; s clinic_finance.shifts%rowtype; op clinic_finance.journal_operations%rowtype;
  c record; total numeric := 0; v_expected numeric; nid uuid; pl jsonb; res jsonb; v_reason text; v_note text; lid uuid;
begin
  p := coalesce(p, '{}'::jsonb);
  select * into r from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;

  if p_action = 'status' then
    if r.id is null then return jsonb_build_object('configured', false); end if;
    select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1;
    return jsonb_build_object('configured', true, 'register_id', r.id, 'is_custodian', custodian,
      'holder', case when s.id is null then null else jsonb_build_object('id', s.cashier_id, 'mine', s.cashier_id = me, 'since', s.opened_at,
        'name', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id),
        'last_activity', greatest(s.opened_at, (select max(t.reviewed_at) from clinic_finance.treasury_transfers t where t.to_shift = s.id))) end,
      'can_take', custodian and s.id is not null and s.cashier_id <> me,
      -- the taker counts against the book; blind count is postponed in the trial (owner 2026-11-26), and only a custodian gets it
      'expected', case when custodian and s.id is not null and s.cashier_id <> me then clinic_finance.shift_cash(s.id) end,
      'pending', case when custodian then coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'amount', t.amount, 'at', t.created_at,
            'from', (select coalesce(nullif(trim(a.name), ''), 'موظف') from public.admins a join clinic_finance.shifts fs on fs.cashier_id = a.id where fs.id = t.from_shift),
            'register', (select rg.name from clinic_finance.shifts fs join clinic_finance.registers rg on rg.id = fs.register_id where fs.id = t.from_shift),
            'end_of_shift', exists (select 1 from clinic_finance.shifts fs where fs.id = t.from_shift and fs.ended_at is not null),
            'mine', t.created_by = me) order by t.created_at)
          from clinic_finance.treasury_transfers t where t.to_register = r.id and t.status = 'pending'), '[]'::jsonb) else '[]'::jsonb end,
      'taken_from_me', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.created_at, 'counted', l.counted, 'difference', l.counted - l.expected,
            'reason', l.reason, 'by', (select coalesce(nullif(trim(a.name), ''), 'الإدارة') from public.admins a where a.id = l.to_admin)) order by l.created_at)
          from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null), '[]'::jsonb),
      'log', case when custodian or clinic_finance.allowed('review') then coalesce((select jsonb_agg(x.j order by x.at desc) from (
            select l.created_at at, jsonb_build_object('at', l.created_at, 'counted', l.counted, 'difference', l.counted - l.expected, 'reason', l.reason, 'note', l.note,
              'from', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = l.from_admin),
              'to', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = l.to_admin)) j
              from clinic_finance.main_custody_log l order by l.created_at desc limit 30) x), '[]'::jsonb) else '[]'::jsonb end,
      -- for «⚡ إجراءات سريعة»: a collection register assigned to me with no open shift → «لسه ما فتحتش ورديتي» can be offered
      'my_collection_register', (select jsonb_build_object('id', g.id, 'name', g.name) from clinic_finance.registers g
          where g.treasury_kind = 'collection' and g.assigned_to = me
            and not exists (select 1 from clinic_finance.shifts x where x.register_id = g.id and x.status = 'open' and x.ended_at is null)
          order by g.created_at limit 1));

  elsif p_action = 'seen' then
    update clinic_finance.main_custody_log set seen_at = now() where from_admin = me and seen_at is null;
    return jsonb_build_object('ok', true);

  elsif p_action = 'take' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    perform clinic_finance.lock_day();
    v_reason := coalesce(p->>'reason', ''); v_note := left(trim(coalesce(p->>'note', '')), 1000);
    pl := jsonb_build_object('counts', p->'counts', 'reason', v_reason, 'note', v_note);
    select * into op from clinic_finance.journal_operations where actor = me and token = p_token;
    if found then
      if op.action <> 'main_custody' or op.payload <> pl then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return op.result;
    end if;
    if not custodian then raise exception 'استلام عهدة الخزينة الرئيسية للمالك والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
    if v_reason not in ('vacation','absent','return','other') then raise exception 'اختار سبب الاستلام'; end if;
    if v_reason = 'other' and length(v_note) < 3 then raise exception 'اكتب السبب في الملاحظة'; end if;
    if r.id is null then raise exception 'جهّز الخزينة الرئيسية أولًا'; end if;
    select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1 for update;
    if not found then raise exception 'الخزينة الرئيسية مش مفتوحة باسم حد — افتحها من «افتح الخزينة الرئيسية»'; end if;
    if s.cashier_id = me then raise exception 'الخزينة الرئيسية معاك بالفعل'; end if;
    -- the same checks a normal close does (clinic_finance_close_shift chain), without «must be your own shift»
    perform clinic_finance.check_shift(s.id, false);
    if exists (select 1 from clinic_finance.requests where shift_id = s.id and status = 'pending') then raise exception 'فيه طلبات مستنية على وردية الخزينة الرئيسية — تتراجع الأول'; end if;
    if clinic_finance.has_pending_shift(s.id) then raise exception 'توجد طلبات معلقة على الوردية'; end if;
    if p->'counts' is null or jsonb_typeof(p->'counts') <> 'object' or p->'counts' = '{}'::jsonb then raise exception 'أدخل جرد الفئات النقدية'; end if;
    for c in select key, value from jsonb_each_text(p->'counts') loop
      if c.key not in ('200','100','50','20','10','5','1','0.5','0.25') or c.value is null or c.value !~ '^[0-9]{1,7}$' then raise exception 'الفئات أو أعداد الأوراق غير صالحة'; end if;
      total := total + c.key::numeric * c.value::numeric;
    end loop;
    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total, denominations = p->'counts', status = 'submitted', closed_at = now(),
      note = left('استلام عهدة: ' || case v_reason when 'vacation' then 'أجازة' when 'absent' then 'مش موجود' when 'return' then 'رجوع' else 'سبب تاني' end
                  || case when v_note <> '' then ' — ' || v_note else '' end, 1000),
      close_event_no = coalesce((select max(event_no) from clinic_finance.entries), 0)
     where id = s.id;
    if total <> v_expected then insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, total - v_expected) on conflict (shift_id) do nothing; end if;
    insert into clinic_finance.audit(actor, action, entity_id) values (me, 'shift_submitted', s.id);
    nid := public.clinic_finance_open_shift(r.id, md5('main-custody:' || me::text || ':' || p_token::text)::uuid);
    insert into clinic_finance.main_custody_log(register_id, from_admin, to_admin, closed_shift, new_shift, counted, expected, reason, note)
      values (r.id, s.cashier_id, me, s.id, nid, total, v_expected, v_reason, v_note) returning id into lid;
    res := jsonb_build_object('log_id', lid, 'closed_shift', s.id, 'new_shift', nid, 'counted', total, 'expected', v_expected,
      'difference', total - v_expected, 'from', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id), 'at', now());
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'main_custody_take', s.id, res);
    insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'main_custody', pl, res, now());
    return res;
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.main_treasury_balance_pre_names()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare r clinic_finance.registers%rowtype; s clinic_finance.shifts%rowtype; bal numeric; v_in numeric := 0; v_out numeric := 0; lm jsonb;
begin
  perform clinic_finance.require_access('view');
  select * into r from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
  if not found then return jsonb_build_object('configured', false); end if;
  bal := clinic_finance.treasury_balance(r.id);
  select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1;
  if s.id is not null then
    select coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0) into v_in, v_out
      from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
     where e.shift_id = s.id and clinic_finance.is_cash_account(l.account);
  end if;
  select jsonb_build_object('at', e.created_at, 'description', e.description, 'amount', l.debit - l.credit, 'event_no', e.event_no) into lm
    from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.shifts x on x.id = e.shift_id
   where x.register_id = r.id and clinic_finance.is_cash_account(l.account)
   order by e.event_no desc limit 1;
  return jsonb_build_object('configured', true, 'register_id', r.id, 'register', r.name, 'account_code', r.account_code,
    'balance', round(bal, 2), 'as_of', now(), 'last_move', lm,
    'shift', case when s.id is null then null else jsonb_build_object('id', s.id, 'opened_at', s.opened_at,
      'custodian', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id),
      'cash_in', round(v_in, 2), 'cash_out', round(v_out, 2), 'opening', round(bal - v_in + v_out, 2)) end);
end $function$;
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_open_drawers()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid;
begin
  me := clinic_finance.require_access('review');
  return jsonb_build_object(
    'main_register', (select jsonb_build_object('id', r.id, 'name', r.name) from clinic_finance.registers r where r.treasury_kind = 'main' order by r.created_at limit 1),
    'my_main_shift', (select x.id from clinic_finance.shifts x join clinic_finance.registers r on r.id = x.register_id and r.treasury_kind = 'main'
                       where x.status = 'open' and x.is_main and x.cashier_id = me order by x.opened_at desc limit 1),
    'drawers', coalesce((select jsonb_agg(jsonb_build_object(
        'shift_id', x.id, 'register', r.name, 'cashier_id', x.cashier_id, 'cashier', coalesce(nullif(trim(a.name), ''), 'موظف'), 'opened_at', x.opened_at,
        'ended_at', x.ended_at, 'end_counted', x.end_counted, 'cash', clinic_finance.shift_cash(x.id),
        'pending', (select jsonb_build_object('id', t.id, 'amount', t.amount, 'reference', t.reference, 'created_by', t.created_by)
                      from clinic_finance.treasury_transfers t where t.from_shift = x.id and t.status = 'pending' order by t.created_at desc limit 1),
        'rejected', exists(select 1 from clinic_finance.treasury_transfers t where t.from_shift = x.id and t.status = 'rejected') and x.ended_at is not null
                    and not exists(select 1 from clinic_finance.treasury_transfers t where t.from_shift = x.id and t.status = 'pending'))
      order by r.name)
      from clinic_finance.shifts x join clinic_finance.registers r on r.id = x.register_id left join public.admins a on a.id = x.cashier_id
     where x.status = 'open' and not x.is_main
       and (clinic_finance.shift_cash(x.id) <> 0 or x.ended_at is not null
            or exists(select 1 from clinic_finance.treasury_transfers t where t.from_shift = x.id and t.status = 'pending'))), '[]'::jsonb));
end $function$;
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.register_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$begin
 if new.treasury_kind<>'unconfigured' then
 if new.account_code is null or not exists(select 1 from clinic_finance.accounts a join clinic_finance.account_config c on c.code=a.code where a.code=new.account_code and a.kind='asset' and c.active and not c.archived and c.is_postable) then raise exception 'اربط الخزينة بحساب أصل مفعّل يقبل الحركات';end if;
 if new.account_code='1111' then raise exception 'اختر حسابًا مستقلًا للخزينة؛ 1111 يحتفظ بالحركات السابقة';end if;
 if new.treasury_kind<>'main' and (new.assigned_to is null or not exists(select 1 from public.admins where id=new.assigned_to and active)) then raise exception 'اختر موظفًا مفعّلًا مسؤولًا عن الخزينة';end if;
 if new.treasury_kind='main' then new.responsible_role:='financial_manager';new.assigned_to:=null;new.parent_register_id:=null;new.operation_mode:='both';
 else
 if not exists(select 1 from clinic_finance.registers where id=new.parent_register_id and treasury_kind='main' and id<>new.id) then raise exception 'اختر الخزينة الرئيسية التي تستلم التحصيل';end if;
 new.operation_mode:='receive';new.petty_limit:=0;
 end if;
 if tg_op='UPDATE' and (new.account_code,new.treasury_kind,new.assigned_to,new.parent_register_id) is distinct from (old.account_code,old.treasury_kind,old.assigned_to,old.parent_register_id) then
 if exists(select 1 from clinic_finance.shifts where register_id=new.id and status<>'reviewed') and not (old.treasury_kind='unconfigured' and old.account_code is null and new.treasury_kind='collection' and not exists(select 1 from clinic_finance.shifts where register_id=new.id and status<>'reviewed' and cashier_id<>new.assigned_to)) then raise exception 'سلّم وراجع الوردية الحالية قبل تغيير ربط الخزينة';end if;
 if new.account_code is distinct from old.account_code and not (old.treasury_kind='unconfigured' and old.account_code is null) and (clinic_finance.treasury_balance(new.id)<>0 or exists(select 1 from clinic_finance.lines where account=old.account_code)) then raise exception 'تغيير حساب خزينة لها رصيد أو حركات يحتاج تسوية مراجعة؛ لا نغيّر تاريخ القيود';end if;
 end if;
 insert into clinic_finance.cash_accounts values(new.account_code) on conflict do nothing;
 end if;
 if tg_op='UPDATE' and old.treasury_kind='main' and new.treasury_kind<>'main' and exists(select 1 from clinic_finance.registers where parent_register_id=old.id) then raise exception 'الرئيسية مرتبطة بخزن فرعية؛ انقل الربط أولًا';end if;
 if tg_op='UPDATE' then new.revision:=old.revision+1;end if;
 return new;
end $function$;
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
end $function$;
