-- Live dry-run (rolled back) of 20261210900000_doctor_own_case_rate.sql. The migration body verbatim between the markers, then on the
-- LIVE workspace with TEMPORARY rows only (a test doctor, patient, «جلسة» service, contract 60% / own 70%, agreement, executed order with
-- its doctor_fee journal row, a reception error report — inserted with session_replication_role = replica, cloned from real rows so every
-- NOT NULL / check is met). No real order is recomputed; nothing stays (ROLLBACK).
--   1 fee_rate on the temp order: whatsapp 60; doctor_referral with ANOTHER center referrer 60; with referrer = performer 70.
--   2 an accountant (real account, role accountant — else general_manager) files «تصحيح المصدر» from the report through
--     public.clinic_finance_corrections: impact / prepare without «الدكتور صاحب الحالة» refused; with it → sent, stored on the request.
--   3 the same accountant cannot approve it (maker ≠ checker).
--   4 a financial manager (another person) approves → booking referrer = the doctor (internal), fee 600 → 700, source_fix_fees 60 → 70,
--     a doctor_fee_source_fix entry Dr 5111 / Cr 2120 100 with the original dimensions.
-- Output: PASS / FAIL rows; ends with ROLLBACK.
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

create temp table ocr(step text, ok boolean, detail text) on commit drop;
grant all on ocr to authenticated, service_role;
do $$
declare ws uuid; acc_admin uuid; acc_uid uuid; fin_admin uuid; fin_uid uuid; t text := left(replace(gen_random_uuid()::text, '-', ''), 8);
  p_id uuid := gen_random_uuid(); p2_id uuid := gen_random_uuid(); pt_id uuid := gen_random_uuid(); sv_id uuid := gen_random_uuid(); c_id uuid := gen_random_uuid();
  ag_id uuid := gen_random_uuid(); a_id uuid := gen_random_uuid(); v_id uuid := gen_random_uuid(); o_id uuid := gen_random_uuid(); er_id uuid := gen_random_uuid();
  r jsonb; ok boolean; msg text; fx uuid; nf numeric; rates text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  -- the requester: an accountant (administrative role — no exclusion needed); else a general manager
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid from public.admins xr_a
   where xr_a.active and xr_a.role in ('accountant', 'general_manager') and xr_a.user_id is not null order by (xr_a.role = 'accountant') desc, xr_a.created_at, xr_a.id limit 1;
  if acc_admin is null then raise exception 'no accountant / general manager to file with'; end if;
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> acc_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve with'; end if;

  -- temporary rows, cloned from real ones (every NOT NULL met), triggers off while inserting
  set local session_replication_role = replica;
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(x) || jsonb_build_object('id', p_id, 'name', 'د. اختبار حي ' || t))).*
    from clinic_reception.providers x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(x) || jsonb_build_object('id', p2_id, 'name', 'د. اختبار حي 2 ' || t))).*
    from clinic_reception.providers x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.patients select (jsonb_populate_record(null::clinic_reception.patients, to_jsonb(x) || jsonb_build_object('id', pt_id, 'file_no', 'LT-' || t,
      'name', 'اختبار حي', 'phone', '', 'patient_id', null))).*
    from clinic_reception.patients x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(x) || jsonb_build_object('id', sv_id, 'code', 'LT-' || t,
      'name', 'جلسة اختبار حي'))).*
    from clinic_reception.services x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_finance.doctor_contracts select (jsonb_populate_record(null::clinic_finance.doctor_contracts, to_jsonb(x) || jsonb_build_object('id', c_id,
      'doctor_key', 'LT-' || t, 'rate', 60, 'own_patient_rate', 70, 'status', 'rejected', 'token', gen_random_uuid()))).*
    from clinic_finance.doctor_contracts x where x.fee_kind = 'percent' order by x.created_at, x.id limit 1;
  insert into clinic_reception.doctor_agreements select (jsonb_populate_record(null::clinic_reception.doctor_agreements, to_jsonb(x) || jsonb_build_object('id', ag_id,
      'provider_id', p_id, 'rate', 60, 'finance_contract_id', c_id))).*
    from clinic_reception.doctor_agreements x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.appointments select (jsonb_populate_record(null::clinic_reception.appointments, to_jsonb(x) || jsonb_build_object('id', a_id,
      'patient_id', pt_id, 'provider_id', p_id, 'service_id', sv_id, 'starts_at', now() - interval '2 hours', 'ends_at', now() - interval '1 hour', 'status', 'completed',
      'source', 'whatsapp', 'referrer_kind', null, 'referrer_provider_id', null, 'referrer_name', null, 'referrer_specialty', null, 'referrer_clinic', null,
      'referrer_phone', null, 'patient_owner_provider_id', null, 'cancel_reason', null))).*
    from clinic_reception.appointments x where x.workspace_id = ws and x.status = 'completed' order by x.id limit 1;
  insert into clinic_reception.visits overriding system value select (jsonb_populate_record(null::clinic_reception.visits, to_jsonb(x) || jsonb_build_object('id', v_id,
      'appointment_id', a_id, 'patient_id', pt_id, 'visit_no', 990000000 + floor(random() * 9000000)::int))).*
    from clinic_reception.visits x where x.workspace_id = ws order by x.id limit 1;
  insert into clinic_reception.orders select (jsonb_populate_record(null::clinic_reception.orders, to_jsonb(x) || jsonb_build_object('id', o_id,
      'visit_id', v_id, 'service_id', sv_id, 'provider_id', p_id, 'quantity', 1, 'price', 1000, 'discount', 0, 'net_revenue', 1000, 'doctor_fee', 600,
      'agreement_id', ag_id, 'status', 'completed'))).*
    from clinic_reception.orders x where x.workspace_id = ws and x.status = 'completed' and x.agreement_id is not null order by x.id limit 1;
  insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
    values (ws, 'doctor_fee', o_id, 'اختبار حي', jsonb_build_object('provider_id', p_id, 'order_id', o_id), acc_admin);
  insert into clinic_reception.error_reports(id, workspace_id, appointment_id, visit_id, kind, description, reported_by)
    values (er_id, ws, a_id, v_id, 'source', 'اختبار حي — الحالة حالة الدكتورة', acc_admin);
  set local session_replication_role = origin;

  -- 1) the rate
  rates := trim_scale(clinic_reception.fee_rate(o_id, c_id, 60))::text;
  update clinic_reception.appointments set source = 'doctor_referral', referrer_kind = 'internal', referrer_provider_id = p2_id, referrer_name = 'x' where id = a_id;
  rates := rates || ' / ' || trim_scale(clinic_reception.fee_rate(o_id, c_id, 60))::text;
  update clinic_reception.appointments set referrer_provider_id = p_id where id = a_id;
  rates := rates || ' / ' || trim_scale(clinic_reception.fee_rate(o_id, c_id, 60))::text;
  update clinic_reception.appointments set source = 'whatsapp', referrer_kind = null, referrer_provider_id = null, referrer_name = null where id = a_id;
  insert into ocr values ('1 fee_rate whatsapp / other doctor / own case', rates = '60 / 60 / 70', rates);

  -- 2-3) the accountant files it; cannot approve
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', acc_uid::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_corrections('prepare', jsonb_build_object('id', er_id, 'correction', 'source_fix', 'source', 'doctor_referral', 'reason', 'اختبار حي — يتراجع'), gen_random_uuid());
    ok := false; msg := 'accepted';
  exception when others then ok := sqlerrm like '%الدكتور صاحب الحالة%'; msg := sqlerrm; end;
  insert into ocr values ('2a prepare without the doctor refused', ok, msg);
  r := public.clinic_finance_corrections('impact', jsonb_build_object('id', er_id, 'correction', 'source_fix', 'source', 'doctor_referral', 'subject_id', a_id, 'case_provider_id', p_id), null);
  insert into ocr values ('2b impact shows the doctor', exists (select 1 from jsonb_array_elements(r->'lines') e where e->>'key' = 'case_doctor'), coalesce(r->>'lines', '-'));
  r := public.clinic_finance_corrections('prepare', jsonb_build_object('id', er_id, 'correction', 'source_fix', 'source', 'doctor_referral', 'reason', 'اختبار حي — يتراجع',
       'case_provider_id', p_id), gen_random_uuid());
  fx := nullif(r->>'correction_id', '')::uuid;
  begin perform public.clinic_finance_corrections('decide', jsonb_build_object('id', er_id, 'approve', true, 'note', 'اختبار'), gen_random_uuid()); ok := false; msg := 'approved';
  exception when others then ok := true; msg := sqlerrm; end;
  execute 'reset role';
  insert into ocr values ('2c prepare with the doctor → stored', r->>'status' = 'sent' and (select x.case_provider_id from clinic_reception.source_fixes x where x.id = fx) = p_id, coalesce(r::text, '-'));
  insert into ocr values ('3 the filer cannot approve', ok, msg);

  -- 4) a financial manager approves
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_corrections('decide', jsonb_build_object('id', er_id, 'approve', true, 'note', 'اختبار حي — يتراجع'), gen_random_uuid());
  execute 'reset role';
  select o.doctor_fee into nf from clinic_reception.orders o where o.id = o_id;
  insert into ocr values ('4a approved → referrer = the doctor', r->>'status' = 'approved' and exists (select 1 from clinic_reception.appointments a where a.id = a_id
      and a.source = 'doctor_referral' and a.referrer_kind = 'internal' and a.referrer_provider_id = p_id), coalesce(r::text, '-'));
  insert into ocr values ('4b fee 600 → 700 (source_fix_fees 60 → 70)', nf = 700 and exists (select 1 from clinic_reception.source_fix_fees f where f.order_id = o_id
      and f.old_fee = 600 and f.new_fee = 700 and f.old_rate = 60 and f.new_rate = 70), 'fee ' || coalesce(nf::text, '-'));
  insert into ocr values ('4c Dr 5111 / Cr 2120 100, original dimensions', exists (select 1 from clinic_reception.source_fix_fees f
      join clinic_reception.journal j on j.source = 'doctor_fee_source_fix' and j.source_id = f.id
     where f.order_id = o_id and j.dimensions = jsonb_build_object('provider_id', p_id, 'order_id', o_id)
       and exists (select 1 from clinic_reception.journal_lines l where l.entry_id = j.id and l.account = '5111' and l.debit = 100)
       and exists (select 1 from clinic_reception.journal_lines l where l.entry_id = j.id and l.account = '2120' and l.credit = 100)), 'order ' || o_id);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from ocr order by step;
do $$ begin if exists (select 1 from ocr where not ok) then raise exception 'doctor_own_case_rate live check failed'; end if; end $$;
rollback;
