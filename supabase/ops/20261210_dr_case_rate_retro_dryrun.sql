-- Owner 2026-12-10 (relayed by main chat): fix the 2 past own cases of the psychiatrist (provider 1ab4e8d2…) THROUGH THE WORKFLOW:
--   visit of appointment 4dcaf688… net 1,000 fee 600 → 700; appointment b98a06b2… net 800 fee 480 → 560; her walk-in case stays 600;
--   «المستحق للصرف دلوقتي» 1,680 → 1,860 (+100 / +80).
-- Steps, each as a real account with maker ≠ checker (no self-approval: the owner exception exists for contracts only):
--   A «تعديل العقد» (clinic_finance_doctor_command 'contract_revise', accountant) with own_patient_rate 70 on each of her contract rows
--     (4547a0c5… / 5737079f… / acf7d035…) still running after today, approved by a financial manager ('contract_review');
--   B «تصحيح المصدر» (clinic_reception_source_fix 'request', general manager): source stays «تحويل من دكتور», «الدكتور صاحب الحالة» = her;
--     approved by the financial manager → the booking's referrer = her, the refee (20261206560000) recalculates each executed order
--     (Dr 5111 / Cr 2120 for a higher fee + a source_fix_fees row);
--   C / D / E before / after per order, journal lines, source_fix_fees, and «المستحق للصرف دلوقتي» (public.clinic_reception_doctor_payout
--     'detail' → payable, exactly what reception-doctor-payout.js shows).
-- PASS only when the fees are 700 / 560 and «المستحق» is exactly 1,680 → 1,860.
-- KNOWN BLOCKER (read before running): a contract revise always starts AFTER today and creates a NEW contract row; the two executed orders
--   keep the agreement → contract row they were executed on (fee_rate reads that row), so step A cannot give them 70% and D / E are
--   expected to FAIL (60% stays) until the owner decides how a past case gets the own-case rate (see the PR / report). The script prints
--   which agreement / contract row each order uses so that decision is made on facts.
-- Output: ids (8-char prefixes) and amounts only — no patient names or phones.
-- DRY-RUN: applies the 20261210900000 migration body (verbatim) and everything above inside ONE transaction, then ROLLBACK.
begin;
set local lock_timeout = '5s';

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.fee_rate(uuid,uuid,numeric)') is null or to_regprocedure('clinic_reception.consult_kind(text)') is null
     or to_regprocedure('clinic_reception.source_fix_before_refee(uuid,text,jsonb)') is null
     or to_regprocedure('clinic_reception.source_fix_before_age_gate(uuid,text,jsonb)') is null
     or to_regprocedure('public.clinic_finance_corrections(text,jsonb,uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'referrer_provider_id') then
    raise exception 'طبّق مريض الدكتور نفسه (20261202230000) وتصحيح المصدر (20261206560000) وتعديلات الحسابات (20261206700000) الأول'; end if;
  if left(md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)), 8) <> '77ee88f7' then
    raise exception 'clinic_reception.fee_rate اتغيرت على السيرفر (md5 %) — راجع قبل التطبيق',
      md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)); end if;
end $$;

create table clinic_reception.own_case_rate_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.own_case_rate_saved_defs enable row level security;
revoke all on clinic_reception.own_case_rate_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 1) the rate
do $$
declare d text := pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure); p record; n int;
begin
  insert into clinic_reception.own_case_rate_saved_defs(name, def) values ('fee_rate', d);
  for p in select * from (values
      ('a.source = ''own_patient'' and a.patient_owner_provider_id = o.provider_id',
       '((a.source = ''own_patient'' and a.patient_owner_provider_id = o.provider_id) or (a.source = ''doctor_referral'' and a.referrer_kind = ''internal'' and a.referrer_provider_id = o.provider_id))'),
      ('clinic_reception.consult_kind(s.name) = ''K''',
       'coalesce(clinic_reception.consult_kind(s.name), ''K'') = ''K''')) x(a, b) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> 1 then raise exception 'fee_rate: السطر المتوقع موجود % مرة (لازم مرة واحدة): %', n, p.a; end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 2) «الدكتور صاحب الحالة»
alter table clinic_reception.source_fixes add column if not exists case_provider_id uuid references clinic_reception.providers(id);

-- the doctor sent by a screen (required for «تحويل من دكتور»)
create function clinic_reception.case_doctor_arg(p_workspace uuid, p jsonb) returns clinic_reception.providers
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v uuid; pr clinic_reception.providers%rowtype;
begin
  begin v := nullif(btrim(coalesce(p->>'case_provider_id', '')), '')::uuid;
  exception when others then raise exception 'اختار الدكتور صاحب الحالة من القايمة' using hint = 'case_doctor_required'; end;
  if v is null then raise exception 'اختار الدكتور صاحب الحالة (تحويل من دكتور)' using hint = 'case_doctor_required'; end if;
  select * into pr from clinic_reception.providers x where x.id = v and x.workspace_id = p_workspace;
  if not found then raise exception 'اختار الدكتور صاحب الحالة من القايمة' using hint = 'case_doctor_required'; end if;
  return pr;
end $$;
revoke all on function clinic_reception.case_doctor_arg(uuid, jsonb) from public, anon, authenticated;

create function clinic_reception.case_doctors(p_workspace uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'name', pr.name, 'department', pr.department) order by pr.name), '[]'::jsonb)
    from clinic_reception.providers pr where pr.workspace_id = p_workspace and pr.active $$;
revoke all on function clinic_reception.case_doctors(uuid) from public, anon, authenticated;

-- store the doctor on a request just filed (+ show it to the approver in the reason)
create function clinic_reception.source_fix_set_case_doctor(p_fix uuid, p_provider uuid) returns void
language sql security definer set search_path = pg_catalog, public as $$
  update clinic_reception.source_fixes x
     set case_provider_id = p_provider,
         reason = left(x.reason || ' — الدكتور صاحب الحالة: ' || (select pr.name from clinic_reception.providers pr where pr.id = p_provider), 300)
   where x.id = p_fix and x.status = 'pending' and x.new_source = 'doctor_referral' $$;
revoke all on function clinic_reception.source_fix_set_case_doctor(uuid, uuid) from public, anon, authenticated;

-- a request that keeps «تحويل من دكتور» and only sets the doctor (the base refuses the same source)
create function clinic_reception.source_fix_file_case_doctor(p_workspace uuid, p_appointment uuid, p_reason text, p_provider uuid, p_me uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap clinic_reception.appointments%rowtype; v_visit uuid; new_id uuid;
begin
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace for update;
  if not found then raise exception 'الزيارة مش موجودة'; end if;
  select id into v_visit from clinic_reception.visits where appointment_id = ap.id;
  if v_visit is null then raise exception 'الحجز ده لسه ما بقاش زيارة — عدّل مصدره من «تعديل الحجز»'; end if;
  if ap.status in ('cancelled', 'no_show') then raise exception 'الحجز ده ملغي'; end if;
  if ap.referrer_kind = 'internal' and ap.referrer_provider_id = p_provider then
    raise exception 'المصدر ده هو نفس المصدر الحالي — والدكتور ده متسجل عليها بالفعل'; end if;
  if exists (select 1 from clinic_reception.source_fixes where appointment_id = ap.id and status = 'pending') then
    raise exception 'فيه طلب تصحيح مستني الاعتماد على نفس الزيارة'; end if;
  insert into clinic_reception.source_fixes(workspace_id, appointment_id, visit_id, old_source, new_source, reason, suggestion, requested_by)
    values (p_workspace, ap.id, v_visit, ap.source, 'doctor_referral', left(p_reason, 300), clinic_reception.source_fix_suggest(ap.id), p_me) returning id into new_id;
  perform clinic_reception.source_fix_set_case_doctor(new_id, p_provider);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, p_me, 'source_fix_requested', ap.id, jsonb_build_object('request', new_id, 'from', ap.source, 'to', 'doctor_referral', 'reason', p_reason,
            'case_provider_id', p_provider, 'only_case_doctor', true));
  return new_id;
end $$;
revoke all on function clinic_reception.source_fix_file_case_doctor(uuid, uuid, text, uuid, uuid) from public, anon, authenticated;

alter function clinic_reception.source_fix_before_refee(uuid, text, jsonb) rename to source_fix_before_case_doctor;
revoke all on function clinic_reception.source_fix_before_case_doctor(uuid, text, jsonb) from public, anon, authenticated;

create function clinic_reception.source_fix_before_refee(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ws uuid := p_workspace; p jsonb := coalesce(p_payload, '{}'::jsonb); pr clinic_reception.providers%rowtype; me uuid; cur text; why text;
  r jsonb; fx clinic_reception.source_fixes%rowtype; ap clinic_reception.appointments%rowtype; rid uuid;
begin
  if ws is null then
    select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
    if ws is null then raise exception 'مساحة الاستقبال الحية مش موجودة'; end if;
  end if;
  if p_action = 'case_doctors' then
    perform clinic_reception.access(ws, 'view');
    return jsonb_build_object('doctors', clinic_reception.case_doctors(ws));
  end if;
  if p_action = 'request' and btrim(coalesce(p->>'source', '')) = 'doctor_referral' then
    pr := clinic_reception.case_doctor_arg(ws, p);
    select a.source into cur from clinic_reception.appointments a where a.id = nullif(p->>'appointment_id', '')::uuid and a.workspace_id = ws;
    if cur = 'doctor_referral' then
      me := clinic_reception.access(ws, 'book');
      why := btrim(coalesce(p->>'reason', ''));
      if length(why) < 3 then raise exception 'اكتب السبب (٣ حروف على الأقل)'; end if;
      rid := clinic_reception.source_fix_file_case_doctor(ws, nullif(p->>'appointment_id', '')::uuid, why, pr.id, me);
      return jsonb_build_object('id', rid, 'status', 'pending');
    end if;
    r := clinic_reception.source_fix_before_case_doctor(ws, p_action, p);
    perform clinic_reception.source_fix_set_case_doctor(nullif(r->>'id', '')::uuid, pr.id);
    return r;
  end if;
  if p_action is distinct from 'approve' then return clinic_reception.source_fix_before_case_doctor(ws, p_action, p); end if;

  select * into fx from clinic_reception.source_fixes where id = nullif(p->>'id', '')::uuid and workspace_id = ws;
  r := clinic_reception.source_fix_before_case_doctor(ws, p_action, p);   -- unchanged decision: role, maker ≠ checker, source, audit
  if r->>'status' = 'approved' and fx.case_provider_id is not null and fx.new_source = 'doctor_referral' then
    select * into ap from clinic_reception.appointments where id = fx.appointment_id for update;
    select * into pr from clinic_reception.providers where id = fx.case_provider_id;
    me := public.my_admin_id();
    update clinic_reception.appointments set referrer_kind = 'internal', referrer_provider_id = pr.id, referrer_name = pr.name,
      referrer_specialty = pr.department, referrer_clinic = null, referrer_phone = null, referrer_by = me, referrer_at = now() where id = ap.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'source_fix_case_doctor', ap.id, jsonb_build_object('request', fx.id, 'from_kind', ap.referrer_kind,
              'from_provider_id', ap.referrer_provider_id, 'from_name', ap.referrer_name, 'to_provider_id', pr.id));
    r := r || jsonb_build_object('case_provider_id', pr.id);
  end if;
  return r;
end $$;
revoke all on function clinic_reception.source_fix_before_refee(uuid, text, jsonb) from public, anon, authenticated;

-- the accountant's «تعديلات الحسابات»
alter function public.clinic_finance_corrections(text, jsonb, uuid) rename to corrections_before_case_doctor;
alter function public.corrections_before_case_doctor(text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.corrections_before_case_doctor(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); ws uuid; me uuid; r jsonb; pr clinic_reception.providers%rowtype;
  e clinic_reception.error_reports%rowtype; ap clinic_reception.appointments%rowtype; why text; imp jsonb; rid uuid; v_age int;
begin
  if p_action not in ('context', 'impact', 'prepare') then return clinic_reception.corrections_before_case_doctor(p_action, p_payload, p_token); end if;
  ws := nullif(p->>'workspace_id', '')::uuid;
  if ws is null then select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1; end if;
  if p_action = 'context' then
    r := clinic_reception.corrections_before_case_doctor(p_action, p_payload, p_token);
    select a.* into ap from clinic_reception.error_reports x join clinic_reception.appointments a on a.id = x.appointment_id
     where x.id = nullif(p->>'id', '')::uuid and x.workspace_id = ws;
    return r || jsonb_build_object('case_doctors', clinic_reception.case_doctors(ws),
      'case_provider_id', case when ap.referrer_kind = 'internal' then ap.referrer_provider_id end);
  end if;
  if p->>'correction' is distinct from 'source_fix' or btrim(coalesce(p->>'source', '')) <> 'doctor_referral' then
    return clinic_reception.corrections_before_case_doctor(p_action, p_payload, p_token);
  end if;
  pr := clinic_reception.case_doctor_arg(ws, p);
  if p_action = 'impact' then
    r := clinic_reception.corrections_before_case_doctor(p_action, p_payload, p_token);
    return jsonb_set(r, '{lines}', coalesce(r->'lines', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('key', 'case_doctor',
      'label', 'الدكتور صاحب الحالة', 'after', pr.name, 'note', 'لو هو نفس الدكتور اللي نفّذ الخدمة، أتعابه بتتحسب بنسبة «مريض الدكتور نفسه» لو في عقده')));
  end if;
  -- 'prepare'
  select a.* into ap from clinic_reception.error_reports x join clinic_reception.appointments a on a.id = x.appointment_id
   where x.id = nullif(p->>'id', '')::uuid and x.workspace_id = ws;
  if ap.source is distinct from 'doctor_referral' then
    r := clinic_reception.corrections_before_case_doctor(p_action, p_payload, p_token);
    perform clinic_reception.source_fix_set_case_doctor(nullif(r->>'correction_id', '')::uuid, pr.id);
    return r;
  end if;
  -- already «تحويل من دكتور»: only the doctor is set — the same checks and records as the previous 'prepare'
  me := public.my_admin_id();
  if me is null or not clinic_reception.correction_staff() or not (clinic_finance.allowed('view') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الشاشة دي للحسابات بس' using errcode = '42501'; end if;
  if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
  select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid and workspace_id = ws for update;
  if not found then raise exception 'البلاغ مش موجود'; end if;
  if e.status <> 'open' then raise exception 'البلاغ ده اتبعت أو اتقفل قبل كده'; end if;
  why := btrim(coalesce(p->>'reason', ''));
  if length(why) < 5 then raise exception 'اكتب سبب التعديل (5 حروف على الأقل)'; end if;
  imp := clinic_reception.correction_impact(ws, 'source_fix', e.appointment_id, p);
  v_age := clinic_reception.correction_age_days('source_fix', e.appointment_id);
  rid := clinic_reception.source_fix_file_case_doctor(ws, e.appointment_id, why, pr.id, me);
  update clinic_reception.error_reports
     set status = 'sent', correction_kind = 'source_fix', correction_id = rid, settle = null, reason = left(why, 500), impact = imp,
         needs_owner = coalesce(v_age, 0) > 30, handled_by = me, handled_at = now(),
         history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'prepared', 'kind', 'source_fix', 'id', rid, 'note', why))
   where id = e.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (ws, me, 'correction_prepared', e.appointment_id, jsonb_build_object('report', e.id, 'kind', 'source_fix', 'request', rid, 'impact', imp,
            'settle', null, 'age_days', v_age, 'case_provider_id', pr.id));
  return jsonb_build_object('id', e.id, 'status', 'sent', 'correction_id', rid, 'needs_owner', coalesce(v_age, 0) > 30, 'impact', imp);
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

create temp table rr(n serial, step text, ok boolean, detail text) on commit drop;
grant all on rr to authenticated, service_role;
grant usage, select on sequence rr_n_seq to authenticated, service_role;
do $rr$
declare
  ws uuid; prov uuid; dkey text; c_ids uuid[]; a1 uuid; a2 uuid; o1 uuid; o2 uuid; o record; c record; n int;
  req_admin uuid; req_uid uuid; fin_admin uuid; fin_uid uuid; mk_admin uuid; mk_uid uuid;
  pay_before numeric; pay_after numeric; r jsonb; f1 uuid; f2 uuid; rev_ids uuid[] := '{}'; rid uuid; tmr date := (now() at time zone 'Africa/Cairo')::date + 1;
  fee_before numeric[] := '{}'; fee_after numeric[] := '{}'; lnk text := '';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  -- the doctor and her rows, by id prefix only (no names in the output) — exactly the expected rows or stop
  select count(*), min(p.id::text)::uuid, min(p.doctor_key) into n, prov, dkey from clinic_reception.providers p where p.id::text like '1ab4e8d2%';
  if n <> 1 then raise exception 'provider 1ab4e8d2…: % rows (expected 1)', n; end if;
  select array_agg(x.id order by x.id::text) into c_ids from clinic_finance.doctor_contracts x
   where x.id::text like '4547a0c5%' or x.id::text like '5737079f%' or x.id::text like 'acf7d035%';
  if coalesce(array_length(c_ids, 1), 0) <> 3 then raise exception 'contracts 4547a0c5 / 5737079f / acf7d035: % rows (expected 3)', coalesce(array_length(c_ids, 1), 0); end if;
  if exists (select 1 from clinic_finance.doctor_contracts x where x.id = any(c_ids) and (x.fee_kind <> 'percent' or x.rate <> 60 or x.own_patient_rate is not null or x.doctor_key is distinct from dkey)) then
    raise exception 'the 3 contracts are not «percent 60, own_patient_rate empty» of this doctor'; end if;
  select count(*), min(a.id::text)::uuid into n, a1 from clinic_reception.appointments a where a.id::text like '4dcaf688%';
  if n <> 1 then raise exception 'appointment 4dcaf688…: % rows', n; end if;
  select count(*), min(a.id::text)::uuid into n, a2 from clinic_reception.appointments a where a.id::text like 'b98a06b2%';
  if n <> 1 then raise exception 'appointment b98a06b2…: % rows', n; end if;
  if exists (select 1 from clinic_reception.appointments a where a.id in (a1, a2) and (a.source <> 'doctor_referral' or a.referrer_kind is not null or a.workspace_id <> ws))
     or (select count(*) from clinic_reception.source_fixes x where x.appointment_id in (a1, a2) and x.status = 'approved' and x.old_source = 'whatsapp' and x.new_source = 'doctor_referral') <> 2
     or exists (select 1 from clinic_reception.source_fixes x where x.appointment_id in (a1, a2) and x.status = 'pending')
     or exists (select 1 from clinic_reception.source_fix_fees f join clinic_reception.source_fixes x on x.id = f.fix_id where x.appointment_id in (a1, a2)) then
    raise exception 'the 2 visits are not «doctor_referral, no referrer, one approved whatsapp→doctor_referral fix, no fee rows, nothing pending»'; end if;
  -- one completed order of this doctor per visit: net 1,000 fee 600 / net 800 fee 480
  select count(*), min(oo.id::text)::uuid into n, o1 from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id
   where v.appointment_id = a1 and oo.status = 'completed' and oo.provider_id = prov;
  if n <> 1 then raise exception 'visit of 4dcaf688: % completed orders of the doctor', n; end if;
  select count(*), min(oo.id::text)::uuid into n, o2 from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id
   where v.appointment_id = a2 and oo.status = 'completed' and oo.provider_id = prov;
  if n <> 1 then raise exception 'visit of b98a06b2: % completed orders of the doctor', n; end if;
  for o in select oo.id, oo.doctor_fee, coalesce(oo.net_revenue, round(oo.price * oo.quantity * (1 - oo.discount / 100), 2)) net, ag.id ag, ag.rate, ag.valid_from, ag.valid_to,
                  ag.finance_contract_id, v.visit_no, s.name svc
             from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id
             join clinic_reception.services s on s.id = oo.service_id where oo.id in (o1, o2) order by v.visit_no loop
    fee_before := fee_before || o.doctor_fee;
    select x.id, x.status, x.valid_from, x.valid_to, x.own_patient_rate into c from clinic_finance.doctor_contracts x where x.id = o.finance_contract_id;
    lnk := lnk || format('visit %s order %s: net %s fee %s rate %s · agreement %s (%s → %s) → contract %s (%s, %s → %s, own %s) · consult_kind %s; ',
      o.visit_no, left(o.id::text, 8), o.net, o.doctor_fee, o.rate, left(o.ag::text, 8), o.valid_from, o.valid_to, left(c.id::text, 8), c.status, c.valid_from, c.valid_to,
      coalesce(c.own_patient_rate::text, '—'), coalesce(clinic_reception.consult_kind(o.svc), 'NULL (جلسة)'));
  end loop;
  insert into rr(step, ok, detail) values ('0 rows found (ids by prefix)', (select array_agg(x order by x) from unnest(fee_before) x) = array[480, 600]::numeric[], lnk);

  -- the people (real accounts, maker ≠ checker everywhere)
  select xr_g.id, xr_g.user_id into req_admin, req_uid from public.admins xr_g
   where xr_g.active and xr_g.role = 'general_manager' and xr_g.user_id is not null order by xr_g.created_at, xr_g.id limit 1;
  if req_admin is null then raise exception 'no general manager to file the source fixes'; end if;
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> req_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve'; end if;
  select xr_c.id, xr_c.user_id into mk_admin, mk_uid from public.admins xr_c
   where xr_c.active and xr_c.role = 'accountant' and xr_c.user_id is not null and xr_c.id not in (req_admin, fin_admin) order by xr_c.created_at, xr_c.id limit 1;
  if mk_admin is null then raise exception 'no accountant to file the contract revise'; end if;

  -- «المستحق للصرف دلوقتي» before (the desk's RPC)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_before := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';

  -- A) the contract: «تعديل العقد» with own_patient_rate 70 on every row still running after today (the revise starts tomorrow at the earliest)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mk_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mk_uid::text, true);
  -- the contract rows are read as the owner of this script (the signed-in account has no table rights); only the command runs as it
  for c in select x.* from clinic_finance.doctor_contracts x where x.id = any(c_ids) and x.status = 'active' and x.valid_to >= tmr order by x.id loop
    execute 'set local role authenticated';
    rid := public.clinic_finance_doctor_command('contract_revise', jsonb_build_object('supersedes', c.id, 'from', tmr, 'to', c.valid_to, 'fee_kind', 'percent', 'rate', c.rate,
             'own_patient_rate', 70, 'basis', c.basis, 'base_scope', c.base_scope, 'deduction', c.deduction, 'refund_policy', 'proportional_revenue',
             'reference', 'dry-run own case 70', 'note', 'نسبة حالة الدكتور 70'), gen_random_uuid());
    execute 'reset role';
    rev_ids := rev_ids || rid;
  end loop;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  foreach rid in array rev_ids loop
    perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', rid, 'approve', true, 'note', 'dry-run اعتماد'), gen_random_uuid());
  end loop;
  execute 'reset role';
  insert into rr(step, ok, detail) values ('A contract revise filed + approved (maker ≠ checker)', coalesce(array_length(rev_ids, 1), 0) > 0
    and not exists (select 1 from clinic_finance.doctor_contracts x where x.id = any(rev_ids) and (x.status <> 'active' or x.own_patient_rate is distinct from 70)),
    'revised rows: ' || coalesce((select string_agg(left(x.supersedes::text, 8) || '→' || left(x.id::text, 8) || ' from ' || x.valid_from, ', ') from clinic_finance.doctor_contracts x where x.id = any(rev_ids)), 'none (no row runs after today)')
    || ' · fee_rate now for the 2 orders: ' || (select string_agg(clinic_reception.fee_rate(oo.id, ag.finance_contract_id, ag.rate)::text, ' / ' order by oo.id = o2)
      from clinic_reception.orders oo join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id where oo.id in (o1, o2)) || ' (orders keep the contract they were executed on)');

  -- B) «تصحيح المصدر»: same source + «الدكتور صاحب الحالة» = the doctor, filed by the general manager, approved by the financial manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  f1 := (public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', a1, 'source', 'doctor_referral', 'case_provider_id', prov,
          'reason', 'الحالة حالة الدكتورة نفسها (قرار المالك 2026-12-10)'))->>'id')::uuid;
  f2 := (public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', a2, 'source', 'doctor_referral', 'case_provider_id', prov,
          'reason', 'الحالة حالة الدكتورة نفسها (قرار المالك 2026-12-10)'))->>'id')::uuid;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', f1, 'note', 'اعتماد حالة الدكتورة'));
  insert into rr(step, ok, detail) values ('B1 visit 4dcaf688 approved', r->>'status' = 'approved', coalesce(r->>'fees', '[]'));
  r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', f2, 'note', 'اعتماد حالة الدكتورة'));
  insert into rr(step, ok, detail) values ('B2 visit b98a06b2 approved', r->>'status' = 'approved', coalesce(r->>'fees', '[]'));
  execute 'reset role';

  -- C) before / after per order: doctor_fee, the new journal lines, source_fix_fees
  for o in select oo.id, oo.doctor_fee from clinic_reception.orders oo where oo.id in (o1, o2) order by oo.id = o2 loop
    fee_after := fee_after || o.doctor_fee;
    insert into rr(step, ok, detail) select 'C order ' || left(o.id::text, 8), true,
      'fee now ' || o.doctor_fee || ' · source_fix_fees: ' || coalesce((select string_agg(format('%s→%s rate %s→%s', f.old_fee, f.new_fee, f.old_rate, f.new_rate), '; ')
        from clinic_reception.source_fix_fees f where f.order_id = o.id), 'none') || ' · journal: ' || coalesce((select string_agg(format('%s Dr %s %s / Cr %s %s', j.source,
        dl.account, dl.debit, cl.account, cl.credit), '; ') from clinic_reception.source_fix_fees f join clinic_reception.journal j on j.source_id = f.id
        join clinic_reception.journal_lines dl on dl.entry_id = j.id and dl.debit > 0 join clinic_reception.journal_lines cl on cl.entry_id = j.id and cl.credit > 0
        where f.order_id = o.id), 'none');
  end loop;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_after := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';
  insert into rr(step, ok, detail) values ('D fees 600 / 480 → 700 / 560', (select array_agg(x order by x) from unnest(fee_after) x) = array[560, 700]::numeric[], array_to_string(fee_before, ' / ') || ' → ' || array_to_string(fee_after, ' / '));
  insert into rr(step, ok, detail) values ('E «المستحق للصرف دلوقتي» 1,680 → 1,860', pay_before = 1680 and pay_after = 1860, pay_before || ' → ' || pay_after);
end $rr$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from rr order by n;
rollback;
