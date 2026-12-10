CREATE OR REPLACE FUNCTION public.clinic_finance_snapshot(p_from date, p_to date, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb := clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset); me uuid := public.my_admin_id();
  blind boolean := coalesce((select enabled from clinic_finance.blind_count_settings where id), true);
begin
  if v is null or jsonb_typeof(v) <> 'object' then return v; end if;
  v := v || jsonb_build_object('blind_count', blind);
  if blind or me is null then return v; end if;
  if jsonb_typeof(v->'shifts') = 'array' then v := jsonb_set(v, '{shifts}', clinic_finance.blind_reveal(v->'shifts', me)); end if;
  if jsonb_typeof(v->'active_shifts') = 'array' then v := jsonb_set(v, '{active_shifts}', clinic_finance.blind_reveal(v->'active_shifts', me)); end if;
  return v;
end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.snapshot_base(p_from date, p_to date, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=clinic_finance.require_access('view');reviewer boolean:=clinic_finance.allowed('review');v jsonb;
begin
 if p_offset is null or p_offset<0 or p_offset>1000000 or p_from is null or p_to is null or p_from>p_to or p_to-p_from>366 then raise exception 'اختر فترة لا تتجاوز سنة';end if;
 select jsonb_build_object('can_create',clinic_finance.allowed('create'),'can_review',reviewer,'can_view_books',clinic_finance.can_view_books(),'registers',(select coalesce(jsonb_agg(to_jsonb(r) order by name),'[]') from clinic_finance.registers r),
 'shifts',(select coalesce(jsonb_agg(x),'[]') from(select (to_jsonb(s)-'opening_book'-'counted'-'denominations')||jsonb_build_object('cashier_name',a.name,'register_name',r.name)||case when (reviewer and s.cashier_id<>me) or s.status<>'open' then jsonb_build_object('opening_book',s.opening_book,'counted',s.counted,'expected',clinic_finance.shift_cash(s.id),'difference',s.counted-clinic_finance.shift_cash(s.id),'denominations',s.denominations) else '{}'::jsonb end x from clinic_finance.shifts s join public.admins a on a.id=s.cashier_id join clinic_finance.registers r on r.id=s.register_id where (reviewer or s.cashier_id=me) and (s.status<>'reviewed' or (s.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to) order by s.opened_at desc,s.id desc limit 200 offset p_offset)t),
 'invoices',(select coalesce(jsonb_agg(x),'[]') from(select to_jsonb(i)||jsonb_build_object('collected',(select coalesce(sum(amount),0) from clinic_finance.payments where invoice_id=i.id),'refunded',(select coalesce(sum(amount),0) from clinic_finance.requests where invoice_id=i.id and kind='refund' and status='approved')) x from clinic_finance.invoices i where (reviewer or i.created_by=me) and (i.created_at at time zone 'Africa/Cairo')::date between p_from and p_to order by i.created_at desc,i.id desc limit 200 offset p_offset)t),
 'payments',(select coalesce(jsonb_agg(x),'[]') from(select to_jsonb(p)||jsonb_build_object('invoice_reference',i.reference,'refund_reserved',(select coalesce(sum(amount),0) from clinic_finance.requests where payment_id=p.id and kind='refund' and status in ('pending','approved'))) x from clinic_finance.payments p join clinic_finance.invoices i on i.id=p.invoice_id where (reviewer or p.created_by=me) and (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to order by p.created_at desc,p.id desc limit 200 offset p_offset)t),
 'requests',(select coalesce(jsonb_agg(x),'[]') from(select to_jsonb(r)||jsonb_build_object('creator_name',a.name) x from clinic_finance.requests r join public.admins a on a.id=r.created_by where (reviewer or r.created_by=me) and (r.status='pending' or (r.created_at at time zone 'Africa/Cairo')::date between p_from and p_to) order by r.created_at desc,r.id desc limit 200 offset p_offset)t),
 'accounts',case when clinic_finance.can_view_books() then(select jsonb_agg(to_jsonb(a) order by code) from clinic_finance.accounts a) else '[]'::jsonb end,
 'trial',case when clinic_finance.can_view_books() then(select coalesce(jsonb_agg(x),'[]') from(select a.code,a.name,a.kind,coalesce(sum(l.debit) filter(where e.business_date between p_from and p_to),0) as debit,coalesce(sum(l.credit) filter(where e.business_date between p_from and p_to),0) as credit,coalesce(sum(l.debit-l.credit) filter(where e.business_date<p_from),0) as opening,coalesce(sum(l.debit-l.credit) filter(where e.business_date<=p_to),0) as balance from clinic_finance.accounts a left join clinic_finance.lines l on l.account=a.code left join clinic_finance.entries e on e.id=l.entry_id group by a.code,a.name,a.kind order by a.code)x) else '[]'::jsonb end,
 'entries',case when clinic_finance.can_view_books() then(select coalesce(jsonb_agg(x),'[]') from(select to_jsonb(e)||jsonb_build_object('lines',(select jsonb_agg(to_jsonb(l)||jsonb_build_object('account_name',a.name) order by l.debit desc) from clinic_finance.lines l join clinic_finance.accounts a on a.code=l.account where l.entry_id=e.id)) x from clinic_finance.entries e where e.business_date between p_from and p_to order by e.created_at desc,e.id desc limit 200 offset p_offset)t) else '[]'::jsonb end,
 'audit',case when reviewer then(select coalesce(jsonb_agg(x),'[]') from(select to_jsonb(a)||jsonb_build_object('actor_name',u.name) x from clinic_finance.audit a join public.admins u on u.id=a.actor where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to order by a.id desc limit 200 offset p_offset)t) else '[]'::jsonb end,
 'active_shifts',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'cashier_id',s.cashier_id,'status',s.status,'register_name',r.name,'opened_at',s.opened_at)),'[]') from clinic_finance.shifts s join clinic_finance.registers r on r.id=s.register_id where s.cashier_id=me and s.status='open'),
 'offset',p_offset,'closed_through',(select max(closed_through) from clinic_finance.periods),'me',me,'today',(now() at time zone 'Africa/Cairo')::date,'row_limit',200) into v;return v;
end $function$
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
    'main_register', (select jsonb_build_object('id', r.id, 'name', r.name) from clinic_finance.registers r where r.treasury_kind = 'main' and r.branch_id = public.write_branch_id() order by r.created_at limit 1),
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
end $function$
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
  select * into r from clinic_finance.registers where treasury_kind = 'main' and branch_id = public.write_branch_id() order by created_at limit 1;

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
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_shift_movements(p_shift uuid DEFAULT NULL::uuid, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_cashier uuid DEFAULT NULL::uuid, p_register uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();manager boolean;ids uuid[];v_rows jsonb;v_shifts jsonb;
begin
 if me is null or not exists(select 1 from public.admins where id=me and active) then raise exception 'سجل الدخول' using errcode='42501';end if;
 manager:=public.has_role('super_admin') or public.has_role('general_manager') or clinic_finance.allowed('review');
 if p_shift is null and (p_from is not null or p_to is not null) then
  if p_from is null or p_to is null or p_to<p_from then raise exception 'اختار فترة صحيحة';end if;
  if p_to-p_from>30 then raise exception 'أقصى فترة ٣١ يوم';end if;
 end if;
 select array_agg(fs.id) into ids from clinic_finance.shifts fs
  where (manager or fs.cashier_id=me)
    and (p_shift is null or fs.id=p_shift)
    and (p_cashier is null or fs.cashier_id=p_cashier)
    and (p_register is null or fs.register_id=p_register)
    and (p_shift is not null
         or (p_from is not null and (fs.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to)
         or (p_from is null and fs.cashier_id=me and fs.status='open'));
 if p_shift is not null and ids is null then raise exception 'الوردية مش متاحة لك' using errcode='42501';end if;
 ids:=coalesce(ids,'{}');

 select coalesce(jsonb_agg(jsonb_build_object('id',fs.id,'register_name',reg.name,'cashier_name',coalesce(nullif(trim(to_jsonb(ad)->>'name'),''),'موظف'),'opened_at',fs.opened_at,'status',fs.status) order by fs.opened_at),'[]')
   into v_shifts from clinic_finance.shifts fs join clinic_finance.registers reg on reg.id=fs.register_id left join public.admins ad on ad.id=fs.cashier_id where fs.id=any(ids);

 with fsh as (
   select fs.id,fs.cashier_id,fs.opened_at,coalesce(fs.closed_at,now()) until_at,reg.name register_name,coalesce(nullif(trim(to_jsonb(ad)->>'name'),''),'موظف') cashier_name
   from clinic_finance.shifts fs join clinic_finance.registers reg on reg.id=fs.register_id left join public.admins ad on ad.id=fs.cashier_id where fs.id=any(ids)),
 rsh as (select rs.id rid,f.* from clinic_reception.shifts rs join fsh f on f.id=rs.finance_shift_id),
 -- reception receipts: in the drawer (cash/card) or recorded by the cashier during the shift (instapay/bank/wallet)
 rpay as (
   select rp.*,f.id fid,f.register_name,f.cashier_name from clinic_reception.payments rp join rsh f on f.rid=rp.shift_id
   union all
   select rp.*,f.id,f.register_name,f.cashier_name from clinic_reception.payments rp join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at),
 r_in as (
   select p.created_at at_time,p.fid shift_id,p.cashier_name,p.register_name,'in' direction,
     case when ins.payer is not null then 'insurance' else 'self' end kind,
     pt.name title,
     concat_ws(' · ',nullif(coalesce(inv.descr,case when p.package_id is not null then 'دفعة باكج' else 'رصيد مقدم للمريض' end),''),case when pt.file_no is not null then 'ملف '||pt.file_no end) detail,
     p.method,p.reference,p.amount::numeric amount,
     case when ins.payer is not null then jsonb_build_object('payer',ins.payer,'claim',ins.claim,'total',ins.total,'cover',case when ins.total>0 then round(ins.claim*100/ins.total) end) end insurance,
     p.id source_id
   from rpay p join clinic_reception.patients pt on pt.id=p.patient_id
   left join lateral (select string_agg(distinct i.description,' + ') descr from clinic_reception.allocations a join clinic_reception.invoices i on i.id=a.invoice_id where a.payment_id=p.id) inv on true
   left join lateral (select e.name payer,c.amount claim,i.amount total from clinic_reception.allocations a join clinic_reception.invoices i on i.id=a.invoice_id join clinic_reception.claims c on c.invoice_id=i.id join clinic_reception.entities e on e.id=c.entity_id where a.payment_id=p.id order by c.amount desc limit 1) ins on true),
 -- finance-desk receipts not already mirrored from reception
 f_in as (
   select fp.created_at,f.id,f.cashier_name,f.register_name,'in','self',coalesce(nullif(fi.patient_ref,''),'تحصيل الخزينة'),fi.description,fp.method,fp.reference,fp.amount::numeric,null::jsonb,fp.id
   from clinic_finance.payments fp join fsh f on f.id=fp.shift_id join clinic_finance.invoices fi on fi.id=fp.invoice_id
   where not exists(select 1 from clinic_reception.payments rp where rp.finance_payment_id=fp.id)),
 -- money out of a reception drawer (refunds, expenses, payouts): credit on a money account, tagged with the shift
 r_out as (
   select j.created_at,f.id,f.cashier_name,f.register_name,'out','out',
     coalesce(pt.name,case j.source when 'refund' then 'استرداد' when 'expense' then 'مصروف' when 'doctor_payout' then 'صرف أتعاب طبيب' when 'supplier_payout' then 'سداد مورد' else 'صرف' end),
     j.description,case l.account when '1111' then 'cash' when '1114' then 'pos' when '1115' then 'wallet' else 'bank' end,coalesce(j.dimensions->>'reference',''),-l.credit,null::jsonb,j.id
   from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id and l.credit>0 and l.account in ('1111','1114','1115','1112')
   join rsh f on f.rid=nullif(j.dimensions->>'shift_id','')::uuid
   left join clinic_reception.patients pt on pt.id=nullif(j.dimensions->>'patient_id','')::uuid
   where j.source not in ('method_fix') and j.source not like 'receipt\_amount\_fix%'),
 -- money out recorded on the finance side (petty cash, refunds, handover to the main treasury …)
 f_out as (
   select e.created_at,f.id,f.cashier_name,f.register_name,'out','out',e.description,e.source,'cash','',-l.credit,null::jsonb,e.id
   from clinic_finance.entries e join fsh f on f.id=e.shift_id join clinic_finance.lines l on l.entry_id=e.id and clinic_finance.is_cash_account(l.account) and l.credit>0
   where e.source not like 'reception\_%'),
 -- approved payment-method corrections on receipts of these shifts
 fixes as (
   select j.created_at,f.id,f.cashier_name,f.register_name,'fix','fix',coalesce(pt.name,'تصحيح طريقة الدفع'),
     'تصحيح طريقة الدفع لإيصال '||coalesce(rp.reference,''),coalesce(j.dimensions->>'method_from','')||'>'||coalesce(j.dimensions->>'method_to',''),'',l.debit,null::jsonb,j.id
   from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id and l.debit>0
   join rsh f on f.rid=nullif(j.dimensions->>'shift_id','')::uuid
   left join clinic_reception.payments rp on rp.id=nullif(j.dimensions->>'payment_id','')::uuid
   left join clinic_reception.patients pt on pt.id=rp.patient_id
   where j.source='method_fix'),
 p_in as (
   select e.created_at,f.id,f.cashier_name,f.register_name,'in','handover','استلام تحصيل من زميل',e.description,'cash','',l.debit,null::jsonb,e.id
   from clinic_finance.entries e join fsh f on f.id=e.shift_id join clinic_finance.lines l on l.entry_id=e.id and clinic_finance.is_cash_account(l.account) and l.debit>0
   where e.source='treasury_peer_in'),
 allrows as (select * from r_in union all select * from f_in union all select * from r_out union all select * from f_out union all select * from fixes union all select * from p_in)
 select coalesce(jsonb_agg(jsonb_build_object('at',a.at_time,'shift_id',a.shift_id,'cashier_name',a.cashier_name,'register_name',a.register_name,'direction',a.direction,'kind',a.kind,'title',a.title,'detail',a.detail,'method',a.method,'reference',a.reference,'amount',a.amount,'insurance',a.insurance,'source_id',a.source_id,'receipt_no',(select rp.receipt_no from clinic_reception.payments rp where rp.id = a.source_id),'wallet_kind',(select rp.wallet_kind from clinic_reception.payments rp where rp.id = a.source_id)) || coalesce(clinic_finance.movement_people(a.source_id), '{}'::jsonb) order by a.at_time),'[]')
   into v_rows from (select * from allrows order by at_time limit 3000) a;

 return jsonb_build_object('shifts',v_shifts,'movements',v_rows,'manager',manager,'capped',jsonb_array_length(v_rows)>=3000);
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_count_check(p_action text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; st clinic_finance.count_check_settings%rowtype; j record;
  total numeric := 0; n int; ok boolean; can_change boolean; v boolean;
begin
  if me is null then raise exception 'سجّل الدخول الأول'; end if;
  select * into st from clinic_finance.count_check_settings where id;
  can_change := public.has_role('super_admin') or public.has_role('financial_manager');
  if p_action = 'settings' then
    return jsonb_build_object('enabled', st.enabled, 'can_change', can_change, 'updated_at', st.updated_at,
      'updated_by', (select a.name from public.admins a where a.id = st.updated_by));
  elsif p_action = 'set' then
    if not can_change then raise exception 'تغيير الإعداد ده للسوبر أدمن أو المدير المالي بس' using errcode = '42501'; end if;
    if p_payload->>'enabled' not in ('true', 'false') then raise exception 'حدد تشغيل أو إيقاف'; end if;
    v := (p_payload->>'enabled')::boolean;
    update clinic_finance.count_check_settings set enabled = v, updated_by = me, updated_at = now() where id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'count_check_setting', null, jsonb_build_object('enabled', v));
    return jsonb_build_object('enabled', v);
  elsif p_action = 'check' then
    select * into s from clinic_finance.shifts where id = nullif(p_payload->>'shift_id', '')::uuid;
    if not found or s.status <> 'open' or s.ended_at is not null or s.is_main then raise exception 'اختر وردية تحصيل مفتوحة'; end if;
    if s.cashier_id <> me and not clinic_finance.allowed('review') then raise exception 'الجرد ده لصاحب الوردية' using errcode = '42501'; end if;
    if not st.enabled then return jsonb_build_object('enabled', false); end if;
    if jsonb_typeof(p_payload->'counts') is distinct from 'object' then raise exception 'أدخل جرد الفئات النقدية'; end if;
    for j in select key, value from jsonb_each_text(p_payload->'counts') loop
      if j.key not in ('200', '100', '50', '20', '10', '5', '1', '0.5', '0.25') or j.value is null or j.value !~ '^[0-9]{1,7}$' then raise exception 'فئات أو أعداد غير صالحة'; end if;
      total := total + j.key::numeric * j.value::numeric;
    end loop;
    select count(*) into n from clinic_finance.count_attempts where shift_id = s.id;
    if n >= 3 then return jsonb_build_object('enabled', true, 'limit', true); end if;
    ok := total = clinic_finance.shift_cash(s.id);
    insert into clinic_finance.count_attempts(shift_id, counted, counts, matched, created_by) values (s.id, total, p_payload->'counts', ok, me);
    return jsonb_build_object('enabled', true, 'match', ok, 'left', 2 - n);
  elsif p_action = 'attempts' then
    if not clinic_finance.allowed('review') then raise exception 'محاولات العد للمراجعين بس' using errcode = '42501'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('case_id', c.id, 'shift_id', c.shift_id, 'attempts',
        coalesce((select jsonb_agg(jsonb_build_object('counted', a.counted, 'matched', a.matched, 'at', a.created_at,
            'by', (select x.name from public.admins x where x.id = a.created_by)) order by a.created_at)
          from clinic_finance.count_attempts a where a.shift_id = c.shift_id), '[]'::jsonb)))
      from clinic_finance.cash_cases c
      where c.id in (select value::uuid from jsonb_array_elements_text(coalesce(p_payload->'case_ids', '[]'::jsonb)))), '[]'::jsonb);
  end if;
  raise exception 'إجراء غير معروف';
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_count_repeat(p_shift uuid, p_counts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; prev record; a jsonb; b jsonb;
begin
  if me is null then raise exception 'سجّل الدخول الأول' using errcode = '42501'; end if;
  select * into s from clinic_finance.shifts where id = p_shift;
  if not found or s.is_main then raise exception 'اختر وردية تحصيل'; end if;
  if s.cashier_id <> me and not clinic_finance.allowed('review') then raise exception 'الجرد ده لصاحب الوردية' using errcode = '42501'; end if;
  if jsonb_typeof(p_counts) is distinct from 'object' then return jsonb_build_object('same', false); end if;
  -- normalise: only denominations with a positive whole count, as integers
  select coalesce(jsonb_object_agg(key, value::bigint), '{}'::jsonb) into a
    from jsonb_each_text(p_counts) where key in ('200','100','50','20','10','5','1','0.5','0.25') and value ~ '^[0-9]{1,7}$' and value::bigint > 0;
  if a = '{}'::jsonb then return jsonb_build_object('same', false); end if;
  select x.id, coalesce(x.end_counts, x.denominations) counts, coalesce(x.ended_at, x.closed_at) at into prev
    from clinic_finance.shifts x
   where x.cashier_id = s.cashier_id and x.id <> s.id and not x.is_main and coalesce(x.ended_at, x.closed_at) is not null
     and coalesce(x.ended_at, x.closed_at) < coalesce(s.ended_at, now())
   order by coalesce(x.ended_at, x.closed_at) desc limit 1;
  if prev.id is null or jsonb_typeof(prev.counts) is distinct from 'object' then return jsonb_build_object('same', false); end if;
  select coalesce(jsonb_object_agg(key, value::bigint), '{}'::jsonb) into b
    from jsonb_each_text(prev.counts) where key in ('200','100','50','20','10','5','1','0.5','0.25') and value ~ '^[0-9]{1,7}$' and value::bigint > 0;
  return jsonb_build_object('same', a = b, 'last_at', case when a = b then prev.at end);
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.clinic_finance_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := clinic_finance.require_access('view');
  reviewer boolean := clinic_finance.allowed('review');
  dues_ok boolean := clinic_finance.allowed('create') or clinic_finance.allowed('review');
  today date := (now() at time zone 'Africa/Cairo')::date;
  since timestamptz := ((now() at time zone 'Africa/Cairo')::date - 13)::timestamp at time zone 'Africa/Cairo';
  v_cash jsonb;
  v_today jsonb;
  v_14 jsonb;
  v_dues jsonb;
  v_req jsonb;
  v_needs jsonb := '[]'::jsonb;
  v_exp jsonb;
  d jsonb;
  n integer;
  amt numeric;
  days_since integer;
begin
  if reviewer then
    -- Cash on hand: the treasury statement closing of every register, and its end-of-day value for the last 7 days.
    with codes as (select distinct r.account_code code from clinic_finance.registers r where r.account_code is not null),
    moves as (select e.business_date as day, l.debit - l.credit amount from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
              where l.account in (select code from codes) and e.business_date <= today)
    select jsonb_build_object(
      'amount', round(coalesce((select sum(amount) from moves), 0), 2),
      'registers', (select count(*) from clinic_finance.registers r where r.account_code is not null),
      'trend7', (select jsonb_agg(round(coalesce((select sum(m.amount) from moves m where m.day <= g.day::date), 0), 2) order by g.day)
                 from generate_series((today - 6)::timestamp, today::timestamp, interval '1 day') g(day)))
    into v_cash;

    -- Collections of the last 14 days, by bucket: cash, card (pos), insurance (insurer/entity collections), other (bank/instapay/wallet).
    with rec as (
      select (p.created_at at time zone 'Africa/Cairo')::date as day,
             case p.method when 'cash' then 'cash' when 'pos' then 'card' else 'other' end bucket, p.amount, fs.register_id
      from clinic_reception.payments p
      join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
      left join clinic_reception.shifts rs on rs.id = p.shift_id
      left join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
      where p.created_at >= since
      union all
      select (fp.created_at at time zone 'Africa/Cairo')::date,
             case fp.method when 'cash' then 'cash' when 'pos' then 'card' else 'other' end, fp.amount, fs.register_id
      from clinic_finance.payments fp
      left join clinic_finance.shifts fs on fs.id = fp.shift_id
      where fp.created_at >= since
        and not exists (select 1 from clinic_reception.payments rp where rp.finance_payment_id = fp.id)
        and not exists (select 1 from clinic_finance.advance_uses u where u.payment_id = fp.id)
      union all
      select (a.created_at at time zone 'Africa/Cairo')::date,
             case a.method when 'cash' then 'cash' when 'pos' then 'card' else 'other' end, a.amount, fs.register_id
      from clinic_finance.advances a
      left join clinic_finance.shifts fs on fs.id = a.shift_id
      where a.status = 'received' and a.created_at >= since
      union all
      select (r.created_at at time zone 'Africa/Cairo')::date, 'insurance', r.amount, fs.register_id
      from clinic_finance.insurance_claim_receipts r
      left join clinic_finance.shifts fs on fs.id = r.shift_id
      where r.created_at >= since
      union all
      select (coalesce(x.reviewed_at, x.created_at) at time zone 'Africa/Cairo')::date, 'insurance', x.amount, null::uuid
      from clinic_finance.insurance_actions x
      where x.kind = 'payment' and x.status = 'approved' and coalesce(x.reviewed_at, x.created_at) >= since
      union all
      select (coalesce(j.created_at, q.created_at) at time zone 'Africa/Cairo')::date, 'insurance', q.amount, null::uuid
      from clinic_reception.requests q
      join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = 'live'
      left join lateral (select min(jj.created_at) created_at from clinic_reception.journal jj
                         where jj.workspace_id = q.workspace_id and jj.source = 'claim_payment' and jj.source_id = q.id) j on true
      where q.kind = 'claim_payment' and q.status = 'approved' and coalesce(j.created_at, q.created_at) >= since
    ), days as (
      select g.day::date as day from generate_series((today - 13)::timestamp, today::timestamp, interval '1 day') g(day)
    ), per as (
      select dd.day,
             round(coalesce(sum(r.amount) filter (where r.bucket = 'cash'), 0), 2) cash,
             round(coalesce(sum(r.amount) filter (where r.bucket = 'card'), 0), 2) card,
             round(coalesce(sum(r.amount) filter (where r.bucket = 'insurance'), 0), 2) insurance,
             round(coalesce(sum(r.amount) filter (where r.bucket = 'other'), 0), 2) other,
             round(coalesce(sum(r.amount), 0), 2) total
      from days dd left join rec r on r.day = dd.day group by dd.day
    )
    select jsonb_build_object(
      'today', jsonb_build_object(
        'amount', (select total from per where day = today),
        'receipts', (select count(*) from rec where day = today),
        'registers', (select count(distinct register_id) from rec where day = today),
        'trend7', (select jsonb_agg(total order by day) from per where day > today - 7)),
      'days', (select jsonb_agg(jsonb_build_object('day', to_char(day, 'YYYY-MM-DD'), 'cash', cash, 'card', card, 'insurance', insurance, 'other', other) order by day) from per))
    into d;
    v_today := d -> 'today';
    v_14 := d -> 'days';

    -- Disbursement / refund requests waiting for review: the pending rows of the snapshot's «disbursements» list.
    with q as (
      select r.amount, r.created_at from clinic_finance.requests r where r.status = 'pending'
      union all select p.gross - p.withheld, p.created_at from clinic_finance.doctor_payouts p where p.status = 'pending'
      union all select b.amount, b.created_at from clinic_finance.business_requests b where b.kind = 'salary_payment' and b.status = 'pending'
      union all select s.amount, s.created_at from clinic_finance.supplier_actions s where s.kind = 'supplier_payment' and s.status = 'pending'
    )
    select jsonb_build_object('count', count(*), 'older_than_day', count(*) filter (where created_at < now() - interval '1 day'),
                              'amount', round(coalesce(sum(amount), 0), 2))
    into v_req from q;

    -- Top expense accounts this month (posted ledger, same lines as the trial balance).
    select coalesce(jsonb_agg(jsonb_build_object('category', x.name, 'amount', x.amount) order by x.amount desc, x.name), '[]'::jsonb)
    into v_exp
    from (select a.name, round(sum(l.debit - l.credit), 2) amount
          from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.accounts a on a.code = l.account
          where a.kind = 'expense' and e.business_date between date_trunc('month', today)::date and today
          group by a.code, a.name having sum(l.debit - l.credit) > 0
          order by 2 desc, a.name limit 5) x;

    -- What needs attention, most important first (at most 5).
    select count(*) into n from clinic_finance.shifts where status = 'submitted';
    if n > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'shift_review', 'section', 'shifts', 'count', n,
        'label', 'ورديات مستنية مراجعة', 'detail', n || ' وردية اتقفلت ومستنية مراجعة الجرد');
    end if;

    select count(*), coalesce(sum(amount), 0) into n, amt from clinic_finance.treasury_transfers where status = 'pending';
    if n > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'handover', 'section', 'shifts', 'count', n, 'amount', round(amt, 2),
        'label', 'تسليمات نقدية مستنية استلام', 'detail', 'استلم النقد فعليًا واعتمد التسليم للخزينة الرئيسية');
    end if;

    if (v_req ->> 'count')::integer > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'requests', 'section', 'requests', 'count', (v_req ->> 'count')::integer,
        'amount', (v_req -> 'amount'), 'label', 'طلبات صرف مستنية مراجعة',
        'detail', case when (v_req ->> 'older_than_day')::integer > 0 then (v_req ->> 'older_than_day') || ' منهم عدى عليهم أكتر من يوم' else 'كل طلب محتاج مراجعة شخص تاني' end);
    end if;

    select count(*), coalesce(sum(abs(difference)), 0) into n, amt from clinic_finance.cash_cases where status <> 'decided';
    if n > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'cash_cases', 'section', 'cases', 'count', n, 'amount', round(amt, 2),
        'label', 'فروق خزينة مفتوحة', 'detail', 'فروق جرد لسه ماتقفلش قرارها');
    end if;

    -- Same rule as the snapshot's «claim_tracking»: due > 0 and the follow-up / claim date has passed.
    select count(*), coalesce(sum(t.due), 0) into n, amt
    from (select clinic_finance.claim_due(c.id) due,
                 coalesce(f.due_date, (c.created_at at time zone 'Africa/Cairo')::date) due_date
          from clinic_finance.insurance_claims c
          left join lateral (select fu.due_date from clinic_finance.claim_followups fu where fu.claim_id = c.id order by fu.created_at desc, fu.id desc limit 1) f on true) t
    where t.due > 0 and t.due_date < today;
    if n > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'insurance_overdue', 'section', 'insurance', 'count', n, 'amount', round(amt, 2),
        'label', 'مطالبات تأمين متأخرة', 'detail', 'مستحقات عند جهات التأمين عدى معادها');
    end if;

    select count(*) filter (where status = 'pending'), today - max(to_date) into n, days_since from clinic_finance.bank_statements;
    if n > 0 or days_since > 7 then
      v_needs := v_needs || jsonb_build_object('kind', 'bank_reconcile', 'section', 'bank', 'count', n, 'days_since', days_since,
        'label', 'مطابقة البنك', 'detail', case when n > 0 then n || ' كشف بنك مستني مطابقة' else 'آخر كشف بنك متطابق من ' || days_since || ' يوم' end);
    end if;

    select coalesce(jsonb_agg(x order by o), '[]'::jsonb) into v_needs
    from jsonb_array_elements(v_needs) with ordinality t(x, o) where o <= 5;
  end if;

  if dues_ok then
    d := clinic_finance.doctor_accounts();
    select jsonb_build_object('amount', round(coalesce(sum((x ->> 'payable_now')::numeric), 0), 2),
                              'doctors', count(*) filter (where (x ->> 'payable_now')::numeric > 0))
    into v_dues from jsonb_array_elements(coalesce(d -> 'doctors', '[]'::jsonb)) x;
  end if;

  return jsonb_build_object(
    'generated_at', now(),
    'today', to_char(today, 'YYYY-MM-DD'),
    'can_review', reviewer,
    'cash_on_hand', v_cash,
    'today_collections', v_today,
    'doctor_dues_now', v_dues,
    'pending_requests', v_req,
    'collections_14d', v_14,
    'needs', v_needs,
    'expenses_month', v_exp);
end
$function$
