CREATE OR REPLACE FUNCTION public.clinic_finance_snapshot(p_from date, p_to date, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare v jsonb := clinic_finance.branch_scope_json(clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset)); me uuid := public.my_admin_id();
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
CREATE OR REPLACE FUNCTION clinic_finance.tax_month(p_month date, p_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare m date := date_trunc('month', p_month)::date; tt clinic_finance.tax_types%rowtype; due numeric; pap numeric; ppen numeric; liab numeric; withheld numeric;
begin
  if not (clinic_finance.allowed('create') or clinic_finance.allowed('review')) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode = '42501'; end if;
  select * into tt from clinic_finance.tax_types where code = p_type and active; if not found then raise exception 'نوع الضريبة غير متاح'; end if;
  select coalesce(sum(amount), 0) into due from clinic_people.tax_entries where month = m and tax_type = p_type;
  select coalesce(sum(case when b.status = 'approved' then p.amount end), 0), coalesce(sum(case when b.status = 'pending' then p.amount end), 0) into pap, ppen
    from clinic_finance.tax_payments p join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and p.tax_type = p_type;
  select coalesce(sum(l.credit - l.debit), 0) into liab from clinic_finance.lines l where l.account = tt.liability_account;
  withheld := case when p_type = 'salary_income' then (select coalesce(sum((payload->>'tax')::numeric), 0) from clinic_finance.business_requests where kind = 'payroll' and status = 'approved' and payload->>'month' = m::text) else 0 end;
  return jsonb_build_object('month', m, 'tax_type', p_type, 'tax_name', tt.name, 'liability_account', tt.liability_account, 'total_due', due, 'payroll_withheld', withheld, 'paid_approved', pap, 'paid_pending', ppen,
    'remaining', greatest(0, due - pap - ppen), 'liability_balance', liab,
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('person_id', p.id, 'code', p.code, 'full_name', p.full_name, 'amount', t.amount, 'taxable_base', t.taxable_base, 'reference', t.reference) order by p.full_name), '[]'::jsonb)
      from clinic_people.tax_entries t join clinic_people.people p on p.id = t.person_id where t.month = m and t.tax_type = p_type),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'amount', p.amount, 'reference', p.reference, 'note', p.note, 'created_at', p.created_at, 'status', b.status, 'review_note', b.review_note) order by p.created_at desc), '[]'::jsonb)
      from clinic_finance.tax_payments p join clinic_finance.business_requests b on b.id = p.request_id where p.month = m and p.tax_type = p_type));
end $function$
-- ---
CREATE OR REPLACE FUNCTION clinic_finance.insurance_month(p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare m date := date_trunc('month', p_month)::date; me_end date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  emp numeric; ctr numeric; pap numeric; ppen numeric; liab numeric; withheld numeric;
begin
  if not (clinic_finance.allowed('create') or clinic_finance.allowed('review')) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode = '42501'; end if;
  select coalesce(sum(employee_deduction), 0), coalesce(sum(center_share), 0) into emp, ctr from clinic_people.insurance_enrollments where started_on <= me_end and (stopped_on is null or stopped_on >= m);
  select coalesce(sum(case when b.status = 'approved' then p.amount end), 0), coalesce(sum(case when b.status = 'pending' then p.amount end), 0) into pap, ppen
    from clinic_finance.insurance_payments p join clinic_finance.business_requests b on b.id = p.request_id where p.month = m;
  select coalesce(sum(l.credit - l.debit), 0) into liab from clinic_finance.lines l where l.account = '2143';
  select coalesce(sum(amount), 0) into withheld from (select (payload->>'insurance')::numeric amount from clinic_finance.business_requests where kind = 'payroll' and status = 'approved' and payload->>'month' = m::text) x;
  return jsonb_build_object('month', m, 'employee_total', emp, 'center_total', ctr, 'total_due', emp + ctr, 'payroll_withheld', withheld,
    'paid_approved', pap, 'paid_pending', ppen, 'remaining', greatest(0, emp + ctr - pap - ppen), 'liability_balance', liab,
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('person_id', p.id, 'code', p.code, 'full_name', p.full_name, 'insurance_type', i.insurance_type, 'insurance_number', i.insurance_number,
        'employee_deduction', i.employee_deduction, 'center_share', i.center_share, 'started_on', i.started_on, 'stopped_on', i.stopped_on) order by p.full_name, i.insurance_type), '[]'::jsonb)
      from clinic_people.insurance_enrollments i join clinic_people.people p on p.id = i.person_id where i.started_on <= me_end and (i.stopped_on is null or i.stopped_on >= m)),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'amount', p.amount, 'reference', p.reference, 'note', p.note, 'created_at', p.created_at, 'status', b.status, 'review_note', b.review_note) order by p.created_at desc), '[]'::jsonb)
      from clinic_finance.insurance_payments p join clinic_finance.business_requests b on b.id = p.request_id where p.month = m));
end $function$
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
      select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.treasury_kind = 'main' and r.branch_id = public.write_branch_id() and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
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
end $function$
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
   where rg.treasury_kind = 'main' and rg.branch_id = public.write_branch_id() and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;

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
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.entity_claims_workspace(p_entity uuid DEFAULT NULL::uuid, p_from date DEFAULT (CURRENT_DATE - 31), p_to date DEFAULT CURRENT_DATE, p_term text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();fin boolean:=clinic_finance.allowed('view');manage boolean:=public.can_manage_contracting_entities();totals jsonb;begin
 if me is null or not(fin or manage) then raise exception 'لا تملك عرض مطالبات الجهات';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then raise exception 'اختر فترة لا تتجاوز سنة';end if;
 if fin then
 select jsonb_build_object('count',count(*),'patient',coalesce(sum((x.snapshot->>'patient_total')::numeric) filter(where not i.voided),0),'remaining',coalesce(sum(case when i.voided or ic.id is null then 0 else clinic_finance.claim_due(ic.id) end),0)) into totals
 from clinic_finance.entity_service_invoices x join clinic_finance.invoices i on i.id=x.invoice_id left join clinic_finance.insurance_claims ic on ic.invoice_id=i.id and ic.status<>'cancelled'
 where (clinic_finance.allowed('review') or x.created_by=me) and (p_entity is null or x.entity_id=p_entity) and x.service_date between p_from and p_to and (coalesce(p_term,'')='' or concat(x.snapshot->>'patient_name',' ',i.reference,' ',x.snapshot->>'medical_record_no') ilike '%'||p_term||'%');
 end if;
 return jsonb_build_object('totals',totals,'can_view',fin,'can_create',clinic_finance.allowed('create'),'can_review',clinic_finance.allowed('review'),'can_terms',manage or clinic_finance.allowed('review'),'me',me,
 'entities',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'category',category) order by name),'[]') from public.contracting_entities),
 'contracts',(select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'entity_id',c.entity_id,'contract_number',c.contract_number,'status',c.status,'billing_kind',c.booking_billing_kind,'terms',to_jsonb(t)) order by c.created_at desc),'[]') from public.contracting_entity_contracts c left join clinic_finance.entity_billing_terms t on t.contract_id=c.id where p_entity is null or c.entity_id=p_entity),
 'invoices',case when fin then(select coalesce(jsonb_agg(x order by s.service_date desc,s.reference),'[]') from(select jsonb_build_object('invoice_id',i.id,'reference',i.reference,'service_date',x.service_date,'snapshot',x.snapshot,'claim_id',c.id,'remaining',case when c.id is null then 0 else clinic_finance.claim_due(c.id) end,'batch_id',l.batch_id,'voided',i.voided) x,x.service_date,i.reference from clinic_finance.entity_service_invoices x join clinic_finance.invoices i on i.id=x.invoice_id left join clinic_finance.insurance_claims c on c.invoice_id=i.id and c.status<>'cancelled' left join clinic_finance.entity_claim_batch_lines l on l.claim_id=c.id and not l.released where (clinic_finance.allowed('review') or x.created_by=me) and (p_entity is null or x.entity_id=p_entity) and x.service_date between p_from and p_to and (coalesce(p_term,'')='' or concat(x.snapshot->>'patient_name',' ',i.reference,' ',x.snapshot->>'medical_record_no') ilike '%'||p_term||'%') order by x.service_date desc,i.reference limit 5001)s) else '[]'::jsonb end,
 'batches',case when fin then(select coalesce(jsonb_agg(x order by s.created_at desc),'[]') from(select to_jsonb(b)||jsonb_build_object('entity_name',e.name,'invoice_count',(select count(distinct invoice_id) from clinic_finance.entity_claim_batch_lines where batch_id=b.id),'amount',(select sum((snapshot->>'claimed_amount')::numeric) from clinic_finance.entity_claim_batch_lines where batch_id=b.id),'remaining',(select sum(clinic_finance.claim_due(claim_id)) from clinic_finance.entity_claim_batch_lines where batch_id=b.id)) x,b.created_at from clinic_finance.entity_claim_batches b join public.contracting_entities e on e.id=b.entity_id where (clinic_finance.allowed('review') or b.created_by=me) and (p_entity is null or b.entity_id=p_entity) and b.period_from<=p_to and b.period_to>=p_from order by b.created_at desc limit 500)s) else '[]'::jsonb end);
end $function$
-- ---
CREATE OR REPLACE FUNCTION public.insurance_claims_workspace(p_contract uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
 perform clinic_finance.require_access('view');
 return jsonb_build_object('claims',(select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'invoice_id',c.invoice_id,'reference',c.reference,'insurer',c.insurer,'amount',c.amount,'collected_amount',c.collected_amount,'remaining',c.amount-c.collected_amount,'status',c.status,'contract_id',c.contract_id,'insurance_plan_id',c.insurance_plan_id,'plan_name',p.name,'service_id',c.service_id,'service_name',s.name,'center_price',c.center_price,'contracted_price',c.contracted_price,'contractual_discount',c.contractual_discount,'patient_copay',c.patient_copay,'account_code',coalesce(c.receivable_account_code,'1121'),'created_at',c.created_at) order by c.created_at desc),'[]'::jsonb) from clinic_finance.insurance_claims c left join public.insurance_plans p on p.id=c.insurance_plan_id left join public.pricing_services s on s.id=c.service_id where c.status<>'cancelled' and (p_contract is null or c.contract_id=p_contract)));
end $function$
