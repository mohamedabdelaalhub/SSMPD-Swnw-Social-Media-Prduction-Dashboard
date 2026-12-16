-- Owner 2026-12-10, option ج: «العقد الجديد بنسبة 70% يتطبق بأثر رجعي على كل حالات الشهر». Her 2 own cases this month, through the
-- normal workflow (maker ≠ checker everywhere, no self-approval):
--   visit 457 order 5ee4bb54… net 1,000 fee 600 → 700 (+100); visit 464 order 65b920d6… net 800 fee 480 → 560 (+80); both on agreement
--   80762a28… → contract 4547a0c5… (active 2026-11-09 → 2027-12-31, own rate empty); her walk-in visit 456 stays 600.
--   «المستحق للصرف دلوقتي» (public.clinic_reception_doctor_payout 'detail' → payable, the desk screen) must go 1,680 → 1,860.
-- Order of the steps (either order reaches the same fees; this one is the natural one):
--   A «تصحيح المصدر» (20261210900000): source stays «تحويل من دكتور» + «الدكتور صاحب الحالة» = her — filed by a general manager, approved
--     by a financial manager → the booking's referrer = her. Its refee changes nothing yet (her contract has no own rate: 60 → 60).
--   B «تطبيق نسبة حالة الدكتور بأثر رجعي» (20261210910000) on contract 4547a0c5…, 70%, from the 1st of this month — filed by an accountant,
--     approved by a financial manager → only her own cases of that contract this month are re-feed (Dr 5111 / Cr 2120); a case already in
--     a doctor payout is listed apart under «paid_out» (its extra stays owed and goes into the next payout).
-- All reads of ids / contract rows are done as the script owner BEFORE any `set local role` (the signed-in role has no table rights).
-- Output: ids (8-char prefixes) and amounts only — no patient names or phones. PASS only if every row passes.
-- DRY-RUN: applies BOTH migration bodies verbatim (20261210900000 then 20261210910000) and the steps in ONE transaction, then ROLLBACK.
begin;
set local lock_timeout = '5s';

-- >>> body 1 >>>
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
-- <<< body 1 <<<

-- >>> body 2 >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.own_case_retro_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.own_case_rate_saved_defs') is null then raise exception 'طبّق 20261210900000_doctor_own_case_rate الأول'; end if;
  if left(md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)), 8) <> '30c7653c' then
    raise exception 'clinic_reception.fee_rate اتغيرت على السيرفر (md5 %) — راجع قبل التطبيق',
      md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)); end if;
end $$;

create table clinic_finance.own_case_retro_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.own_case_retro_saved_defs enable row level security;
revoke all on clinic_finance.own_case_retro_saved_defs from public, anon, authenticated;

create table if not exists clinic_finance.own_case_rate_retro (   -- kept by the rollback (records)
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references clinic_finance.doctor_contracts(id),
  doctor_key text not null,
  rate numeric(8,4) not null check (rate between 0 and 100),
  effective_from date not null,
  reason text not null check (length(btrim(reason)) between 5 and 300),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid not null references public.admins(id),
  requested_at timestamptz not null default now(),
  token uuid,
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text check (review_note is null or length(review_note) <= 300),
  result jsonb,
  own_case_orders uuid[],
  unique (requested_by, token));
alter table clinic_finance.own_case_rate_retro add column if not exists own_case_orders uuid[];
create unique index if not exists own_case_rate_retro_one_live on clinic_finance.own_case_rate_retro(contract_id) where status in ('pending', 'approved');
alter table clinic_finance.own_case_rate_retro enable row level security;
revoke all on clinic_finance.own_case_rate_retro from public, anon, authenticated;

create table if not exists clinic_reception.own_case_retro_fees (
  id uuid primary key default gen_random_uuid(),
  retro_id uuid not null references clinic_finance.own_case_rate_retro(id),
  order_id uuid not null,
  workspace_id uuid not null,
  old_rate numeric not null, new_rate numeric not null,
  old_fee numeric(14,2) not null, new_fee numeric(14,2) not null,
  receivable numeric(14,2) not null default 0,
  paid_out text,
  created_by uuid not null, created_at timestamptz not null default now(),
  unique (retro_id, order_id));
alter table clinic_reception.own_case_retro_fees enable row level security;
revoke all on clinic_reception.own_case_retro_fees from public, anon, authenticated;

-- the approved retro rate of a contract for an execution time (null = none)
create function clinic_finance.own_case_retro_rate(p_contract uuid, p_at timestamptz) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.rate from clinic_finance.own_case_rate_retro r
   where r.contract_id = p_contract and r.status = 'approved'
     and r.effective_from <= (coalesce(p_at, now()) at time zone 'Africa/Cairo')::date
   limit 1 $$;
revoke all on function clinic_finance.own_case_retro_rate(uuid, timestamptz) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ fee_rate
do $$
declare d text := pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure); p record; n int;
begin
  insert into clinic_finance.own_case_retro_saved_defs(name, def) values ('fee_rate', d);
  for p in select * from (values
      ('select c.own_patient_rate', 'select coalesce(c.own_patient_rate, clinic_finance.own_case_retro_rate(c.id, o.completed_at))'),
      ('c.own_patient_rate is not null), p_rate)', 'coalesce(c.own_patient_rate, clinic_finance.own_case_retro_rate(c.id, o.completed_at)) is not null), p_rate)')) x(a, b) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> 1 then raise exception 'fee_rate: السطر المتوقع موجود % مرة (لازم مرة واحدة): %', n, p.a; end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ helpers
-- a pending / approved doctor payout already covers this order's case → 'approved' / 'pending' (null = not paid out)
create function clinic_finance.own_case_order_paid_out(p_order uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select q.status from clinic_reception.invoices i
    join clinic_finance.desk_payout_rx k on k.rx_invoice_id = i.id
    join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status in ('pending', 'approved')
   where i.order_id = p_order
  union all
  select q.status from clinic_reception.invoices i
    join clinic_finance.doctor_payout_invoices k on k.invoice_id = i.finance_invoice_id
    join clinic_finance.doctor_payouts q on q.id = k.payout_id and q.status in ('pending', 'approved')
   where i.order_id = p_order
  order by 1 limit 1 $$;
revoke all on function clinic_finance.own_case_order_paid_out(uuid) from public, anon, authenticated;

-- the executed orders of the contract from a day on, with a posted doctor fee
create function clinic_finance.own_case_retro_orders(p_contract uuid, p_from date)
returns table(order_id uuid, workspace_id uuid, doctor_fee numeric, agreement_rate numeric, executed_on date, rate_now numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id, o.workspace_id, coalesce(o.doctor_fee, 0), ag.rate, (o.completed_at at time zone 'Africa/Cairo')::date,
         clinic_reception.fee_rate(o.id, ag.finance_contract_id, ag.rate)
    from clinic_reception.orders o join clinic_reception.doctor_agreements ag on ag.id = o.agreement_id
   where ag.finance_contract_id = p_contract and o.status = 'completed' and o.completed_at is not null
     and (o.completed_at at time zone 'Africa/Cairo')::date between p_from and (now() at time zone 'Africa/Cairo')::date
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'doctor_fee' and j.source_id = o.id) $$;
revoke all on function clinic_finance.own_case_retro_orders(uuid, date) from public, anon, authenticated;

-- the cases the request marks as the doctor's own (see the header) — raises on the first invalid one
create function clinic_finance.own_case_retro_check_orders(p_contract uuid, p_from date, p_orders uuid[]) returns void
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare oid uuid; o record;
begin
  if p_orders is null then return; end if;
  if cardinality(p_orders) > 200 then raise exception 'الحالات كتير — 200 بالكتير في الطلب'; end if;
  if cardinality(p_orders) <> (select count(distinct x) from unnest(p_orders) x) then raise exception 'فيه حالة متكررة في القايمة'; end if;
  foreach oid in array p_orders loop
    select oo.id, oo.provider_id, a.id ap, a.source, a.referrer_kind, a.referrer_provider_id into o
      from clinic_reception.orders oo
      join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id and ag.finance_contract_id = p_contract and ag.provider_id = oo.provider_id
      join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
     where oo.id = oid and oo.status = 'completed' and oo.completed_at is not null
       and (oo.completed_at at time zone 'Africa/Cairo')::date between p_from and (now() at time zone 'Africa/Cairo')::date
       and exists (select 1 from clinic_reception.journal j where j.workspace_id = oo.workspace_id and j.source = 'doctor_fee' and j.source_id = oo.id);
    if o.id is null then raise exception 'الحالة % مش من حالات العقد ده المنفذة في الفترة دي', left(oid::text, 8); end if;
    if o.source is distinct from 'doctor_referral' then
      raise exception 'الحالة % مصدرها مش «تحويل من دكتور» — صحّح المصدر الأول من «تصحيح المصدر»', left(oid::text, 8); end if;
    if o.referrer_kind is not null and not (o.referrer_kind = 'internal' and o.referrer_provider_id = o.provider_id) then
      raise exception 'الحالة % متسجل عليها محوِّل تاني', left(oid::text, 8); end if;
  end loop;
end $$;
revoke all on function clinic_finance.own_case_retro_check_orders(uuid, date, uuid[]) from public, anon, authenticated;

-- mark them: the performing doctor becomes the booking's center referrer (only where not already), audited under the request
create function clinic_finance.own_case_retro_mark(p_request uuid, p_orders uuid[], p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x record; outv jsonb := '[]'::jsonb;
begin
  for x in select oo.id oid, oo.workspace_id, a.id ap, pr.id pid, pr.name, pr.department
             from unnest(coalesce(p_orders, '{}'::uuid[])) u(id) join clinic_reception.orders oo on oo.id = u.id
             join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
             join clinic_reception.providers pr on pr.id = oo.provider_id
            where a.referrer_kind is null loop
    update clinic_reception.appointments set referrer_kind = 'internal', referrer_provider_id = x.pid, referrer_name = x.name, referrer_specialty = x.department,
      referrer_clinic = null, referrer_phone = null, referrer_by = p_me, referrer_at = now() where id = x.ap;
    if p_me is not null then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (x.workspace_id, p_me, 'own_case_retro_referrer', x.ap, jsonb_build_object('retro', p_request, 'order_id', x.oid, 'to_provider_id', x.pid));
    end if;
    outv := outv || jsonb_build_object('order_id', x.oid, 'appointment_id', x.ap);
  end loop;
  return outv;
end $$;
revoke all on function clinic_finance.own_case_retro_mark(uuid, uuid[], uuid) from public, anon, authenticated;

-- the executed «تحويل من دكتور» cases of the contract with no referrer yet (the checkboxes of the form)
create function clinic_finance.own_case_retro_candidates(p_contract uuid, p_from date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('order_id', oo.id, 'executed_on', (oo.completed_at at time zone 'Africa/Cairo')::date, 'visit_no', v.visit_no,
           'service', coalesce(oo.snapshot->>'name', s.name), 'fee', oo.doctor_fee) order by oo.completed_at), '[]'::jsonb)
    from clinic_reception.orders oo
    join clinic_reception.doctor_agreements ag on ag.id = oo.agreement_id and ag.finance_contract_id = p_contract and ag.provider_id = oo.provider_id
    join clinic_reception.visits v on v.id = oo.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
    left join clinic_reception.services s on s.id = oo.service_id
   where oo.status = 'completed' and oo.completed_at is not null
     and (oo.completed_at at time zone 'Africa/Cairo')::date between p_from and (now() at time zone 'Africa/Cairo')::date
     and a.source = 'doctor_referral' and a.referrer_kind is null
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = oo.workspace_id and j.source = 'doctor_fee' and j.source_id = oo.id) $$;
revoke all on function clinic_finance.own_case_retro_candidates(uuid, date) from public, anon, authenticated;

-- what an approval WOULD change (computed inside a sub-transaction that is always rolled back)
create function clinic_finance.own_case_retro_preview(p_contract uuid, p_rate numeric, p_from date, p_request uuid, p_orders uuid[] default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pre jsonb := '{}'::jsonb; outv jsonb := '[]'::jsonb; x record; nf numeric; me uuid := public.my_admin_id();
begin
  for x in select * from clinic_finance.own_case_retro_orders(p_contract, p_from) loop
    pre := pre || jsonb_build_object(x.order_id::text, jsonb_build_object('fee', x.doctor_fee, 'rate', x.rate_now));
  end loop;
  if pre = '{}'::jsonb then return outv; end if;
  begin
    perform clinic_finance.own_case_retro_mark(p_request, p_orders, null);
    if p_request is not null then
      update clinic_finance.own_case_rate_retro set status = 'approved' where id = p_request;
    else
      insert into clinic_finance.own_case_rate_retro(contract_id, doctor_key, rate, effective_from, reason, status, requested_by)
        select c.id, c.doctor_key, p_rate, p_from, 'معاينة فقط', 'approved', me from clinic_finance.doctor_contracts c where c.id = p_contract;
    end if;
    for x in select * from clinic_finance.own_case_retro_orders(p_contract, p_from) loop
      if (pre->(x.order_id::text)->>'rate')::numeric is distinct from x.rate_now and coalesce((pre->(x.order_id::text)->>'rate')::numeric, 0) > 0 then
        nf := round((pre->(x.order_id::text)->>'fee')::numeric * 100 / (pre->(x.order_id::text)->>'rate')::numeric * x.rate_now / 100, 2);
        outv := outv || jsonb_build_object('order_id', x.order_id, 'executed_on', x.executed_on, 'old_rate', (pre->(x.order_id::text)->>'rate')::numeric,
          'new_rate', x.rate_now, 'old_fee', (pre->(x.order_id::text)->>'fee')::numeric, 'new_fee', nf, 'diff', nf - (pre->(x.order_id::text)->>'fee')::numeric,
          'paid_out', clinic_finance.own_case_order_paid_out(x.order_id), 'marked', x.order_id = any(coalesce(p_orders, '{}'::uuid[])));
      end if;
    end loop;
    raise exception using errcode = 'P0099', message = 'preview rollback';
  exception when sqlstate 'P0099' then null;
  end;
  return outv;
end $$;
revoke all on function clinic_finance.own_case_retro_preview(uuid, numeric, date, uuid, uuid[]) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the RPC
create function public.clinic_finance_own_case_retro(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid; c clinic_finance.doctor_contracts%rowtype; rq clinic_finance.own_case_rate_retro%rowtype;
  today date := (now() at time zone 'Africa/Cairo')::date; v_from date; v_rate numeric; why text; note text; approval boolean;
  pre jsonb := '{}'::jsonb; x record; y jsonb; base numeric; new_fee numeric; diff numeric; liab numeric; p1 numeric; p2 numeric; fid uuid; dims jsonb;
  fees jsonb := '[]'::jsonb; paid jsonb := '[]'::jsonb; po text; total numeric := 0; v_id uuid; v_orders uuid[]; marked jsonb := '[]'::jsonb;
begin
  if p_action = 'list' then
    me := clinic_finance.require_access('view');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p->>'contract_id', '')::uuid;
    if not found then raise exception 'العقد مش موجود'; end if;
    select * into rq from clinic_finance.own_case_rate_retro where contract_id = c.id and status = 'pending';
    return jsonb_build_object('contract_id', c.id, 'today', today, 'min_from', greatest(date_trunc('month', today)::date, c.valid_from),
      'can_request', clinic_finance.allowed('create') and c.status = 'active' and c.fee_kind = 'percent' and c.own_patient_rate is null
                     and not exists (select 1 from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status in ('pending', 'approved')),
      'can_review', clinic_finance.allowed('review'), 'me', me, 'owner_override', clinic_finance.is_owner_override(),
      'candidates', clinic_finance.own_case_retro_candidates(c.id, greatest(date_trunc('month', today)::date, c.valid_from)),
      'pending', case when rq.id is not null then jsonb_build_object('id', rq.id, 'rate', rq.rate, 'effective_from', rq.effective_from, 'reason', rq.reason,
                   'requested_by', rq.requested_by, 'requested_by_name', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = rq.requested_by),
                   'requested_at', rq.requested_at, 'mine', rq.requested_by = me, 'own_case_orders', to_jsonb(coalesce(rq.own_case_orders, '{}'::uuid[])),
                   'orders', clinic_finance.own_case_retro_preview(c.id, rq.rate, rq.effective_from, rq.id, rq.own_case_orders)) end,
      'history', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'rate', r.rate, 'effective_from', r.effective_from, 'status', r.status,
                   'reviewed_at', r.reviewed_at, 'review_note', r.review_note, 'result', r.result) order by r.requested_at desc)
                   from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status <> 'pending'), '[]'::jsonb));
  end if;

  if p_action in ('preview', 'request') then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p->>'contract_id', '')::uuid for update;
    if not found then raise exception 'العقد مش موجود'; end if;
    if c.status <> 'active' or c.fee_kind <> 'percent' then raise exception 'ده بيتعمل على عقد معتمد بالنسبة المئوية بس'; end if;
    if c.own_patient_rate is not null then raise exception 'العقد ده فيه نسبة حالة الدكتور بالفعل (%)', c.own_patient_rate; end if;
    begin v_rate := nullif(btrim(coalesce(p->>'rate', '')), '')::numeric; exception when others then v_rate := null; end;
    if v_rate is null or v_rate < 0 or v_rate > 100 then raise exception 'نسبة حالة الدكتور لازم تكون من 0 لـ 100'; end if;
    begin v_from := nullif(p->>'effective_from', '')::date; exception when others then v_from := null; end;
    if v_from is null then raise exception 'اختار من أي يوم تتطبق'; end if;
    if v_from < date_trunc('month', today)::date then raise exception 'الأثر الرجعي من أول الشهر ده بس (%) — مش أقدم', date_trunc('month', today)::date; end if;
    if v_from > today then raise exception 'التاريخ ده لسه ما جاش — للي جاي استخدم «تعديل العقد»'; end if;
    if v_from < c.valid_from or v_from > c.valid_to then raise exception 'التاريخ لازم يكون جوه مدة العقد (% — %)', c.valid_from, c.valid_to; end if;
    if jsonb_typeof(p->'own_case_orders') = 'array' and jsonb_array_length(p->'own_case_orders') > 0 then
      begin select array_agg(e::uuid) into v_orders from jsonb_array_elements_text(p->'own_case_orders') e;
      exception when others then raise exception 'اختار الحالات من القايمة'; end;
      perform clinic_finance.own_case_retro_check_orders(c.id, v_from, v_orders);
    end if;
    if p_token is not null and p_action = 'request' then
      select * into rq from clinic_finance.own_case_rate_retro where requested_by = me and token = p_token;
      if found then return jsonb_build_object('id', rq.id, 'status', rq.status); end if;
    end if;
    if exists (select 1 from clinic_finance.own_case_rate_retro r where r.contract_id = c.id and r.status in ('pending', 'approved')) then
      raise exception 'فيه طلب أثر رجعي على العقد ده بالفعل (مستني أو اتعتمد)'; end if;
    if p_action = 'preview' then return jsonb_build_object('orders', clinic_finance.own_case_retro_preview(c.id, v_rate, v_from, null, v_orders)); end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
    insert into clinic_finance.own_case_rate_retro(contract_id, doctor_key, rate, effective_from, reason, requested_by, token, own_case_orders)
      values (c.id, c.doctor_key, v_rate, v_from, left(why, 300), me, p_token, v_orders) returning id into v_id;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
      values (me, 'own_case_retro_requested', v_id, jsonb_build_object('contract_id', c.id, 'doctor_key', c.doctor_key, 'rate', v_rate, 'effective_from', v_from, 'reason', why,
              'own_case_orders', to_jsonb(coalesce(v_orders, '{}'::uuid[]))));
    return jsonb_build_object('id', v_id, 'status', 'pending');
  end if;

  if p_action = 'cancel' then
    me := public.my_admin_id();
    select * into rq from clinic_finance.own_case_rate_retro where id = nullif(p->>'id', '')::uuid for update;
    if not found or rq.status <> 'pending' then raise exception 'الطلب ده مش مستني'; end if;
    if rq.requested_by is distinct from me then raise exception 'اللي طلب بس اللي يقدر يسحبه' using errcode = '42501'; end if;
    update clinic_finance.own_case_rate_retro set status = 'cancelled', reviewed_by = me, reviewed_at = now() where id = rq.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'own_case_retro_cancelled', rq.id, jsonb_build_object('contract_id', rq.contract_id));
    return jsonb_build_object('id', rq.id, 'status', 'cancelled');
  end if;

  if p_action is distinct from 'review' then raise exception 'إجراء غير معروف'; end if;
  me := clinic_finance.require_access('review');
  select * into rq from clinic_finance.own_case_rate_retro where id = nullif(p->>'id', '')::uuid for update;
  if not found or rq.status <> 'pending' then raise exception 'الطلب ده مش مستني اعتماد'; end if;
  approval := (p->>'approve')::boolean;
  note := btrim(coalesce(p->>'note', ''));
  if approval is null or length(note) < 3 then raise exception 'اختار القرار واكتب سببه (3 حروف على الأقل)'; end if;
  if rq.requested_by = me then
    if not clinic_finance.is_owner_override() then raise exception 'مينفعش تعتمد طلب إنت اللي طلبته' using errcode = '42501'; end if;
    note := 'اعتماد استثنائي من المالك — ' || note;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'own_case_retro_owner_self_review', rq.id, jsonb_build_object('approve', approval, 'note', note));
  end if;
  if not approval then
    update clinic_finance.own_case_rate_retro set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = left(note, 300) where id = rq.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'own_case_retro_rejected', rq.id, jsonb_build_object('note', note));
    return jsonb_build_object('id', rq.id, 'status', 'rejected');
  end if;
  select * into c from clinic_finance.doctor_contracts where id = rq.contract_id for update;
  if c.status <> 'active' or c.fee_kind <> 'percent' or c.own_patient_rate is not null then
    raise exception 'العقد اتغيّر من وقت الطلب — ارفض الطلب ده'; end if;
  if rq.effective_from < date_trunc('month', today)::date then raise exception 'الطلب أقدم من أول الشهر ده — ارفضه واعمل طلب جديد'; end if;
  perform clinic_finance.own_case_retro_check_orders(rq.contract_id, rq.effective_from, rq.own_case_orders);   -- again: things may have moved

  -- the rate and fee of every executed order of the contract BEFORE
  for x in select * from clinic_finance.own_case_retro_orders(rq.contract_id, rq.effective_from) loop
    pre := pre || jsonb_build_object(x.order_id::text, jsonb_build_object('fee', x.doctor_fee, 'rate', x.rate_now));
  end loop;
  marked := clinic_finance.own_case_retro_mark(rq.id, rq.own_case_orders, me);   -- the listed cases become the doctor's own (referrer = performer)
  update clinic_finance.own_case_rate_retro set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = left(note, 300) where id = rq.id;

  for x in select r.*, o.doctor_fee cur_fee from clinic_finance.own_case_retro_orders(rq.contract_id, rq.effective_from) r
             join clinic_reception.orders o on o.id = r.order_id for update of o loop
    y := pre->(x.order_id::text);
    if y is null or (y->>'rate')::numeric = x.rate_now or coalesce((y->>'rate')::numeric, 0) <= 0 then continue; end if;
    base := coalesce(x.cur_fee, 0) * 100 / (y->>'rate')::numeric;
    new_fee := round(base * x.rate_now / 100, 2);
    diff := new_fee - coalesce(x.cur_fee, 0);
    if diff = 0 then continue; end if;
    po := clinic_finance.own_case_order_paid_out(x.order_id);
    select j.dimensions into dims from clinic_reception.journal j where j.workspace_id = x.workspace_id and j.source = 'doctor_fee' and j.source_id = x.order_id;
    insert into clinic_reception.own_case_retro_fees(retro_id, order_id, workspace_id, old_rate, new_rate, old_fee, new_fee, paid_out, created_by)
      values (rq.id, x.order_id, x.workspace_id, (y->>'rate')::numeric, x.rate_now, coalesce(x.cur_fee, 0), new_fee, po, me) returning id into fid;
    p2 := 0;
    if diff < 0 then
      liab := -clinic_reception.balance(x.workspace_id, '2120', 'provider_id', dims->>'provider_id');
      p1 := least(-diff, greatest(coalesce(liab, 0), 0)); p2 := -diff - p1;
      if p1 > 0 then perform clinic_reception.event_post(x.workspace_id, 'doctor_fee_retro_rate', fid, 'تصحيح أتعاب بنسبة حالة الدكتور بأثر رجعي', '2120', '5111', p1, dims); end if;
      if p2 > 0 then perform clinic_reception.event_post(x.workspace_id, 'doctor_receivable_retro_rate', fid, 'مبلغ مستحق من الطبيب بعد تصحيح أتعاب سبق صرفها', '1194', '5111', p2, dims);
        update clinic_reception.own_case_retro_fees set receivable = p2 where id = fid; end if;
    else
      perform clinic_reception.event_post(x.workspace_id, 'doctor_fee_retro_rate', fid, 'تصحيح أتعاب بنسبة حالة الدكتور بأثر رجعي', '5111', '2120', diff, dims);
    end if;
    update clinic_reception.orders set doctor_fee = new_fee where id = x.order_id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (x.workspace_id, me, 'own_case_retro_fee', x.order_id, jsonb_build_object('retro', rq.id, 'contract_id', rq.contract_id, 'old_fee', x.cur_fee,
              'new_fee', new_fee, 'old_rate', y->>'rate', 'new_rate', x.rate_now, 'paid_out', po));
    total := total + diff;
    if po is null then
      fees := fees || jsonb_build_object('order_id', x.order_id, 'executed_on', x.executed_on, 'old_fee', coalesce(x.cur_fee, 0), 'new_fee', new_fee, 'diff', diff);
    else
      paid := paid || jsonb_build_object('order_id', x.order_id, 'executed_on', x.executed_on, 'old_fee', coalesce(x.cur_fee, 0), 'new_fee', new_fee, 'diff', diff,
        'payout', po, 'receivable', p2,
        'note', case when diff > 0 then 'الحالة اتصرفت قبل كده — الفرق بقى مستحق للدكتور ويتصرف في الصرف الجاي'
                     else 'الحالة اتصرفت قبل كده — الفرق اتسجل على الدكتور ويتخصم من صرفه الجاي' end);
    end if;
  end loop;
  update clinic_finance.own_case_rate_retro set result = jsonb_build_object('fees', fees, 'paid_out', paid, 'total_diff', total, 'marked', marked) where id = rq.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, 'own_case_retro_approved', rq.id, jsonb_build_object('contract_id', rq.contract_id, 'rate', rq.rate, 'effective_from', rq.effective_from,
            'note', note, 'orders', jsonb_array_length(fees) + jsonb_array_length(paid), 'total_diff', total, 'marked', marked));
  return jsonb_build_object('id', rq.id, 'status', 'approved', 'fees', fees, 'paid_out', paid, 'total_diff', total, 'marked', marked);
end $$;
revoke all on function public.clinic_finance_own_case_retro(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_own_case_retro(text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body 2 <<<

create temp table rr2(n serial, step text, ok boolean, detail text) on commit drop;
create temp table rr2_fees on commit drop as select id, doctor_fee from clinic_reception.orders;
grant all on rr2, rr2_fees to authenticated, service_role;
grant usage, select on sequence rr2_n_seq to authenticated, service_role;
do $rr$
declare
  ws uuid; prov uuid; con uuid; ag uuid; a1 uuid; a2 uuid; o1 uuid; o2 uuid; ow uuid; n int; m1 date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date;
  req_admin uuid; req_uid uuid; fin_admin uuid; fin_uid uuid; acc_admin uuid; acc_uid uuid; pay_before numeric; pay_after numeric; r jsonb; f uuid; aid uuid; rid uuid; o record;
begin
  -- 0) every id by prefix, as the script owner — exactly the expected rows or stop
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select count(*), min(x.id::text)::uuid into n, prov from clinic_reception.providers x where x.id::text like '1ab4e8d2%';
  if n <> 1 then raise exception 'provider 1ab4e8d2…: % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, con from clinic_finance.doctor_contracts x where x.id::text like '4547a0c5%'
     and x.status = 'active' and x.fee_kind = 'percent' and x.rate = 60 and x.own_patient_rate is null;
  if n <> 1 then raise exception 'contract 4547a0c5… (active, percent 60, no own rate): % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, ag from clinic_reception.doctor_agreements x where x.id::text like '80762a28%' and x.finance_contract_id = con and x.provider_id = prov;
  if n <> 1 then raise exception 'agreement 80762a28… → 4547a0c5…: % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, o1 from clinic_reception.orders x where x.id::text like '5ee4bb54%' and x.agreement_id = ag and x.status = 'completed' and x.doctor_fee = 600;
  if n <> 1 then raise exception 'order 5ee4bb54… (fee 600 on 80762a28): % rows', n; end if;
  select count(*), min(x.id::text)::uuid into n, o2 from clinic_reception.orders x where x.id::text like '65b920d6%' and x.agreement_id = ag and x.status = 'completed' and x.doctor_fee = 480;
  if n <> 1 then raise exception 'order 65b920d6… (fee 480 on 80762a28): % rows', n; end if;
  select a.id into a1 from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id join clinic_reception.appointments a on a.id = v.appointment_id where x.id = o1;
  select a.id into a2 from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id join clinic_reception.appointments a on a.id = v.appointment_id where x.id = o2;
  if not (a1::text like '4dcaf688%' or a1::text like 'b98a06b2%') or not (a2::text like '4dcaf688%' or a2::text like 'b98a06b2%') or a1 = a2 then
    raise exception 'the 2 orders are not on appointments 4dcaf688… / b98a06b2…'; end if;
  if exists (select 1 from clinic_reception.appointments a where a.id in (a1, a2) and (a.source <> 'doctor_referral' or a.referrer_kind is not null)) then
    raise exception 'the 2 visits are not «doctor_referral, no referrer»'; end if;
  select count(*), min(x.id::text)::uuid into n, ow from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id
   where v.visit_no = 456 and x.provider_id = prov and x.status = 'completed';
  if n <> 1 then raise exception 'walk-in visit 456: % completed orders of the doctor', n; end if;
  if (select count(*) from clinic_finance.own_case_retro_orders(con, m1)) = 0 then raise exception 'no executed orders of the contract this month'; end if;
  insert into rr2(step, ok, detail) select '0 rows found', true, string_agg(format('order %s visit %s fee %s executed %s', left(x.order_id::text, 8),
      (select v.visit_no from clinic_reception.orders oo join clinic_reception.visits v on v.id = oo.visit_id where oo.id = x.order_id), x.doctor_fee, x.executed_on), '; ')
    from clinic_finance.own_case_retro_orders(con, m1) x;

  -- the people (real accounts)
  select xr_g.id, xr_g.user_id into req_admin, req_uid from public.admins xr_g
   where xr_g.active and xr_g.role = 'general_manager' and xr_g.user_id is not null order by xr_g.created_at, xr_g.id limit 1;
  if req_admin is null then raise exception 'no general manager to file the source fixes'; end if;
  select xr_f.id, xr_f.user_id into fin_admin, fin_uid from public.admins xr_f
   where xr_f.active and xr_f.role = 'financial_manager' and xr_f.user_id is not null and xr_f.id <> req_admin order by xr_f.created_at, xr_f.id limit 1;
  if fin_admin is null then raise exception 'no financial manager to approve'; end if;
  select xr_c.id, xr_c.user_id into acc_admin, acc_uid from public.admins xr_c
   where xr_c.active and xr_c.role = 'accountant' and xr_c.user_id is not null and xr_c.id not in (req_admin, fin_admin) order by xr_c.created_at, xr_c.id limit 1;
  if acc_admin is null then raise exception 'no accountant to file the retro request'; end if;

  -- «المستحق للصرف دلوقتي» before
  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_before := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  -- A) «تصحيح المصدر» same source + the doctor (general manager files)
  foreach aid in array array[a1, a2] loop
    r := public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', aid, 'source', 'doctor_referral', 'case_provider_id', prov,
           'reason', 'الحالة حالة الدكتورة نفسها (قرار المالك 2026-12-10)'));
    insert into rr2(step, ok, detail) values ('A1 source fix filed ' || left(aid::text, 8), r->>'status' = 'pending', r::text);
  end loop;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  foreach aid in array array[a1, a2] loop
    execute 'reset role';
    select x.id into f from clinic_reception.source_fixes x where x.appointment_id = aid and x.status = 'pending';
    execute 'set local role authenticated';
    r := public.clinic_reception_source_fix(ws, 'approve', jsonb_build_object('id', f, 'note', 'اعتماد حالة الدكتورة'));
    insert into rr2(step, ok, detail) values ('A2 source fix approved ' || left(aid::text, 8), r->>'status' = 'approved', coalesce(r->>'fees', '[]') || ' (no change expected yet)');
  end loop;
  execute 'reset role';
  insert into rr2(step, ok, detail) values ('A3 referrer = her on both', (select count(*) from clinic_reception.appointments a where a.id in (a1, a2)
    and a.referrer_kind = 'internal' and a.referrer_provider_id = prov) = 2, 'fees still ' || (select string_agg(x.doctor_fee::text, ' / ' order by x.id = o2) from clinic_reception.orders x where x.id in (o1, o2)));

  -- B) the retro own-case rate: accountant files, financial manager approves
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', acc_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_own_case_retro('preview', jsonb_build_object('contract_id', con, 'rate', 70, 'effective_from', m1), null);
  insert into rr2(step, ok, detail) values ('B1 preview', true, r::text);
  r := public.clinic_finance_own_case_retro('request', jsonb_build_object('contract_id', con, 'rate', 70, 'effective_from', m1,
         'reason', 'قرار المالك 2026-12-10: العقد الجديد بنسبة 70% يتطبق بأثر رجعي على كل حالات الشهر'), gen_random_uuid());
  rid := (r->>'id')::uuid;
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fin_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fin_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_finance_own_case_retro('review', jsonb_build_object('id', rid, 'approve', true, 'note', 'قرار المالك'), gen_random_uuid());
  execute 'reset role';
  insert into rr2(step, ok, detail) values ('B2 approved', r->>'status' = 'approved', 'fees ' || coalesce(r->>'fees', '[]') || ' · paid_out ' || coalesce(r->>'paid_out', '[]')
    || ' · total ' || coalesce(r->>'total_diff', '-'));

  -- C) per order before / after + journal lines
  for o in select x.id, x.doctor_fee, b.doctor_fee before from clinic_reception.orders x join rr2_fees b on b.id = x.id where x.id in (o1, o2, ow) order by x.id = ow, x.id = o2 loop
    insert into rr2(step, ok, detail) select 'C order ' || left(o.id::text, 8), case when o.id = o1 then o.doctor_fee = 700 when o.id = o2 then o.doctor_fee = 560 else o.doctor_fee = o.before end,
      'fee ' || o.before || ' → ' || o.doctor_fee || ' · ' || coalesce((select string_agg(format('%s Dr %s %s / Cr %s %s', j.source, dl.account, dl.debit, cl.account, cl.credit), '; ')
        from clinic_reception.own_case_retro_fees ff join clinic_reception.journal j on j.source_id = ff.id and j.source in ('doctor_fee_retro_rate', 'doctor_receivable_retro_rate')
        join clinic_reception.journal_lines dl on dl.entry_id = j.id and dl.debit > 0 join clinic_reception.journal_lines cl on cl.entry_id = j.id and cl.credit > 0
        where ff.order_id = o.id), 'no journal line') || ' · paid out: ' || coalesce(clinic_finance.own_case_order_paid_out(o.id), 'no');
  end loop;
  insert into rr2(step, ok, detail) values ('D exactly 2 orders changed DB-wide',
    (select array_agg(x.id order by x.id) from clinic_reception.orders x join rr2_fees b on b.id = x.id where x.doctor_fee is distinct from b.doctor_fee)
      = (select array_agg(y order by y) from unnest(array[o1, o2]) y),
    (select count(*) from clinic_reception.orders x join rr2_fees b on b.id = x.id where x.doctor_fee is distinct from b.doctor_fee)::text || ' changed');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', req_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', req_uid::text, true);
  execute 'set local role authenticated';
  pay_after := (public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id', ws, 'provider_id', prov), null)->>'payable')::numeric;
  execute 'reset role';
  insert into rr2(step, ok, detail) values ('E «المستحق للصرف دلوقتي» 1,680 → 1,860', pay_before = 1680 and pay_after = 1860, pay_before || ' → ' || pay_after);
end $rr$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from rr2 order by n;
rollback;
