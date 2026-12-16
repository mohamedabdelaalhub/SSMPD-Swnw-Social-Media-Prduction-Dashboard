-- «نسبة حالة الدكتور نفسه» على الجلسات + «الدكتور صاحب الحالة» في «تصحيح المصدر» (owner 2026-12-10, main chat, verbatim:
-- «نسبة 70% تتطبق على الجلسات كمان» · «نضيف في تصحيح المصدر خانة حالة الطبيب»). Case: a psychiatrist's own «جلسة علاج نفسي» cases,
-- corrected to «تحويل من دكتور» via «تصحيح المصدر», stayed at 60% because (1) fee_rate only knew source 'own_patient' and only «كشف»,
-- and (2) «تصحيح المصدر» had no field for the doctor whose case it is, so the booking's referrer stayed empty.
--
-- 1) clinic_reception.fee_rate (two exact anchors patched once each in the live body — md5(pg_get_functiondef) must start 77ee88f7;
--    the previous body is saved in clinic_reception.own_case_rate_saved_defs). The contract's own_patient_rate is used when:
--      the case is the performing doctor's own — EITHER source 'own_patient' with patient_owner_provider_id = the order's doctor (as before)
--      OR source 'doctor_referral' with a CENTER referrer (referrer_kind 'internal') whose referrer_provider_id = the order's doctor;
--    AND the executed service is not a «استشارة» / «متابعة»: coalesce(clinic_reception.consult_kind(service name), 'K') = 'K'.
--    «Sessions» rule chosen: consult_kind gives K (كشف), S (استشارة), F (متابعة) or NULL (anything else — sessions such as «جلسة علاج
--    نفسي», procedures, …). The owner said the rate applies to sessions too; the 2026-12-02 decision excluded استشارة / متابعة by name.
--    So K and NULL count, S and F keep the normal rate. (Open question for the owner: should non-session services she performs on her
--    own case — e.g. a test or a procedure that is not a «جلسة» — also count? Today: yes, everything except استشارة / متابعة.)
--    Unchanged: a referral by ANOTHER doctor, an external referrer, a contract without own_patient_rate, fixed-fee contracts → normal rate.
--    fee_rate is read by service_operation 'execute' (future executions) and by the refee of «تصحيح المصدر» (20261206560000).
--    Past executed orders change ONLY through an approved «تصحيح المصدر» (its refee posts Dr 5111 / Cr 2120 + a source_fix_fees row).
-- 2) «الدكتور صاحب الحالة» in «تصحيح المصدر»:
--    * clinic_reception.source_fixes.case_provider_id (nullable → clinic_reception.providers).
--    * the BASE decision function is rename-wrapped (clinic_reception.source_fix_before_refee → clinic_reception.source_fix_before_case_doctor;
--      a new clinic_reception.source_fix_before_refee takes its name). Why the base and not the outermost public function: the refee
--      wrapper (20261206560000) reads the fee rate BEFORE it calls the base and AFTER it returns, so the doctor must be written on the
--      booking exactly between the two — after the base approves, before the refee recalculates. The public chain
--      (age gate 20261206700000 → refee → base) is untouched and still runs in that order.
--      - 'request' with source 'doctor_referral' needs payload.case_provider_id (a provider of the same workspace; «اختار الدكتور صاحب
--        الحالة», hint case_doctor_required). Other sources ignore it. A request where the booking is ALREADY 'doctor_referral' is now
--        accepted when it sets a different center doctor than the booking has (before: «المصدر ده هو نفس المصدر الحالي»).
--      - 'approve': after the unchanged base approval, when the request carries a case doctor and its new source is 'doctor_referral',
--        the booking's referrer becomes that center doctor (referrer_kind 'internal', referrer_provider_id / name / specialty, exactly as
--        the booking's «تحويل من دكتور» → set_referrer stores it) + audit 'source_fix_case_doctor'. The refee then recalculates.
--      - 'case_doctors': the active doctors of the workspace for the screen's searchable list.
--      The doctor's name is appended to the request reason («— الدكتور صاحب الحالة: …») so the approver sees it in every inbox.
--    * public.clinic_finance_corrections (the accountant files «تصحيح المصدر» from a reception report) is rename-wrapped (previous kept as
--      clinic_reception.corrections_before_case_doctor): 'impact' / 'prepare' with source 'doctor_referral' need case_provider_id;
--      'prepare' stores it on the request; same-source 'doctor_referral' with a new case doctor is filed here (the previous function
--      refuses the same source); 'context' also returns case_doctors and the booking's current center referrer.
-- maker ≠ checker unchanged (no self-approval exception exists for source fixes; the owner's exception is for contracts only).
-- Nothing existing is removed. Rollback: supabase/rollbacks/20261210900000_doctor_own_case_rate.rollback.sql
-- Live dry-run (rolled back): tests/doctor-own-case-rate-live-rollback.sql
begin;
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
commit;
