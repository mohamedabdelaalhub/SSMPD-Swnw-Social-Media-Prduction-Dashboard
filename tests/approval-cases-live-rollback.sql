-- Live dry-run for 20261213100000_rcm_approval_cases.sql (RCM phase 1a) — self-contained: the migration body verbatim (without
-- begin/commit), then the cycle with REAL roles (plain reception, an accountant, the financial manager, the super admin, customer service)
-- on real live cases, then ROLLBACK. Output = step labels, true/false, counts and statuses only (no patient data, no amounts of a person).
-- Inside the transaction only: a recent paid service is flagged «تأمين — الموافقة مستنية» on an active contract, a test booking 30 days
-- ahead, and — when the Vault key «rcm_patient_bank_key» does not exist yet — one in-txn bank-account row with dummy bytes so the bank
-- transfer posting can be proven. Nothing stays: cases, requests, claims, journal rows, bookings, accounts — all rolled back.
begin;
-- ===== migration 20261213100000 body (verbatim, without begin/commit) =====
-- >>> body (copied verbatim into tests/approval-cases-live-rollback.sql) >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.approval_cases') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.payer_contract_check(jsonb,uuid,date)') is null
     or to_regprocedure('clinic_reception.payer_contract_check_before_consult(jsonb,uuid,date)') is null
     or to_regprocedure('clinic_reception.is_consultation(uuid)') is null
     or to_regprocedure('clinic_reception.payer_price(uuid,uuid,date)') is null
     or to_regprocedure('clinic_reception.set_payer(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.payer_quote(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.money_request_kind(text)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.credit_free(uuid,uuid)') is null
     or to_regprocedure('clinic_reception.order_patient_estimate(uuid)') is null
     or to_regprocedure('clinic_reception.check_money_reference(uuid,text,text,text,uuid)') is null
     or to_regprocedure('clinic_reception.doctor_reduction(uuid,numeric,numeric)') is null
     or to_regprocedure('clinic_reception.cairo_day(timestamptz)') is null
     or to_regprocedure('clinic_reception.admin_name(uuid)') is null
     or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regprocedure('public.has_role(text)') is null or to_regprocedure('public.my_admin_id()') is null
     or to_regprocedure('public.money_scope()') is null or to_regprocedure('public.can_see_branch(uuid)') is null
     or to_regclass('clinic_finance.desk_payout_rx') is null or to_regclass('clinic_finance.doctor_payouts') is null
     or to_regclass('public.admin_extra_roles') is null
  then raise exception 'مكونات التأمين / الطلبات / الحسابات الحالية مش موجودة'; end if;
  if to_regprocedure('clinic_reception.payer_contract_check_before_approval_cases(jsonb,uuid,date)') is not null
     or to_regprocedure('clinic_reception.set_payer_before_approval_cases(uuid,uuid,jsonb,uuid)') is not null
     or to_regprocedure('clinic_reception.payer_quote_before_approval_cases(uuid,uuid)') is not null
     or to_regprocedure('clinic_reception.command_before_approval_cases(uuid,text,jsonb,uuid)') is not null
     or to_regprocedure('clinic_reception.review_operation_before_approval_cases(uuid,jsonb,uuid)') is not null
  then raise exception 'تم تطبيق هذا الملف من قبل (أغلفة موجودة)'; end if;
end $$;

-- ================================================================ saved definitions (for the rollback)
create table clinic_reception.approval_cases_saved_defs(name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.approval_cases_saved_defs enable row level security;
revoke all on clinic_reception.approval_cases_saved_defs from public, anon, authenticated;

-- ================================================================ request kinds (+ approval_conversion, approval_refund)
do $$ declare d text; nd text; f text; nf text;
  ka constant text := '''service_void''::text';
  ma constant text := '''visit_edit''';
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_reception.requests'::regclass and conname = 'requests_kind_check';
  if d is null or (length(d) - length(replace(d, ka, ''))) / length(ka) <> 1 then raise exception 'requests_kind_check غير متوقع: %', d; end if;
  if position('approval_conversion' in d) > 0 then raise exception 'requests_kind_check فيه الأنواع الجديدة بالفعل'; end if;
  insert into clinic_reception.approval_cases_saved_defs(name, def) values ('requests_kind_check', d);
  nd := replace(d, ka, ka || ', ''approval_conversion''::text, ''approval_refund''::text');
  execute 'alter table clinic_reception.requests drop constraint requests_kind_check';
  execute 'alter table clinic_reception.requests add constraint requests_kind_check ' || nd;

  f := pg_get_functiondef('clinic_reception.money_request_kind(text)'::regprocedure);
  if (length(f) - length(replace(f, ma, ''))) / length(ma) <> 1 then raise exception 'money_request_kind غير متوقعة (md5 %)', md5(f); end if;
  insert into clinic_reception.approval_cases_saved_defs(name, def) values ('money_request_kind', f);
  nf := replace(f, ma, ma || ', ''approval_conversion'', ''approval_refund''');
  execute nf;
  if not clinic_reception.money_request_kind('approval_conversion') or not clinic_reception.money_request_kind('approval_refund')
     or not clinic_reception.money_request_kind('visit_edit') or not clinic_reception.money_request_kind('refund') then
    raise exception 'money_request_kind patch failed'; end if;
end $$;
revoke all on function clinic_reception.money_request_kind(text) from public, anon, authenticated;

-- ================================================================ the flag on the booking
alter table clinic_reception.appointments add column if not exists payer_pending boolean not null default false;

-- ================================================================ tables
create table clinic_reception.approval_cases(
  id uuid primary key default gen_random_uuid(),
  case_no bigint generated always as identity,
  workspace_id uuid not null references clinic_reception.workspaces(id),
  branch_id uuid not null,
  patient_id uuid not null references clinic_reception.patients(id),
  appointment_id uuid not null references clinic_reception.appointments(id),
  visit_id uuid references clinic_reception.visits(id),
  order_id uuid references clinic_reception.orders(id),
  service_id uuid not null references clinic_reception.services(id),
  contract_id uuid,
  entity_name text,
  status text not null default 'cash_temporary' check (status in ('cash_temporary', 'recorded', 'confirmed', 'approved', 'rejected_cash',
    'late_rejected', 'refund_requested', 'refund_approved', 'refunded', 'credit_kept', 'cancelled')),
  auth_ref text check (auth_ref is null or length(auth_ref) <= 80),
  proof_path text,
  coverage_percent numeric(5,2) check (coverage_percent is null or coverage_percent between 0 and 100),
  quantity numeric(14,3),
  cash_amount numeric(14,2),            -- C: the cash price billed (or to bill)
  contract_unit_price numeric(14,2),
  contract_amount numeric(14,2),        -- P
  payer_share numeric(14,2),            -- J = P × c%
  patient_share numeric(14,2),          -- S = P − J
  contractual_diff numeric(14,2),       -- C − P
  temp_paid numeric(14,2) not null default 0,             -- T at recording (display)
  credit_amount numeric(14,2) not null default 0,         -- X given back as credit at conversion
  credit_remaining numeric(14,2) not null default 0 check (credit_remaining >= 0),
  performed_on date, deadline_on date,
  recorded_by uuid references public.admins(id), recorded_at timestamptz, recorded_role text,
  confirmed_by uuid references public.admins(id), confirmed_at timestamptz, confirmed_role text,
  approved_by uuid references public.admins(id), approved_at timestamptz,
  conversion_request_id uuid references clinic_reception.requests(id),
  conversion_mode text check (conversion_mode is null or conversion_mode in ('before_service', 'after_service')),
  claim_id uuid,
  late_attempt_at timestamptz, late_attempt_by uuid references public.admins(id), late_auth_ref text,
  closed_reason text check (closed_reason is null or length(closed_reason) <= 500),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index approval_cases_one_active_order on clinic_reception.approval_cases(order_id)
  where order_id is not null and status in ('cash_temporary', 'recorded', 'confirmed');
create unique index approval_cases_one_active_booking on clinic_reception.approval_cases(appointment_id, service_id)
  where order_id is null and status in ('cash_temporary', 'recorded', 'confirmed');
create index approval_cases_ws_status on clinic_reception.approval_cases(workspace_id, status, created_at);
create index approval_cases_branch_status on clinic_reception.approval_cases(branch_id, status);
create index approval_cases_patient on clinic_reception.approval_cases(patient_id);

create table clinic_reception.approval_case_payments(
  case_id uuid not null references clinic_reception.approval_cases(id),
  payment_id uuid not null unique references clinic_reception.payments(id),
  amount numeric(14,2) not null check (amount > 0),
  linked_by uuid not null references public.admins(id),
  linked_at timestamptz not null default now(),
  primary key (case_id, payment_id));

create table clinic_reception.approval_case_refunds(
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references clinic_reception.approval_cases(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  request_id uuid not null unique references clinic_reception.requests(id),
  amount numeric(14,2) not null check (amount > 0),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'paid')),
  case_status_before text not null,
  requested_by uuid not null references public.admins(id), requested_at timestamptz not null default now(),
  approved_by uuid references public.admins(id), approved_at timestamptz,
  bank_account_id uuid, bank_last4 text check (bank_last4 is null or bank_last4 ~ '^[0-9]{1,4}$'),
  bank_reference text, transferred_on date, journal_id uuid,
  paid_by uuid references public.admins(id), paid_at timestamptz);
create unique index approval_case_refunds_one_open on clinic_reception.approval_case_refunds(case_id) where status in ('pending', 'approved');

create table clinic_reception.approval_case_events(
  id bigint generated always as identity primary key,
  case_id uuid not null references clinic_reception.approval_cases(id),
  workspace_id uuid not null,
  action text not null,
  from_status text, to_status text,
  actor_id uuid references public.admins(id), actor_role text,
  amount numeric(14,2), reason text, detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now());
create index approval_case_events_case on clinic_reception.approval_case_events(case_id, id);

create table clinic_finance.patient_bank_accounts(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null,
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  holder_name_enc bytea not null, account_no_enc bytea not null, iban_enc bytea not null,
  bank_name text not null check (length(bank_name) between 2 and 120),
  holder_hint text not null, last4 text not null check (last4 ~ '^[0-9]{1,4}$'), iban_last4 text not null check (iban_last4 ~ '^[A-Z0-9]{4}$'),
  iban_hash text not null, key_version smallint not null default 1,
  -- who the account holder is to the patient (owner 2026-12-13: mandatory, not family-only; one IBAN may serve several patients)
  relationship text not null check (relationship in ('self', 'spouse', 'parent', 'child', 'sibling', 'relative', 'friend', 'employer', 'sponsor', 'other')),
  relationship_note text check (relationship_note is null or length(relationship_note) <= 120),
  check (relationship <> 'other' or length(btrim(coalesce(relationship_note, ''))) >= 2),
  status text not null default 'pending' check (status in ('pending', 'active', 'rejected', 'retired')),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  approved_by uuid references public.admins(id), approved_at timestamptz,
  decided_reason text, retired_at timestamptz, retired_by uuid references public.admins(id), replaces_id uuid,
  check (approved_by is null or approved_by <> created_by));
-- once per patient (owner q7) — the same IBAN may serve several patients, each with its own relationship (owner 2026-12-13)
create unique index patient_bank_accounts_iban_once on clinic_finance.patient_bank_accounts(branch_id, patient_id, iban_hash) where status in ('pending', 'active');
create index patient_bank_accounts_iban on clinic_finance.patient_bank_accounts(branch_id, iban_hash);
create unique index patient_bank_accounts_one_active on clinic_finance.patient_bank_accounts(patient_id) where status = 'active';

create table clinic_finance.patient_bank_account_log(
  id bigint generated always as identity primary key,
  account_id uuid not null references clinic_finance.patient_bank_accounts(id),
  action text not null check (action in ('propose', 'approve', 'reject', 'reveal', 'retire', 'used_for_refund')),
  actor_id uuid not null references public.admins(id), actor_role text,
  reason text, created_at timestamptz not null default now());

do $$ declare t text; begin
  foreach t in array array['clinic_reception.approval_cases', 'clinic_reception.approval_case_payments', 'clinic_reception.approval_case_refunds',
                           'clinic_reception.approval_case_events', 'clinic_finance.patient_bank_accounts', 'clinic_finance.patient_bank_account_log'] loop
    execute format('alter table %s enable row level security', t);
    execute format('revoke all on %s from public, anon, authenticated', t);
    if to_regprocedure('public.instinct_not_ai()') is not null then
      execute format('create policy instinct_ai_block on %s as restrictive for all to authenticated using ((select public.instinct_not_ai())) with check ((select public.instinct_not_ai()))', t);
    end if;
  end loop;
end $$;

-- ================================================================ small helpers
create function clinic_reception.rcm_admin_has_role(p_admin uuid, p_role text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = p_admin and a.active and (a.role = p_role
                   or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = p_role)))
$$;
create function clinic_reception.rcm_role_label(p_role text) returns text language sql immutable as $$
  select case p_role when 'reception' then 'استقبال' when 'accountant' then 'محاسب' when 'financial_manager' then 'مدير مالي'
    when 'super_admin' then 'سوبر أدمن' when 'general_manager' then 'مدير عام' when 'rcm_preauth_officer' then 'مسؤول التسعير والموافقات المسبقة'
    when 'system' then 'النظام' else coalesce(p_role, '') end
$$;
-- the role the signed-in person acts with as the SECOND person on an approval (financial manager first: routing rule q9)
create function clinic_reception.rcm_confirmer_role() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.has_role('financial_manager') then 'financial_manager' when public.has_role('rcm_preauth_officer') then 'rcm_preauth_officer'
              when public.has_role('accountant') then 'accountant' when public.has_role('super_admin') then 'super_admin' end
$$;
create function clinic_reception.rcm_finance_reader() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('super_admin')
    or public.has_role('general_manager') or public.has_role('rcm_preauth_officer'))
$$;
create function clinic_reception.rcm_ws_branch(p_workspace uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(to_jsonb(w)->>'branch_id', '')::uuid, '00000000-0000-4000-8000-000000000002'::uuid) from clinic_reception.workspaces w where w.id = p_workspace
$$;
create function clinic_reception.rcm_ws_visible(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(public.can_see_branch(clinic_reception.rcm_ws_branch(p_workspace)), false)
$$;
create function clinic_reception.rcm_today() returns date language sql stable as $$ select (now() at time zone 'Africa/Cairo')::date $$;
create function clinic_reception.rcm_truthy(p text) returns boolean language sql immutable as $$ select lower(coalesce(p, '')) in ('true', '1', 'yes', 'on') $$;
-- day buckets (owner q5): 0–7 / 8–12 / 13–15 / more than 15 days since the service
create function clinic_reception.rcm_bucket(p_days int) returns text language sql immutable as $$
  select case when p_days is null then null when p_days <= 7 then '0-7' when p_days <= 12 then '8-12' when p_days <= 15 then '13-15' else '15+' end
$$;
-- the case's service order (booking → arrival order of the same service), and the day the service was performed
create function clinic_reception.approval_case_order(p_case uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(c.order_id, (
    select o.id from clinic_reception.visits v join clinic_reception.orders o on o.visit_id = v.id
     where v.appointment_id = c.appointment_id and o.service_id = c.service_id and o.status <> 'cancelled'
       and not exists (select 1 from clinic_reception.approval_cases c2 where c2.order_id = o.id and c2.id <> c.id and c2.status not in ('cancelled', 'rejected_cash'))
     order by o.created_at, o.id limit 1))
    from clinic_reception.approval_cases c where c.id = p_case
$$;
create function clinic_reception.approval_order_performed_on(p_order uuid) returns date language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(
    (select clinic_reception.cairo_day(i.created_at) from clinic_reception.invoices i where i.order_id = p_order and i.kind = 'service' order by i.created_at limit 1),
    (select clinic_reception.cairo_day(o.completed_at) from clinic_reception.orders o where o.id = p_order and o.status = 'completed'))
$$;
create function clinic_reception.approval_case_event(p_case uuid, p_action text, p_from text, p_to text, p_actor uuid, p_role text,
  p_amount numeric default null, p_reason text default null, p_detail jsonb default '{}') returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into clinic_reception.approval_case_events(case_id, workspace_id, action, from_status, to_status, actor_id, actor_role, amount, reason, detail)
  select c.id, c.workspace_id, p_action, p_from, p_to, p_actor, p_role, p_amount, p_reason, coalesce(p_detail, '{}'::jsonb)
    from clinic_reception.approval_cases c where c.id = p_case
$$;
revoke all on function clinic_reception.rcm_admin_has_role(uuid, text), clinic_reception.rcm_role_label(text), clinic_reception.rcm_confirmer_role(),
  clinic_reception.rcm_finance_reader(), clinic_reception.rcm_ws_branch(uuid), clinic_reception.rcm_ws_visible(uuid), clinic_reception.rcm_today(),
  clinic_reception.rcm_truthy(text), clinic_reception.rcm_bucket(int), clinic_reception.approval_case_order(uuid),
  clinic_reception.approval_order_performed_on(uuid), clinic_reception.approval_case_event(uuid, text, text, text, uuid, text, numeric, text, jsonb)
  from public, anon, authenticated;

-- ================================================================ start / drop a case (called by the wrappers and the RPC)
create function clinic_reception.approval_case_start(p_appointment uuid, p_order uuid, p_me uuid, p_via text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap clinic_reception.appointments%rowtype; o clinic_reception.orders%rowtype; vid uuid; cid uuid; svc uuid; nm text;
begin
  select * into ap from clinic_reception.appointments where id = p_appointment;
  if not found then raise exception 'الحجز مش موجود'; end if;
  if ap.payer_kind is distinct from 'contract' or not ap.payer_pending then raise exception 'الحجز ده مش «تأمين — الموافقة مستنية»'; end if;
  svc := ap.service_id;
  if p_order is not null then
    select * into o from clinic_reception.orders where id = p_order and workspace_id = ap.workspace_id;
    if not found then raise exception 'الخدمة مش موجودة'; end if;
    svc := o.service_id; vid := o.visit_id;
    select c.id into cid from clinic_reception.approval_cases c where c.order_id = p_order and c.status in ('cash_temporary', 'recorded', 'confirmed');
    if cid is not null then return cid; end if;
    -- a booking case of the same service with no order yet takes this order
    update clinic_reception.approval_cases c set order_id = p_order, visit_id = vid, updated_at = now()
     where c.id = (select c2.id from clinic_reception.approval_cases c2 where c2.appointment_id = ap.id and c2.service_id = svc and c2.order_id is null
                     and c2.status in ('cash_temporary', 'recorded', 'confirmed') limit 1)
    returning c.id into cid;
    if cid is not null then return cid; end if;
    if exists (select 1 from clinic_reception.approval_cases c where c.order_id = p_order and c.status not in ('cancelled', 'rejected_cash', 'late_rejected')) then
      raise exception 'الخدمة دي عليها موافقة اتسجّلت قبل كده'; end if;
  else
    select c.id into cid from clinic_reception.approval_cases c where c.appointment_id = ap.id and c.service_id = svc and c.status in ('cash_temporary', 'recorded', 'confirmed') limit 1;
    if cid is not null then return cid; end if;
  end if;
  nm := ap.payer_entity_name;
  if nm is null and ap.payer_contract_id is not null then
    execute 'select e.name from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where c.id = $1' into nm using ap.payer_contract_id;
  end if;
  insert into clinic_reception.approval_cases(workspace_id, branch_id, patient_id, appointment_id, visit_id, order_id, service_id, contract_id, entity_name, created_by)
  values (ap.workspace_id, clinic_reception.rcm_ws_branch(ap.workspace_id), ap.patient_id, ap.id, vid, p_order, svc, ap.payer_contract_id, nm, p_me)
  returning id into cid;
  perform clinic_reception.approval_case_event(cid, 'start', null, 'cash_temporary', p_me, 'reception', null, null, jsonb_build_object('via', p_via));
  return cid;
end $$;

-- payer changed away from «الموافقة مستنية»: cancel the not-yet-confirmed cases (nothing was posted for them)
create function clinic_reception.approval_case_drop(p_appointment uuid, p_order uuid, p_me uuid, p_why text) returns int
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c record; n int := 0;
begin
  for c in select * from clinic_reception.approval_cases x where x.appointment_id = p_appointment and (p_order is null or x.order_id = p_order or x.order_id is null)
             and x.status in ('cash_temporary', 'recorded', 'confirmed') for update loop
    if c.status = 'confirmed' then raise exception 'فيه موافقة مستنية اعتماد المدير المالي على الحجز ده — استنى القرار أو اطلب رفضه الأول'; end if;
    update clinic_reception.approval_cases set status = 'cancelled', closed_reason = p_why, updated_at = now() where id = c.id;
    perform clinic_reception.approval_case_event(c.id, 'cancel', c.status, 'cancelled', p_me, 'reception', null, p_why);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function clinic_reception.approval_case_start(uuid, uuid, uuid, text), clinic_reception.approval_case_drop(uuid, uuid, uuid, text)
  from public, anon, authenticated;

-- ================================================================ wrap 1: payer_contract_check (pending → no approval no / photo)
alter function clinic_reception.payer_contract_check(jsonb, uuid, date) rename to payer_contract_check_before_approval_cases;
revoke all on function clinic_reception.payer_contract_check_before_approval_cases(jsonb, uuid, date) from public, anon, authenticated;
create function clinic_reception.payer_contract_check(p jsonb, p_service uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- rcm_approval_cases wrapper
declare cid uuid; ok boolean; pr jsonb; cov numeric;
begin
  if not clinic_reception.rcm_truthy(p->>'payer_pending') or clinic_reception.is_consultation(p_service) then
    return clinic_reception.payer_contract_check_before_approval_cases(p, p_service, p_day);
  end if;
  -- «الموافقة مستنية»: the same checks without «رقم موافقة التغطية» / «صورة الموافقة»; the coverage comes with the approval
  begin cid := nullif(p->>'payer_contract_id', '')::uuid; exception when others then cid := null; end;
  if cid is null then raise exception 'اختار الجهة (تأمين / تعاقد)'; end if;
  execute 'select exists (select 1 from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id
             where c.id = $1 and c.status = ''active'' and e.category in (''insurance'', ''unions'', ''clubs'')
               and (c.start_date is null or c.start_date <= $2) and (c.end_date is null or c.end_date >= $2))' into ok using cid, p_day;
  if not coalesce(ok, false) then raise exception 'عقد الجهة مش متفعّل — الحسابات تفعّل العقد الأول'; end if;
  pr := clinic_reception.payer_price(cid, p_service, p_day);
  if pr is null then raise exception 'مفيش قايمة أسعار متفعّلة للجهة دي في اليوم ده'; end if;
  if (pr->>'blocked')::boolean then raise exception 'الخدمة دي مش في قايمة أسعار الجهة'; end if;
  if length(btrim(coalesce(p->>'payer_coupon_no', ''))) < 2 then raise exception 'اكتب رقم الكوبون / الكارنيه'; end if;
  if nullif(btrim(coalesce(p->>'payer_coverage_percent', '')), '') is not null then
    begin cov := btrim(p->>'payer_coverage_percent')::numeric; exception when others then cov := -1; end;
    if cov < 0 or cov > 100 then raise exception 'نسبة تحمّل الجهة لازم من 0 لـ 100٪'; end if;
  end if;
  return pr || jsonb_build_object('contract_id', cid, 'coverage', cov, 'proof', null, 'pending', true);
end $$;
revoke all on function clinic_reception.payer_contract_check(jsonb, uuid, date) from public, anon, authenticated;

-- ================================================================ wrap 2: set_payer (booking) writes payer_pending + the case
alter function clinic_reception.set_payer(uuid, uuid, jsonb, uuid) rename to set_payer_before_approval_cases;
revoke all on function clinic_reception.set_payer_before_approval_cases(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_payer(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- rcm_approval_cases wrapper
declare svc uuid; pend boolean; out jsonb; cid uuid; kind text := nullif(btrim(coalesce(p->>'payer_kind', '')), '');
begin
  select a.service_id into svc from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = p_workspace;
  pend := kind = 'contract' and clinic_reception.rcm_truthy(p->>'payer_pending') and svc is not null and not clinic_reception.is_consultation(svc);
  if pend then
    p := p - 'payer_auth_ref' - 'payer_proof_path';
    if nullif(btrim(coalesce(p->>'payer_coverage_percent', '')), '') is null then p := p - 'payer_coverage_percent'; end if;
  end if;
  out := clinic_reception.set_payer_before_approval_cases(p_workspace, p_appointment, p, p_me);
  update clinic_reception.appointments set payer_pending = coalesce(pend, false) where id = p_appointment and payer_pending is distinct from coalesce(pend, false);
  if pend then cid := clinic_reception.approval_case_start(p_appointment, null, p_me, 'set_payer');
  else perform clinic_reception.approval_case_drop(p_appointment, null, p_me, 'طريقة الدفع اتغيّرت');
  end if;
  return coalesce(out, '{}'::jsonb) || jsonb_build_object('payer_pending', coalesce(pend, false), 'approval_case_id', cid);
end $$;
revoke all on function clinic_reception.set_payer(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- ================================================================ wrap 3: payer_quote — no contract quote while the approval is pending
alter function clinic_reception.payer_quote(uuid, uuid) rename to payer_quote_before_approval_cases;
revoke all on function clinic_reception.payer_quote_before_approval_cases(uuid, uuid) from public, anon, authenticated;
create function clinic_reception.payer_quote(p_order uuid, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- rcm_approval_cases wrapper
begin
  if exists (select 1 from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
               join clinic_reception.appointments a on a.id = v.appointment_id where o.id = p_order and a.payer_pending) then
    return null;   -- the cash price stays until the financial manager approves the conversion
  end if;
  return clinic_reception.payer_quote_before_approval_cases(p_order, p_me);
end $$;
revoke all on function clinic_reception.payer_quote(uuid, uuid) from public, anon, authenticated;

-- ================================================================ wrap 4: clinic_reception_command — 'order_payer' with payer_pending
do $$ begin
  alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_approval_cases;
  alter function public.command_before_approval_cases(uuid, text, jsonb, uuid) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.command_before_approval_cases(uuid, text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- rcm_approval_cases wrapper
declare o_id uuid; o_svc uuid; o_status text; o_appt uuid; pend boolean := false; out jsonb; me uuid; cid uuid; pl jsonb := p_payload;
  kind text := nullif(btrim(coalesce(p_payload->>'payer_kind', '')), '');
begin
  if p_action is distinct from 'order_payer' or kind is null or kind not in ('contract', 'union') then
    return clinic_reception.command_before_approval_cases(p_workspace, p_action, p_payload, p_token);
  end if;
  begin
    select ord.id, ord.service_id, ord.status, v.appointment_id into o_id, o_svc, o_status, o_appt
      from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
     where ord.id = nullif(p_payload->>'order_id', '')::uuid and ord.workspace_id = p_workspace;
  exception when invalid_text_representation then o_id := null; end;
  if o_id is not null and o_status = 'ordered' then
    pend := kind = 'contract' and clinic_reception.rcm_truthy(p_payload->>'payer_pending') and not clinic_reception.is_consultation(o_svc);
    -- before the inner body runs, so its payer_quote sees the flag
    update clinic_reception.appointments set payer_pending = pend where id = o_appt and payer_pending is distinct from pend;
  end if;
  if pend then
    pl := pl - 'payer_auth_ref' - 'payer_proof_path';
    if nullif(btrim(coalesce(pl->>'payer_coverage_percent', '')), '') is null then pl := pl - 'payer_coverage_percent'; end if;
  end if;
  out := clinic_reception.command_before_approval_cases(p_workspace, p_action, pl, p_token);
  if o_id is not null and o_status = 'ordered' then
    me := clinic_reception.access(p_workspace, 'book');
    if pend then cid := clinic_reception.approval_case_start(o_appt, o_id, me, 'order_payer');
    else perform clinic_reception.approval_case_drop(o_appt, o_id, me, 'طريقة الدفع اتغيّرت'); end if;
    out := coalesce(out, '{}'::jsonb) || jsonb_build_object('payer_pending', pend, 'approval_case_id', cid);
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

-- ================================================================ one case as JSON (money only when allowed)
create function clinic_reception.approval_case_json(p_case uuid, p_money boolean, p_me uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.approval_cases%rowtype; oid_ uuid; perf date; dl date; days int; today date := clinic_reception.rcm_today();
  q clinic_reception.requests%rowtype; rf clinic_reception.approval_case_refunds%rowtype; t numeric; r jsonb; fm_conf boolean; bank jsonb;
begin
  select * into c from clinic_reception.approval_cases where id = p_case;
  if not found then return null; end if;
  oid_ := clinic_reception.approval_case_order(c.id);
  perf := coalesce(c.performed_on, clinic_reception.approval_order_performed_on(oid_));
  dl := perf + 15;
  days := today - perf;
  select * into q from clinic_reception.requests where subject_id = c.id and kind in ('approval_conversion', 'approval_refund') and status = 'pending'
   order by created_at desc limit 1;
  select * into rf from clinic_reception.approval_case_refunds where case_id = c.id order by requested_at desc limit 1;
  select coalesce(sum(amount), 0) into t from clinic_reception.approval_case_payments where case_id = c.id;
  fm_conf := c.confirmed_role = 'financial_manager' or (c.confirmed_by is not null and clinic_reception.rcm_admin_has_role(c.confirmed_by, 'financial_manager'));
  r := jsonb_build_object('id', c.id, 'case_no', 'AC-' || c.case_no, 'workspace_id', c.workspace_id, 'branch_id', c.branch_id, 'status', c.status,
    'patient_id', c.patient_id, 'file_no', (select p.file_no from clinic_reception.patients p where p.id = c.patient_id),
    'appointment_id', c.appointment_id, 'visit_id', c.visit_id, 'order_id', oid_,
    'service', coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = oid_), (select s.name from clinic_reception.services s where s.id = c.service_id)),
    'entity_name', c.entity_name, 'auth_ref', c.auth_ref, 'late_auth_ref', c.late_auth_ref, 'has_proof', c.proof_path is not null,
    'performed_on', perf, 'deadline_on', dl, 'days_passed', days, 'days_left', case when perf is null then null else dl - today end,
    'bucket', clinic_reception.rcm_bucket(days), 'deadline_passed', perf is not null and today > dl,
    'alert_accountant', perf is not null and days >= 7 and c.status in ('cash_temporary', 'recorded', 'confirmed'),
    'alert_fm', perf is not null and days >= 12 and c.status in ('cash_temporary', 'recorded', 'confirmed'),
    'recorded', case when c.recorded_by is null then null else jsonb_build_object('role', c.recorded_role, 'role_label', clinic_reception.rcm_role_label(c.recorded_role),
                 'name', clinic_reception.admin_name(c.recorded_by), 'at', c.recorded_at, 'me', c.recorded_by = p_me) end,
    'confirmed', case when c.confirmed_by is null then null else jsonb_build_object('role', c.confirmed_role, 'role_label', clinic_reception.rcm_role_label(c.confirmed_role),
                  'name', clinic_reception.admin_name(c.confirmed_by), 'at', c.confirmed_at, 'me', c.confirmed_by = p_me) end,
    'approved', case when c.approved_by is null then null else jsonb_build_object('name', clinic_reception.admin_name(c.approved_by), 'at', c.approved_at,
                 'role_label', case when clinic_reception.rcm_admin_has_role(c.approved_by, 'financial_manager') then 'مدير مالي' else 'سوبر أدمن' end) end,
    'created', jsonb_build_object('name', clinic_reception.admin_name(c.created_by), 'at', c.created_at),
    'routed_to_super', fm_conf,
    'pending_request', case when q.id is null then null else jsonb_build_object('id', q.id, 'kind', q.kind, 'created_at', q.created_at,
                         'by', clinic_reception.admin_name(q.created_by)) end,
    -- the recorder never sees confirm / reject (q9); the FM who confirmed sees the request read-only with no details (owner 2026-12-13)
    'can_confirm', c.status = 'recorded' and c.recorded_by is distinct from p_me and clinic_reception.rcm_confirmer_role() is not null,
    'fm_readonly_note', case when q.id is not null and q.kind = 'approval_conversion' and c.confirmed_by = p_me and fm_conf
                          then 'محوّل للسوبر أدمن لأنك أنت اللي أكّدت' end,
    'hide_details', q.id is not null and q.kind = 'approval_conversion' and c.confirmed_by = p_me and fm_conf,
    'closed_reason', c.closed_reason, 'conversion_mode', c.conversion_mode);
  if p_money then
    r := r || jsonb_build_object('temp_paid', t, 'cash_amount', c.cash_amount, 'contract_amount', c.contract_amount, 'contract_unit_price', c.contract_unit_price,
      'quantity', c.quantity, 'coverage_percent', c.coverage_percent, 'payer_share', c.payer_share, 'patient_share', c.patient_share,
      'contractual_diff', c.contractual_diff, 'difference_for_patient', case when c.patient_share is null then null else round(t - c.patient_share, 2) end,
      'patient_owes', case when c.patient_share is null then null else greatest(round(c.patient_share - t, 2), 0) end,
      'credit_amount', c.credit_amount, 'credit_remaining', c.credit_remaining,
      'last_refund', case when rf.id is null then null else jsonb_build_object('id', rf.id, 'amount', rf.amount, 'status', rf.status,
                        'requested_by', clinic_reception.admin_name(rf.requested_by), 'requested_at', rf.requested_at,
                        'approved_by', clinic_reception.admin_name(rf.approved_by), 'bank_last4', rf.bank_last4, 'reference', rf.bank_reference,
                        'transferred_on', rf.transferred_on) end);
    if clinic_reception.rcm_finance_reader() then
      select jsonb_build_object('id', a.id, 'bank_name', a.bank_name, 'holder_hint', a.holder_hint, 'last4', a.last4) into bank
        from clinic_finance.patient_bank_accounts a where a.patient_id = c.patient_id and a.status = 'active';
      r := r || jsonb_build_object('bank_account', bank);
    end if;
  end if;
  return r;
end $$;
revoke all on function clinic_reception.approval_case_json(uuid, boolean, uuid) from public, anon, authenticated;

-- ================================================================ record (reception) — 15 days from the service, else late_rejected
create function clinic_reception.approval_record(p_workspace uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.approval_cases%rowtype; ap clinic_reception.appointments%rowtype; o clinic_reception.orders%rowtype; oid_ uuid; perf date;
  today date := clinic_reception.rcm_today(); ref text := left(btrim(coalesce(p->>'auth_ref', '')), 80); cov numeric; path text := btrim(coalesce(p->>'proof_path', ''));
  has_file boolean; pr jsonb; qty numeric := 1; cc numeric; pp numeric; jj numeric; t numeric; appr numeric;
begin
  select * into c from clinic_reception.approval_cases where id = nullif(p->>'case_id', '')::uuid and workspace_id = p_workspace for update;
  if not found then raise exception 'الحالة مش موجودة'; end if;
  if c.status <> 'cash_temporary' then raise exception 'الحالة دي مش مستنية تسجيل موافقة'; end if;
  oid_ := clinic_reception.approval_case_order(c.id);
  if oid_ is not null then select * into o from clinic_reception.orders where id = oid_; end if;
  perf := clinic_reception.approval_order_performed_on(oid_);
  update clinic_reception.approval_cases set order_id = oid_, visit_id = coalesce(o.visit_id, visit_id), performed_on = perf, deadline_on = perf + 15, updated_at = now()
   where id = c.id;
  if perf is not null and today > perf + 15 then
    -- owner q4: hard stop — the number and the date stay for review, nothing else happens
    update clinic_reception.approval_cases set status = 'late_rejected', late_attempt_at = now(), late_attempt_by = p_me, late_auth_ref = nullif(ref, ''),
           closed_reason = 'موافقة متأخرة — مرفوضة (عدّى 15 يوم على تنفيذ الخدمة)', updated_at = now() where id = c.id;
    perform clinic_reception.approval_case_event(c.id, 'late_rejected', c.status, 'late_rejected', p_me, 'reception', null, null,
      jsonb_build_object('auth_ref', nullif(ref, ''), 'performed_on', perf, 'deadline_on', perf + 15, 'tried_on', today));
    return clinic_reception.approval_case_json(c.id, true, p_me) || jsonb_build_object('late', true);
  end if;
  if o.id is not null and o.status = 'cancelled' then raise exception 'الخدمة اتلغت — الغي الحالة'; end if;
  if o.id is not null and (o.entitlement_id is not null or coalesce(o.discount, 0) > 0) then raise exception 'الخدمة دي بخصم أو من باكج — مينفعش معاها تأمين'; end if;
  if length(ref) < 2 then raise exception 'رقم الموافقة قصير'; end if;
  -- the payer amount APPROVED on the case (owner 2026-12-13: a partial approval / copay raises the patient's share); or the coverage %
  begin appr := round(nullif(btrim(coalesce(p->>'approved_amount', '')), '')::numeric, 2); exception when others then appr := -1; end;
  begin cov := nullif(btrim(coalesce(p->>'coverage_percent', '')), '')::numeric; exception when others then cov := null; end;
  if appr is null and (cov is null or cov < 0 or cov > 100) then raise exception 'نسبة الجهة لازم بين 0 و100'; end if;
  if appr is not null and appr < 0 then raise exception 'المبلغ اللي الجهة وافقت عليه غلط'; end if;
  if length(path) < 4 then raise exception 'ارفع صورة الموافقة'; end if;
  if to_regclass('storage.objects') is not null then
    execute 'select exists (select 1 from storage.objects o where o.bucket_id = ''booking-discount-cards'' and o.name = $1)' into has_file using path;
    if not has_file then raise exception 'ارفع صورة الموافقة'; end if;
  end if;
  select * into ap from clinic_reception.appointments where id = c.appointment_id;
  if ap.payer_contract_id is null then raise exception 'الحجز مالوش جهة — اختار الجهة الأول'; end if;
  pr := clinic_reception.payer_price(ap.payer_contract_id, c.service_id, coalesce(perf, today));
  if pr is null or coalesce((pr->>'blocked')::boolean, true) or pr->>'price' is null then raise exception 'الخدمة دي مش في قايمة الجهة — راجع الحسابات'; end if;
  if o.id is not null then qty := o.quantity; end if;
  if perf is not null then
    select i.amount into cc from clinic_reception.invoices i where i.order_id = oid_ and i.kind = 'service' order by i.created_at limit 1;
  end if;
  if cc is null and o.id is not null then cc := round(o.price * o.quantity * (1 - coalesce(o.discount, 0) / 100), 2); end if;
  if cc is null then select round(s.price, 2) into cc from clinic_reception.services s where s.id = c.service_id; end if;
  pp := round((pr->>'price')::numeric * qty, 2);
  if appr is not null then
    if appr > pp then raise exception 'المبلغ اللي الجهة وافقت عليه (% ج) أكبر من سعر العقد (% ج)', appr, pp; end if;
    jj := appr; cov := case when pp > 0 then round(appr * 100 / pp, 2) else 0 end;
  else jj := round(pp * cov / 100, 2); end if;
  select coalesce(sum(amount), 0) into t from clinic_reception.approval_case_payments where case_id = c.id;
  update clinic_reception.approval_cases set status = 'recorded', auth_ref = ref, proof_path = path, coverage_percent = cov, quantity = qty,
         cash_amount = cc, contract_unit_price = (pr->>'price')::numeric, contract_amount = pp, payer_share = jj, patient_share = pp - jj,
         contractual_diff = cc - pp, temp_paid = t, recorded_by = p_me, recorded_at = now(), recorded_role = 'reception', updated_at = now()
   where id = c.id;
  perform clinic_reception.approval_case_event(c.id, 'record', 'cash_temporary', 'recorded', p_me, 'reception', jj, null,
    jsonb_build_object('auth_ref', ref, 'coverage', cov, 'contract_amount', pp, 'cash_amount', cc, 'performed_on', perf));
  return clinic_reception.approval_case_json(c.id, true, p_me);
end $$;
revoke all on function clinic_reception.approval_record(uuid, jsonb, uuid) from public, anon, authenticated;

-- ================================================================ the conversion (financial manager's approval day)
create function clinic_reception.approval_post_conversion(p_case uuid, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.approval_cases%rowtype; o clinic_reception.orders%rowtype; inv clinic_reception.invoices%rowtype; oid_ uuid; t numeric;
  ent_id uuid; ent_name text; eid uuid; claim uuid; dims jsonb; due0 numeric; ar numeric := 0; u numeric := 0; jj numeric; rr numeric; x numeric := 0;
  fee numeric; red numeric := 0; v_out numeric := 0; v_prior numeric := 0; debt numeric := 0; prov clinic_reception.providers%rowtype; q jsonb; est numeric;
begin
  select * into c from clinic_reception.approval_cases where id = p_case for update;
  oid_ := clinic_reception.approval_case_order(c.id);
  if oid_ is not null then select * into o from clinic_reception.orders where id = oid_ for update; end if;
  select coalesce(sum(amount), 0) into t from clinic_reception.approval_case_payments where case_id = c.id;
  if o.id is not null and o.status = 'cancelled' then raise exception 'الخدمة اتلغت — ارفض الطلب والاستقبال يلغي الحالة'; end if;

  if o.id is null or o.status = 'ordered' then
    -- BEFORE the service: the booking becomes a normal contract booking; the quote prices it at P, execution posts the claim and gives
    -- the extra temporary cash back as credit (existing payer_ar / payer_credit)
    update clinic_reception.appointments set payer_pending = false, payer_kind = 'contract', payer_auth_ref = c.auth_ref, payer_coverage_percent = c.coverage_percent,
           payer_proof_path = c.proof_path, payer_by = p_me, payer_at = now()
     where id = c.appointment_id;
    if o.id is not null then q := clinic_reception.payer_quote(o.id, p_me); est := clinic_reception.order_patient_estimate(o.id);
    else est := c.patient_share; end if;
    x := greatest(0, round(t - coalesce(est, c.patient_share, 0), 2));
    update clinic_reception.approval_cases set conversion_mode = 'before_service', order_id = oid_, credit_amount = x, credit_remaining = x, updated_at = now() where id = c.id;
    return jsonb_build_object('mode', 'before_service', 'quote', q, 'credit_estimate', x);
  end if;

  -- AFTER the service: the invoice stays at C; claim J + contractual difference C − P, the rest becomes the patient's credit
  select * into inv from clinic_reception.invoices where order_id = o.id and kind = 'service' order by created_at limit 1 for update;
  if inv.id is null then raise exception 'الخدمة مالهاش فاتورة — راجع الحسابات'; end if;
  if exists (select 1 from clinic_reception.claims where invoice_id = inv.id) then raise exception 'الفاتورة دي عليها مطالبة جهة بالفعل'; end if;
  if coalesce(to_jsonb(inv)->>'credit_amount', '0')::numeric <> 0
     or exists (select 1 from clinic_reception.requests r where r.workspace_id = c.workspace_id and r.subject_id = inv.id and r.status in ('pending', 'approved')
                 and r.kind in ('credit_note', 'service_void')) then
    raise exception 'على الفاتورة دي إشعار دائن أو إلغاء — الحسابات تراجع الحالة يدوي'; end if;
  if c.cash_amount is distinct from inv.amount then raise exception 'مبلغ الفاتورة اتغيّر بعد تسجيل الموافقة — ارفض الطلب وسجّل الموافقة تاني'; end if;
  jj := coalesce(c.payer_share, 0); rr := coalesce(c.contractual_diff, 0);
  dims := jsonb_build_object('patient_id', inv.patient_id, 'invoice_id', inv.id, 'order_id', o.id, 'visit_id', o.visit_id, 'approval_case_id', c.id,
            'department', o.snapshot->>'department');
  -- contract price ABOVE the cash price (owner 2026-12-13 «يدفع الفرق»): the invoice is raised to P — the patient owes the extra (invoice due)
  if rr < 0 then
    perform clinic_reception.post(c.workspace_id, 'approval_contractual_uplift', c.id, 'فرق سعر العقد أعلى من الكاش — على المريض (موافقة وصلت بعد الخدمة)',
      '1122', '4191', -rr, dims);
    update clinic_reception.invoices set credit_amount = credit_amount + rr where id = inv.id;
  end if;
  if jj > 0 then
    execute 'select e.id, e.name from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id where k.id = $1'
      into ent_id, ent_name using c.contract_id;
    if ent_id is null then raise exception 'عقد الجهة مش موجود — راجع الحسابات'; end if;
    select id into eid from clinic_reception.entities where workspace_id = c.workspace_id and contracting_entity_id = ent_id order by id limit 1;
    if eid is null then
      insert into clinic_reception.entities(workspace_id, name, kind, contracting_entity_id) values (c.workspace_id, ent_name, 'insurer', ent_id) returning id into eid;
    end if;
    insert into clinic_reception.claims(workspace_id, invoice_id, entity_id, amount, authorization_ref, snapshot)
    values (c.workspace_id, inv.id, eid, jj, c.auth_ref, jsonb_build_object('approval_case_id', c.id, 'contract_id', c.contract_id, 'entity_id', eid,
              'entity_name', ent_name, 'entity_kind', 'insurer', 'coverage', c.coverage_percent, 'price', c.contract_unit_price, 'quantity', c.quantity,
              'proof_path', c.proof_path, 'after_service', true))
    returning id into claim;
    dims := dims || jsonb_build_object('claim_id', claim, 'entity_id', eid);
    due0 := greatest(clinic_reception.due(inv.id), 0);
    ar := least(due0, jj);
    if ar > 0 then
      perform clinic_reception.post(c.workspace_id, 'payer_ar', claim, 'تحويل حصة جهة التغطية (موافقة وصلت بعد الخدمة)', '1123', '1122', ar, dims);
      update clinic_reception.invoices set payer_amount = payer_amount + ar where id = inv.id;
    end if;
    if jj > ar then
      perform clinic_reception.post(c.workspace_id, 'payer_credit', claim, 'رصيد للمريض مقابل تغطية مدفوعة مقدمًا (موافقة وصلت بعد الخدمة)', '1123', '2150', jj - ar, dims);
      x := x + (jj - ar);
    end if;
  end if;
  if rr > 0 then
    u := least(greatest(clinic_reception.due(inv.id), 0), rr);
    if u > 0 then
      perform clinic_reception.post(c.workspace_id, 'approval_contractual', c.id, 'فرق سعر العقد (تخفيض تعاقدي) — موافقة وصلت بعد الخدمة', '4191', '1122', u, dims);
      update clinic_reception.invoices set credit_amount = credit_amount + u where id = inv.id;
    end if;
    if rr > u then
      perform clinic_reception.post(c.workspace_id, 'approval_contractual_credit', c.id, 'فرق سعر العقد رصيد للمريض — موافقة وصلت بعد الخدمة', '4191', '2150', rr - u, dims);
      x := x + (rr - u);
    end if;
    -- the doctor fee follows the contract price (owner q2): pro-rata on the revenue cut; what was already paid out is his debt (1194)
    select * into prov from clinic_reception.providers where id = o.provider_id;
    fee := coalesce(o.doctor_fee, 0);
    if fee > 0 then
      red := coalesce(clinic_reception.doctor_reduction(inv.id, fee, rr), 0);
      if red > 0 then
        perform clinic_reception.post(c.workspace_id, 'approval_doctor_fee', c.id, 'تسوية أتعاب الطبيب على سعر العقد — موافقة وصلت بعد الخدمة', '2120', '5111', red,
          dims || jsonb_build_object('provider_id', o.provider_id));
        if prov.doctor_key is not null then
          v_prior := coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
                                where j.workspace_id = c.workspace_id and j.source in ('doctor_credit_note', 'service_void_doctor')
                                  and j.dimensions->>'invoice_id' = inv.id::text), 0);
          v_out := coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id
                              where k.rx_invoice_id = inv.id and k.doctor_key = prov.doctor_key and dp.status = 'approved'), 0);
          debt := least(red, greatest(0, v_out - greatest(0, fee - v_prior - red)));
          if debt > 0 then
            perform clinic_reception.post(c.workspace_id, 'approval_doctor_debt', c.id, 'مديونية على الطبيب: أتعاب اتصرفت على سعر الكاش والموافقة جت بسعر العقد',
              '1194', '2120', debt, dims || jsonb_build_object('provider_id', o.provider_id));
          end if;
        end if;
      end if;
    end if;
  elsif rr < 0 then
    -- the doctor fee follows the contract price (owner q2) also upward: pro-rata on the raise
    fee := coalesce(o.doctor_fee, 0);
    if fee > 0 then
      red := -round(fee * (-rr) / inv.amount, 2);
      if red < 0 then
        perform clinic_reception.post(c.workspace_id, 'approval_doctor_fee_up', c.id, 'زيادة أتعاب الطبيب على سعر العقد — موافقة وصلت بعد الخدمة', '5111', '2120', -red,
          dims || jsonb_build_object('provider_id', o.provider_id));
      end if;
    end if;
  end if;
  update clinic_reception.approval_cases set conversion_mode = 'after_service', order_id = o.id, claim_id = claim, credit_amount = x, credit_remaining = x,
         updated_at = now() where id = c.id;
  return jsonb_build_object('mode', 'after_service', 'claim_id', claim, 'payer_ar', ar, 'payer_credit', jj - ar, 'contractual', u, 'contractual_credit', greatest(rr - u, 0),
    'uplift', greatest(-rr, 0), 'patient_due', greatest(clinic_reception.due(inv.id), 0), 'credit', x, 'doctor_fee_cut', red, 'doctor_debt', debt);
end $$;
revoke all on function clinic_reception.approval_post_conversion(uuid, uuid) from public, anon, authenticated;

-- ================================================================ refund: pay from the bank (accountant)
create function clinic_reception.approval_pay_refund(p_workspace uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare rf clinic_reception.approval_case_refunds%rowtype; c clinic_reception.approval_cases%rowtype; acc clinic_finance.patient_bank_accounts%rowtype;
  ref text := btrim(coalesce(p->>'reference', '')); d date; v_j uuid; free numeric;
begin
  select * into rf from clinic_reception.approval_case_refunds
   where workspace_id = p_workspace and (id = nullif(p->>'refund_id', '')::uuid or (p->>'refund_id' is null and case_id = nullif(p->>'case_id', '')::uuid and status = 'approved'))
   order by requested_at desc limit 1 for update;
  if not found then raise exception 'طلب الرد مش موجود'; end if;
  if rf.status <> 'approved' then raise exception 'الرد لسه ما اتعتمدش من المدير المالي (أو اتسجّل قبل كده)'; end if;
  if rf.approved_by = p_me then raise exception 'اللي اعتمد الرد مينفعش يسجّل التحويل — لازم شخص تاني' using errcode = '42501'; end if;
  select * into c from clinic_reception.approval_cases where id = rf.case_id for update;
  select * into acc from clinic_finance.patient_bank_accounts where id = nullif(p->>'bank_account_id', '')::uuid;
  if acc.id is null or acc.patient_id <> c.patient_id or acc.branch_id <> c.branch_id then raise exception 'اختار حساب المريض المحفوظ'; end if;
  if acc.status <> 'active' then raise exception 'حساب المريض لسه مستني اعتماد شخص تاني — مينفعش يتحوّل عليه'; end if;
  if length(ref) < 2 then raise exception 'اكتب رقم عملية التحويل'; end if;
  begin d := coalesce(nullif(p->>'transferred_on', '')::date, clinic_reception.rcm_today()); exception when others then raise exception 'تاريخ التحويل غلط'; end;
  if d > clinic_reception.rcm_today() then raise exception 'تاريخ التحويل مينفعش يبقى في المستقبل'; end if;
  if d < clinic_reception.cairo_day(rf.approved_at) then raise exception 'تاريخ التحويل قبل اعتماد الرد'; end if;
  if exists (select 1 from clinic_reception.approval_case_refunds x where x.status = 'paid' and btrim(x.bank_reference) = ref and x.id <> rf.id) then
    raise exception 'رقم العملية ده اتسجّل في تحويل تاني'; end if;
  perform clinic_reception.check_money_reference(p_workspace, 'bank', ref, 'out', rf.request_id);
  free := clinic_reception.credit_free(p_workspace, c.patient_id);
  if free < rf.amount then raise exception 'رصيد المريض دلوقتي (% ج) أقل من مبلغ الرد — اتخصم في خدمة تانية؟ راجع الحالة', free; end if;
  v_j := clinic_reception.post(p_workspace, 'approval_refund', rf.id, 'رد فرق موافقة — تحويل بنكي — ' || ref || ' — حساب ينتهي بـ ' || acc.last4,
           '2150', '1112', rf.amount, jsonb_build_object('patient_id', c.patient_id, 'approval_case_id', c.id, 'request_id', rf.request_id,
             'method', 'bank', 'reference', ref, 'transferred_on', d, 'bank_account_id', acc.id));
  update clinic_reception.requests set payload = payload || jsonb_build_object('method', 'bank', 'reference', ref, 'transferred_on', d) where id = rf.request_id;
  update clinic_reception.approval_case_refunds set status = 'paid', bank_account_id = acc.id, bank_last4 = acc.last4, bank_reference = ref, transferred_on = d,
         journal_id = v_j, paid_by = p_me, paid_at = now() where id = rf.id;
  update clinic_reception.approval_cases set status = 'refunded', updated_at = now() where id = c.id;
  insert into clinic_finance.patient_bank_account_log(account_id, action, actor_id, actor_role, reason)
    values (acc.id, 'used_for_refund', p_me, clinic_reception.rcm_confirmer_role(), 'AC-' || c.case_no);
  perform clinic_reception.approval_case_event(c.id, 'pay_refund', c.status, 'refunded', p_me, clinic_reception.rcm_confirmer_role(), rf.amount, null,
    jsonb_build_object('refund_id', rf.id, 'reference', ref, 'transferred_on', d, 'bank_last4', acc.last4));
  return jsonb_build_object('refund_id', rf.id, 'status', 'paid', 'amount', rf.amount, 'reference', ref, 'transferred_on', d, 'bank_last4', acc.last4,
    'case', clinic_reception.approval_case_json(c.id, true, p_me));
end $$;
revoke all on function clinic_reception.approval_pay_refund(uuid, jsonb, uuid) from public, anon, authenticated;

-- ================================================================ the decision (wrap review_operation for the two new kinds)
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_approval_cases;
revoke all on function clinic_reception.review_operation_before_approval_cases(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- rcm_approval_cases wrapper
declare q clinic_reception.requests%rowtype; c clinic_reception.approval_cases%rowtype; rf clinic_reception.approval_case_refunds%rowtype; ok boolean;
  note text := btrim(coalesce(p_payload->>'note', '')); fm_conf boolean; res jsonb; prev text;
begin
  select * into q from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
  if not found or q.kind not in ('approval_conversion', 'approval_refund') then
    return clinic_reception.review_operation_before_approval_cases(p_workspace, p_payload, p_me);
  end if;
  if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  select * into c from clinic_reception.approval_cases where id = q.subject_id for update;
  ok := case lower(coalesce(p_payload->>'approve', '')) when 'true' then true when 'false' then false end;
  if q.status <> 'pending' or ok is null then raise exception 'الطلب ده اتقرر قبل كده أو القرار ناقص'; end if;
  if q.created_by = p_me or c.recorded_by = p_me or c.confirmed_by = p_me then
    raise exception 'لازم شخص تاني يعتمد — اللي سجّل أو أكّد أو طلب مينفعش يقرر' using errcode = '42501'; end if;
  fm_conf := c.confirmed_role = 'financial_manager' or (c.confirmed_by is not null and clinic_reception.rcm_admin_has_role(c.confirmed_by, 'financial_manager'));
  if fm_conf then
    if not public.has_role('super_admin') then raise exception 'الموافقة دي أكّدها مدير مالي — اعتمادها للسوبر أدمن بس' using errcode = '42501'; end if;
  elsif not (public.has_role('financial_manager') or public.has_role('super_admin')) then
    raise exception 'اعتماد الموافقات والرد للمدير المالي بس' using errcode = '42501';
  end if;
  if not ok and length(note) < 3 then raise exception 'اكتب سبب الرفض'; end if;

  if q.kind = 'approval_conversion' then
    if c.status <> 'confirmed' or c.conversion_request_id is distinct from q.id then raise exception 'الحالة مش مستنية اعتماد تحويل'; end if;
    if not ok then
      update clinic_reception.requests set status = 'rejected', reviewed_by = p_me, review_note = note where id = q.id;
      -- back to the reception with the reason (can record again inside the 15 days)
      update clinic_reception.approval_cases set status = 'cash_temporary', conversion_request_id = null, confirmed_by = null, confirmed_at = null,
             confirmed_role = null, recorded_by = null, recorded_at = null, recorded_role = null, updated_at = now() where id = c.id;
      perform clinic_reception.approval_case_event(c.id, 'conversion_rejected', 'confirmed', 'cash_temporary', p_me, clinic_reception.rcm_confirmer_role(), null, note);
      res := jsonb_build_object('id', q.id, 'status', 'rejected');
    else
      res := clinic_reception.approval_post_conversion(c.id, p_me);
      update clinic_reception.requests set status = 'approved', reviewed_by = p_me, review_note = nullif(note, '') where id = q.id;
      update clinic_reception.approval_cases set status = 'approved', approved_by = p_me, approved_at = now(), updated_at = now() where id = c.id;
      perform clinic_reception.approval_case_event(c.id, 'conversion_approved', 'confirmed', 'approved', p_me, clinic_reception.rcm_confirmer_role(),
        c.payer_share, nullif(note, ''), res);
      res := jsonb_build_object('id', q.id, 'status', 'approved', 'conversion', res);
    end if;
  else
    select * into rf from clinic_reception.approval_case_refunds where request_id = q.id for update;
    if rf.status <> 'pending' then raise exception 'طلب الرد مش مستني اعتماد'; end if;
    if not ok then
      update clinic_reception.requests set status = 'rejected', reviewed_by = p_me, review_note = note where id = q.id;
      update clinic_reception.approval_case_refunds set status = 'rejected', approved_by = p_me, approved_at = now() where id = rf.id;
      update clinic_reception.approval_cases set status = rf.case_status_before, credit_remaining = credit_remaining + rf.amount, updated_at = now() where id = c.id;
      perform clinic_reception.approval_case_event(c.id, 'refund_rejected', c.status, rf.case_status_before, p_me, clinic_reception.rcm_confirmer_role(), rf.amount, note);
      res := jsonb_build_object('id', q.id, 'status', 'rejected');
    else
      update clinic_reception.requests set status = 'approved', reviewed_by = p_me, review_note = nullif(note, '') where id = q.id;
      update clinic_reception.approval_case_refunds set status = 'approved', approved_by = p_me, approved_at = now() where id = rf.id;
      update clinic_reception.approval_cases set status = 'refund_approved', updated_at = now() where id = c.id;
      perform clinic_reception.approval_case_event(c.id, 'refund_approved', c.status, 'refund_approved', p_me, clinic_reception.rcm_confirmer_role(), rf.amount, nullif(note, ''));
      res := jsonb_build_object('id', q.id, 'status', 'approved', 'refund_id', rf.id);
    end if;
  end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, p_me, q.kind || case when ok then '_approved' else '_rejected' end, c.id, jsonb_build_object('request', q.id, 'note', note));
  return res;
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

-- ================================================================ the RPC (reception + finance actions on one case)
create function public.clinic_reception_approval(p_workspace uuid, p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; prev jsonb; out jsonb; c clinic_reception.approval_cases%rowtype; money boolean; fin boolean; ap clinic_reception.appointments%rowtype;
  pay clinic_reception.payments%rowtype; role text; why text; amt numeric; free numeric; rid uuid; rows jsonb; oid_ uuid;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action not in ('list', 'view', 'start', 'link_payment', 'record', 'confirm', 'reject', 'request_refund', 'keep_credit', 'cancel', 'decide', 'pay_refund') then
    raise exception 'إجراء غير معروف'; end if;
  fin := clinic_reception.rcm_finance_reader() and clinic_reception.rcm_ws_visible(p_workspace);

  -- ---------------- reading
  if p_action in ('list', 'view') then
    if fin then me := public.my_admin_id(); money := true;
    else me := clinic_reception.access(p_workspace, 'view'); money := coalesce(public.money_scope(), 'none') <> 'none'; end if;
    if p_action = 'view' then
      select * into c from clinic_reception.approval_cases where id = nullif(p_payload->>'case_id', '')::uuid and workspace_id = p_workspace;
      if not found then raise exception 'الحالة مش موجودة'; end if;
      return clinic_reception.approval_case_json(c.id, money, me) || jsonb_build_object('events', case when money then (
        select coalesce(jsonb_agg(jsonb_build_object('action', e.action, 'from', e.from_status, 'to', e.to_status, 'at', e.created_at,
                 'by', clinic_reception.admin_name(e.actor_id), 'role_label', clinic_reception.rcm_role_label(e.actor_role), 'amount', e.amount, 'reason', e.reason)
                 order by e.id), '[]'::jsonb) from clinic_reception.approval_case_events e where e.case_id = c.id) else '[]'::jsonb end);
    end if;
    select coalesce(jsonb_agg(clinic_reception.approval_case_json(x.id, money, me) order by x.created_at desc), '[]'::jsonb) into rows
      from (select c2.id, c2.created_at from clinic_reception.approval_cases c2
             where c2.workspace_id = p_workspace
               and (nullif(p_payload->>'appointment_id', '') is null or c2.appointment_id = (p_payload->>'appointment_id')::uuid)
               and (nullif(p_payload->>'visit_id', '') is null or c2.visit_id = (p_payload->>'visit_id')::uuid
                    or c2.appointment_id = (select v.appointment_id from clinic_reception.visits v where v.id = (p_payload->>'visit_id')::uuid))
               and (nullif(p_payload->>'status', '') is null or c2.status = p_payload->>'status')
             order by c2.created_at desc limit 300) x;
    return jsonb_build_object('rows', rows, 'money', money);
  end if;

  -- ---------------- writing
  if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
  if p_action in ('start', 'record', 'cancel', 'keep_credit') then me := clinic_reception.access(p_workspace, 'book');
  elsif p_action in ('link_payment', 'request_refund') then me := clinic_reception.access(p_workspace, 'collect');
  else
    me := public.my_admin_id();
    if me is null or not clinic_reception.rcm_ws_visible(p_workspace) then raise exception 'مفيش صلاحية على الفرع ده' using errcode = '42501'; end if;
    role := clinic_reception.rcm_confirmer_role();
    if p_action in ('confirm', 'reject') and role is null then raise exception 'تأكيد الموافقة للمحاسب أو المدير المالي (أو مسؤول الموافقات)' using errcode = '42501'; end if;
    if p_action = 'decide' and not (public.has_role('financial_manager') or public.has_role('super_admin')) then
      raise exception 'اعتماد الموافقات والرد للمدير المالي بس' using errcode = '42501'; end if;
    if p_action = 'pay_refund' and not (public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('super_admin')) then
      raise exception 'تسجيل التحويل البنكي للمحاسب' using errcode = '42501'; end if;
  end if;
  select x.response into prev from clinic_reception.commands x where x.workspace_id = p_workspace and x.actor_id = me and x.token = p_token;
  if found then return prev; end if;

  if p_action = 'start' then
    select * into ap from clinic_reception.appointments where id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace for update;
    if not found and nullif(p_payload->>'order_id', '') is not null then
      select a.* into ap from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
       where o.id = (p_payload->>'order_id')::uuid and o.workspace_id = p_workspace;
    end if;
    if ap.id is null then raise exception 'الحجز مش موجود'; end if;
    out := clinic_reception.approval_case_json(clinic_reception.approval_case_start(ap.id, nullif(p_payload->>'order_id', '')::uuid, me, 'rpc'), true, me);

  elsif p_action = 'link_payment' then
    select * into c from clinic_reception.approval_cases where id = nullif(p_payload->>'case_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحالة مش موجودة'; end if;
    if c.status not in ('cash_temporary', 'recorded') then raise exception 'الحالة دي مبقتش بتقبل دفع مؤقت'; end if;
    oid_ := clinic_reception.approval_case_order(c.id);
    if clinic_reception.approval_order_performed_on(oid_) is not null and clinic_reception.rcm_today() > clinic_reception.approval_order_performed_on(oid_) + 15 then
      raise exception 'المهلة خلصت — الموافقة مش هتتقبل'; end if;
    select * into pay from clinic_reception.payments where id = nullif(p_payload->>'payment_id', '')::uuid and workspace_id = p_workspace;
    if not found or pay.patient_id <> c.patient_id then raise exception 'الإيصال مش لنفس المريض'; end if;
    if exists (select 1 from clinic_reception.approval_case_payments x where x.payment_id = pay.id) then raise exception 'الإيصال ده متعلّم «مؤقت» على حالة تانية'; end if;
    insert into clinic_reception.approval_case_payments(case_id, payment_id, amount, linked_by) values (c.id, pay.id, pay.amount, me);
    perform clinic_reception.approval_case_event(c.id, 'link_payment', c.status, c.status, me, 'reception', pay.amount, null, jsonb_build_object('payment_id', pay.id));
    out := clinic_reception.approval_case_json(c.id, true, me);

  elsif p_action = 'record' then
    out := clinic_reception.approval_record(p_workspace, p_payload, me);

  elsif p_action in ('confirm', 'reject') then
    select * into c from clinic_reception.approval_cases where id = nullif(p_payload->>'case_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحالة مش موجودة'; end if;
    if c.status <> 'recorded' then raise exception 'الحالة دي مش مستنية تأكيد'; end if;
    if c.recorded_by = me then raise exception 'لازم شخص تاني يراجع الموافقة دي' using errcode = '42501'; end if;
    if p_action = 'reject' then
      why := btrim(coalesce(p_payload->>'reason', ''));
      if length(why) < 3 then raise exception 'اكتب سبب رفض الموافقة'; end if;
      update clinic_reception.approval_cases set status = 'rejected_cash', confirmed_by = me, confirmed_at = now(), confirmed_role = role,
             closed_reason = left(why, 500), updated_at = now() where id = c.id;
      perform clinic_reception.approval_case_event(c.id, 'reject', 'recorded', 'rejected_cash', me, role, null, why);
    else
      insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (p_workspace, 'approval_conversion', c.id, coalesce(c.payer_share, 0),
              jsonb_build_object('kind', 'approval_conversion', 'case_id', c.id, 'case_no', 'AC-' || c.case_no, 'order_id', c.order_id, 'token', p_token),
              'اعتماد تحويل موافقة ' || coalesce(c.entity_name, 'الجهة') || ' رقم ' || c.auth_ref,
              'موافقة الجهة اتسجّلت واتأكدت — صورة الموافقة على الحالة AC-' || c.case_no, me)
      returning id into rid;
      update clinic_reception.approval_cases set status = 'confirmed', confirmed_by = me, confirmed_at = now(), confirmed_role = role,
             conversion_request_id = rid, updated_at = now() where id = c.id;
      perform clinic_reception.approval_case_event(c.id, 'confirm', 'recorded', 'confirmed', me, role, c.payer_share, null, jsonb_build_object('request', rid));
    end if;
    out := clinic_reception.approval_case_json(c.id, true, me);

  elsif p_action = 'decide' then
    select q.id into rid from clinic_reception.requests q
     where q.workspace_id = p_workspace and q.kind in ('approval_conversion', 'approval_refund')
       and (q.id = nullif(p_payload->>'request_id', '')::uuid or (p_payload->>'request_id' is null and q.subject_id = nullif(p_payload->>'case_id', '')::uuid and q.status = 'pending'))
     order by q.created_at desc limit 1;
    if rid is null then raise exception 'الطلب مش موجود'; end if;
    out := clinic_reception.review_operation(p_workspace, jsonb_build_object('id', rid, 'approve', p_payload->'approve', 'note', p_payload->>'note'), me);

  elsif p_action = 'request_refund' then
    select * into c from clinic_reception.approval_cases where id = nullif(p_payload->>'case_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحالة مش موجودة'; end if;
    if c.status not in ('approved', 'refunded', 'credit_kept') then raise exception 'الرد بيتطلب بعد اعتماد تحويل الموافقة بس'; end if;
    if exists (select 1 from clinic_reception.approval_case_refunds r where r.case_id = c.id and r.status in ('pending', 'approved')) then
      raise exception 'فيه طلب رد مفتوح على الحالة دي'; end if;
    begin amt := round(nullif(btrim(coalesce(p_payload->>'amount', '')), '')::numeric, 2); exception when others then amt := null; end;
    if amt is null or amt <= 0 then raise exception 'اكتب مبلغ الرد'; end if;
    if amt > c.credit_remaining then raise exception 'المبلغ أكبر من الفرق المتاح للرد (% ج)', c.credit_remaining; end if;
    free := clinic_reception.credit_free(p_workspace, c.patient_id);
    if amt > free then raise exception 'رصيد المريض دلوقتي (% ج) أقل من المبلغ', free; end if;
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
    values (p_workspace, 'approval_refund', c.id, amt, jsonb_build_object('kind', 'approval_refund', 'case_id', c.id, 'case_no', 'AC-' || c.case_no,
              'channel', 'bank', 'token', p_token),
            'رد فرق موافقة ' || coalesce(c.entity_name, 'الجهة') || ' — تحويل بنكي', 'الحالة AC-' || c.case_no, me)
    returning id into rid;
    insert into clinic_reception.approval_case_refunds(case_id, workspace_id, request_id, amount, case_status_before, requested_by)
      values (c.id, p_workspace, rid, amt, c.status, me);
    update clinic_reception.approval_cases set status = 'refund_requested', credit_remaining = credit_remaining - amt, updated_at = now() where id = c.id;
    perform clinic_reception.approval_case_event(c.id, 'request_refund', c.status, 'refund_requested', me, 'reception', amt, null, jsonb_build_object('request', rid));
    out := clinic_reception.approval_case_json(c.id, true, me);

  elsif p_action = 'keep_credit' then
    select * into c from clinic_reception.approval_cases where id = nullif(p_payload->>'case_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحالة مش موجودة'; end if;
    if c.status not in ('approved', 'refunded') then raise exception 'الحالة دي مش بعد الاعتماد'; end if;
    update clinic_reception.approval_cases set status = 'credit_kept', updated_at = now() where id = c.id;
    perform clinic_reception.approval_case_event(c.id, 'keep_credit', c.status, 'credit_kept', me, 'reception', c.credit_remaining);
    out := clinic_reception.approval_case_json(c.id, true, me);

  elsif p_action = 'cancel' then
    select * into c from clinic_reception.approval_cases where id = nullif(p_payload->>'case_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحالة مش موجودة'; end if;
    why := btrim(coalesce(p_payload->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    if c.status = 'confirmed' then raise exception 'فيه طلب اعتماد مستني عند المدير المالي — اطلب رفضه الأول'; end if;
    if c.status not in ('cash_temporary', 'recorded') then raise exception 'الحالة دي مينفعش تتلغي بعد الاعتماد'; end if;
    update clinic_reception.approval_cases set status = 'cancelled', closed_reason = left(why, 500), updated_at = now() where id = c.id;
    perform clinic_reception.approval_case_event(c.id, 'cancel', c.status, 'cancelled', me, 'reception', null, why);
    out := clinic_reception.approval_case_json(c.id, true, me);

  elsif p_action = 'pay_refund' then
    out := clinic_reception.approval_pay_refund(p_workspace, p_payload, me);
  end if;

  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'approval_' || p_action, coalesce(nullif(out->>'id', ''), nullif(p_payload->>'case_id', ''))::uuid,
            p_payload - 'proof_path' - 'token');
  insert into clinic_reception.commands(workspace_id, actor_id, token, action, payload, response)
    values (p_workspace, me, p_token, 'approval_' || p_action, p_payload, coalesce(out, '{}'::jsonb));
  return out;
end $$;
revoke all on function public.clinic_reception_approval(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_approval(uuid, text, jsonb, uuid) to authenticated;

-- ================================================================ finance list (financial manager + accountant screens), branch-scoped
create function public.clinic_finance_approval_cases(p_branch uuid default null, p_status text default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); rows jsonb; summary jsonb;
begin
  if not clinic_reception.rcm_finance_reader() then raise exception 'الشاشة دي للحسابات بس' using errcode = '42501'; end if;
  if p_branch is not null and not public.can_see_branch(p_branch) then raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
  with base as (
    select c.* from clinic_reception.approval_cases c
     where public.can_see_branch(c.branch_id) and (p_branch is null or c.branch_id = p_branch)
       and (p_status is null or c.status = p_status
            or (p_status = 'open' and c.status in ('cash_temporary', 'recorded', 'confirmed', 'refund_requested', 'refund_approved'))))
  select coalesce(jsonb_agg(clinic_reception.approval_case_json(b.id, true, me) order by b.created_at), '[]'::jsonb),
         jsonb_build_object(
           'temp_waiting_count', count(*) filter (where b.status in ('cash_temporary', 'recorded', 'confirmed')),
           'temp_waiting_total', coalesce(sum((select sum(p.amount) from clinic_reception.approval_case_payments p where p.case_id = b.id))
                                   filter (where b.status in ('cash_temporary', 'recorded', 'confirmed')), 0),
           'waiting_confirm', count(*) filter (where b.status = 'recorded'),
           'waiting_approval', count(*) filter (where b.status in ('confirmed', 'refund_requested')),
           'waiting_transfer', count(*) filter (where b.status = 'refund_approved'),
           'late_rejected', count(*) filter (where b.status = 'late_rejected'),
           'refund_difference_total', coalesce(sum((select r.amount from clinic_reception.approval_case_refunds r where r.case_id = b.id and r.status = 'pending')), 0))
    into rows, summary
    from (select * from base order by created_at desc limit 500) b;
  return jsonb_build_object('rows', rows, 'summary', summary, 'me', me);
end $$;
revoke all on function public.clinic_finance_approval_cases(uuid, text) from public, anon;
grant execute on function public.clinic_finance_approval_cases(uuid, text) to authenticated;

-- ================================================================ patient bank accounts (owner q7, DESIGN §10) — encryption helpers
-- ONE key: Vault secret «rcm_patient_bank_key» (created ONLY after the owner approves; never printed). Missing → clear refusal.
create function clinic_finance.rcm_bank_key() returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text;
begin
  if to_regclass('vault.decrypted_secrets') is not null then
    execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into k using 'rcm_patient_bank_key';
  end if;
  if k is null or length(k) < 32 then
    raise exception 'مفتاح تشفير الحسابات البنكية لسه ماتفعّلش — محتاج موافقة الإدارة' using errcode = 'P0001'; end if;
  return k;
end $$;
create function clinic_finance.rcm_crypto_schema() returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s text;
begin
  select n.nspname into s from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'pgcrypto';
  if s is null then raise exception 'pgcrypto غير متاح على القاعدة' using errcode = 'P0001'; end if;
  return s;
end $$;
create function clinic_finance.rcm_bank_encrypt(p text) returns bytea language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare r bytea;
begin
  execute format('select %I.pgp_sym_encrypt($1, $2, %L)', clinic_finance.rcm_crypto_schema(), 'cipher-algo=aes256') into r using p, clinic_finance.rcm_bank_key();
  return r;
end $$;
create function clinic_finance.rcm_bank_decrypt(p bytea) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r text;
begin
  execute format('select %I.pgp_sym_decrypt($1, $2)', clinic_finance.rcm_crypto_schema()) into r using p, clinic_finance.rcm_bank_key();
  return r;
end $$;
create function clinic_finance.rcm_iban_hash(p_iban text) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r text;
begin
  execute format('select encode(%1$I.hmac($1, %1$I.digest(''iban-index:'' || $2, ''sha256'')::text, ''sha256''), ''hex'')', clinic_finance.rcm_crypto_schema())
    into r using p_iban, clinic_finance.rcm_bank_key();
  return r;
end $$;
create function clinic_finance.iban_normalize(p text) returns text language sql immutable as $$
  select upper(regexp_replace(coalesce(p, ''), '[[:space:]-]', '', 'g'))
$$;
-- same shape as 20261117010000_org_legal_profile.sql:63 + EG length 29 + ISO 13616 mod-97 = 1
create function clinic_finance.iban_valid(p text) returns boolean language plpgsql immutable as $$
declare v text := clinic_finance.iban_normalize(p); r text; m int := 0; ch text; i int;
begin
  if v !~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{10,30}$' then return false; end if;
  if left(v, 2) = 'EG' and length(v) <> 29 then return false; end if;
  r := substr(v, 5) || left(v, 4);
  for i in 1..length(r) loop
    ch := substr(r, i, 1);
    if ch between '0' and '9' then m := (m * 10 + ch::int) % 97; else m := (m * 100 + ascii(ch) - 55) % 97; end if;
  end loop;
  return m = 1;
end $$;
revoke all on function clinic_finance.rcm_bank_key(), clinic_finance.rcm_crypto_schema(), clinic_finance.rcm_bank_encrypt(text),
  clinic_finance.rcm_bank_decrypt(bytea), clinic_finance.rcm_iban_hash(text), clinic_finance.iban_normalize(text), clinic_finance.iban_valid(text)
  from public, anon, authenticated;

create function clinic_finance.patient_bank_masked(a clinic_finance.patient_bank_accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', a.id, 'patient_id', a.patient_id, 'branch_id', a.branch_id,
    'file_no', (select p.file_no from clinic_reception.patients p where p.id = a.patient_id),
    'bank_name', a.bank_name, 'holder_hint', a.holder_hint, 'last4', a.last4, 'iban_last4', a.iban_last4, 'status', a.status,
    'relationship', a.relationship, 'relationship_note', a.relationship_note,
    'shared_with_files', (select count(distinct b.patient_id) from clinic_finance.patient_bank_accounts b
                           where b.branch_id = a.branch_id and b.iban_hash = a.iban_hash and b.patient_id <> a.patient_id and b.status in ('pending', 'active')),
    'created_by', clinic_reception.admin_name(a.created_by), 'created_at', a.created_at, 'created_by_me', a.created_by = public.my_admin_id(),
    'approved_by', case when a.approved_by is null then null else clinic_reception.admin_name(a.approved_by) end, 'approved_at', a.approved_at)
$$;
revoke all on function clinic_finance.patient_bank_masked(clinic_finance.patient_bank_accounts) from public, anon, authenticated;

create function public.clinic_finance_patient_bank_command(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); role text; pat clinic_reception.patients%rowtype; br uuid; a clinic_finance.patient_bank_accounts%rowtype;
  holder text; bank text; accno text; iban text; h text; rel text; reln text; why text := btrim(coalesce(p_payload->>'reason', '')); old uuid; rows jsonb; q text;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  -- accountant + financial manager (+ super admin) only; every other role gets nothing (owner q7)
  if me is null or not (public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('super_admin')) then
    raise exception 'مفيش صلاحية' using errcode = '42501'; end if;
  role := case when public.has_role('financial_manager') then 'financial_manager' when public.has_role('accountant') then 'accountant' else 'super_admin' end;
  if p_action not in ('search', 'propose', 'approve', 'reject', 'reveal', 'retire') then raise exception 'إجراء غير معروف'; end if;

  if p_action = 'search' then
    q := nullif(btrim(coalesce(p_payload->>'q', '')), '');
    select coalesce(jsonb_agg(clinic_finance.patient_bank_masked(x) order by x.status = 'active' desc, x.created_at desc), '[]'::jsonb) into rows
      from clinic_finance.patient_bank_accounts x
     where x.id in (select b.id from clinic_finance.patient_bank_accounts b
                     where public.can_see_branch(b.branch_id) and b.status in ('pending', 'active')
                       and (nullif(p_payload->>'patient_id', '') is null or b.patient_id = (p_payload->>'patient_id')::uuid)
                       and (q is null or b.bank_name ilike '%' || q || '%' or exists (select 1 from clinic_reception.patients p where p.id = b.patient_id and p.file_no ilike '%' || q || '%'))
                     order by b.created_at desc limit 50);
    return jsonb_build_object('rows', rows);
  end if;

  if p_action = 'propose' then
    select * into pat from clinic_reception.patients where id = nullif(p_payload->>'patient_id', '')::uuid;
    if not found then raise exception 'المريض مش موجود'; end if;
    br := clinic_reception.rcm_ws_branch(pat.workspace_id);
    if not public.can_see_branch(br) then raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
    holder := btrim(regexp_replace(coalesce(p_payload->>'holder_name', ''), '\s+', ' ', 'g'));
    bank := btrim(coalesce(p_payload->>'bank_name', ''));
    accno := regexp_replace(coalesce(p_payload->>'account_no', ''), '[[:space:]-]', '', 'g');
    iban := clinic_finance.iban_normalize(p_payload->>'iban');
    if length(holder) < 3 or length(holder) > 120 then raise exception 'اكتب اسم صاحب الحساب'; end if;
    if length(bank) < 2 or length(bank) > 120 then raise exception 'اكتب اسم البنك'; end if;
    if accno !~ '^[0-9]{4,34}$' then raise exception 'رقم الحساب أرقام بس'; end if;
    if not clinic_finance.iban_valid(iban) then raise exception 'الـIBAN غلط — راجع الأرقام'; end if;
    rel := nullif(btrim(coalesce(p_payload->>'relationship', '')), '');
    reln := nullif(left(btrim(coalesce(p_payload->>'relationship_note', '')), 120), '');
    if rel is null or rel not in ('self', 'spouse', 'parent', 'child', 'sibling', 'relative', 'friend', 'employer', 'sponsor', 'other') then
      raise exception 'اختار صاحب الحساب يبقى إيه للمريض'; end if;
    if rel = 'other' and length(coalesce(reln, '')) < 2 then raise exception 'اكتب صاحب الحساب يبقى إيه للمريض'; end if;
    h := clinic_finance.rcm_iban_hash(iban);
    select * into a from clinic_finance.patient_bank_accounts b where b.branch_id = br and b.patient_id = pat.id and b.iban_hash = h and b.status in ('pending', 'active');
    if a.id is not null then
      return clinic_finance.patient_bank_masked(a) || jsonb_build_object('existing', true, 'message', 'الحساب ده محفوظ قبل كده للمريض — هنستخدمه');
    end if;
    insert into clinic_finance.patient_bank_accounts(branch_id, workspace_id, patient_id, holder_name_enc, account_no_enc, iban_enc, bank_name,
        holder_hint, last4, iban_last4, iban_hash, relationship, relationship_note, created_by)
    values (br, pat.workspace_id, pat.id, clinic_finance.rcm_bank_encrypt(holder), clinic_finance.rcm_bank_encrypt(accno), clinic_finance.rcm_bank_encrypt(iban), bank,
        left(holder, 2) || '***', right(accno, 4), right(iban, 4), h, rel, reln, me)
    returning * into a;
    insert into clinic_finance.patient_bank_account_log(account_id, action, actor_id, actor_role) values (a.id, 'propose', me, role);
    return clinic_finance.patient_bank_masked(a) || jsonb_build_object('existing', false, 'message', 'اتحفظ — مستني اعتماد شخص تاني');
  end if;

  select * into a from clinic_finance.patient_bank_accounts where id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or not public.can_see_branch(a.branch_id) then raise exception 'الحساب مش موجود'; end if;

  if p_action in ('approve', 'reject') then
    if a.status <> 'pending' then raise exception 'الحساب مش مستني اعتماد'; end if;
    if a.created_by = me then raise exception 'لازم شخص تاني يعتمد الحساب' using errcode = '42501'; end if;
    if p_action = 'reject' then
      if length(why) < 3 then raise exception 'اكتب السبب'; end if;
      update clinic_finance.patient_bank_accounts set status = 'rejected', approved_by = me, approved_at = now(), decided_reason = left(why, 300) where id = a.id returning * into a;
    else
      select id into old from clinic_finance.patient_bank_accounts where patient_id = a.patient_id and status = 'active' for update;
      if old is not null then
        update clinic_finance.patient_bank_accounts set status = 'retired', retired_at = now(), retired_by = me where id = old;
        insert into clinic_finance.patient_bank_account_log(account_id, action, actor_id, actor_role, reason) values (old, 'retire', me, role, 'اتبدّل بحساب جديد');
      end if;
      update clinic_finance.patient_bank_accounts set status = 'active', approved_by = me, approved_at = now(), replaces_id = old where id = a.id returning * into a;
    end if;
    insert into clinic_finance.patient_bank_account_log(account_id, action, actor_id, actor_role, reason) values (a.id, p_action, me, role, nullif(why, ''));
    return clinic_finance.patient_bank_masked(a);
  end if;

  if p_action = 'reveal' then
    -- the full number: the financial manager and the super admin (owner 2026-12-13); the accountant and everyone else see it masked
    if not (public.has_role('financial_manager') or public.has_role('super_admin')) then
      raise exception '«إظهار» الرقم الكامل للمدير المالي أو السوبر أدمن بس' using errcode = '42501'; end if;
    if a.status not in ('pending', 'active') then raise exception 'الحساب ده مش متفعّل'; end if;
    if length(why) < 3 then raise exception 'اكتب سبب الإظهار'; end if;
    insert into clinic_finance.patient_bank_account_log(account_id, action, actor_id, actor_role, reason) values (a.id, 'reveal', me, role, left(why, 300));
    return clinic_finance.patient_bank_masked(a) || jsonb_build_object('holder_name', clinic_finance.rcm_bank_decrypt(a.holder_name_enc),
      'account_no', clinic_finance.rcm_bank_decrypt(a.account_no_enc), 'iban', clinic_finance.rcm_bank_decrypt(a.iban_enc));
  end if;

  -- retire
  if a.status <> 'active' then raise exception 'الحساب مش متفعّل'; end if;
  if length(why) < 3 then raise exception 'اكتب السبب'; end if;
  update clinic_finance.patient_bank_accounts set status = 'retired', retired_at = now(), retired_by = me, decided_reason = left(why, 300) where id = a.id returning * into a;
  insert into clinic_finance.patient_bank_account_log(account_id, action, actor_id, actor_role, reason) values (a.id, 'retire', me, role, left(why, 300));
  return clinic_finance.patient_bank_masked(a);
end $$;
revoke all on function public.clinic_finance_patient_bank_command(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_patient_bank_command(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body end <<<
-- ===== the cycle with REAL live roles (everything below is rolled back) =====
create temp table rcm_result(step text, ok boolean, info text) on commit drop;
do $$
declare ws uuid; rec uuid; rec_u uuid; acc uuid; acc_u uuid; fm uuid; fm_u uuid; sup uuid; sup_u uuid; na uuid; na_u uuid;
  con uuid; svc uuid; prov uuid; pat uuid; proof text; inv uuid; ord uuid; ap uuid; inv_l uuid; ord_l uuid; ap_l uuid; ap_p uuid;
  cid uuid; cid_l uuid; cid_p uuid; recb uuid; recb_u uuid; via text; x jsonb; n int; j0 bigint; j1 bigint; rid uuid; acc_row uuid; e text; b numeric;
  v_ref text := 'TEST-RCM-' || left(replace(gen_random_uuid()::text, '-', ''), 10);
  procedure_as text;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  -- plain-admin picks (docs/LIVE-TESTS.md): active, signed in, no privileged extra role
  select a.id, a.user_id into rec, rec_u from public.admins a where a.active and a.role = 'reception' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
   order by a.created_at, a.id limit 1;
  select a.id, a.user_id into acc, acc_u from public.admins a where a.active and a.role = 'accountant' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','financial_manager'))
   order by a.created_at, a.id limit 1;
  select a.id, a.user_id into fm, fm_u from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at, a.id limit 1;
  select a.id, a.user_id into sup, sup_u from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at, a.id limit 1;
  select a.id, a.user_id into na, na_u from public.admins a where a.active and a.role = 'customer_service' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner','reception'))
   order by a.created_at, a.id limit 1;
  -- no plain customer-service account: any active signed-in account whose money scope is 'none' under its own claims
  if na is null then
    for na, na_u in select a.id, a.user_id from public.admins a where a.active and a.user_id is not null
                       and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id
                                        and e.role in ('super_admin','general_manager','financial_manager','accountant','owner','reception','rcm_preauth_officer'))
                       and a.role not in ('super_admin','general_manager','financial_manager','accountant','reception')
                     order by a.created_at, a.id loop
      perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
      exit when public.money_scope() = 'none';
      na := null; na_u := null;
    end loop;
  end if;
  -- step 13 runs the REAL booking command chain, which has the reception shift guard: a plain reception user the guard does not lock
  for recb, recb_u in select a.id, a.user_id from public.admins a where a.active and a.role = 'reception' and a.user_id is not null
       and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     order by a.created_at, a.id loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', recb_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', recb_u::text, true);
    exit when to_regprocedure('clinic_reception.shift_guard_state()') is null or not coalesce((clinic_reception.shift_guard_state()->>'locked')::boolean, false);
    recb := null; recb_u := null;
  end loop;
  insert into rcm_result values ('00 roles: live workspace, plain reception, accountant, financial manager, super admin (customer service / no-money account optional)',
    ws is not null and rec_u is not null and acc_u is not null and fm_u is not null and sup_u is not null,
    'found: ws ' || (ws is not null) || ' rec ' || (rec_u is not null) || ' acc ' || (acc_u is not null) || ' fm ' || (fm_u is not null) || ' sup ' || (sup_u is not null) || ' no-money ' || (na_u is not null) || ' reception without shift lock ' || (recb_u is not null));
  select o.name into proof from storage.objects o where o.bucket_id = 'booking-discount-cards' order by o.created_at desc limit 1;

  -- an after-service case: a paid service of the last 12 days with an active contract price for that service, nothing on it
  select i.id, o.id, v.appointment_id, k.id into inv, ord, ap, con
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id join clinic_reception.visits v on v.id = o.visit_id
    cross join lateral (select c.id from public.contracting_entity_contracts c join public.contracting_entities en on en.id = c.entity_id
                         where c.status = 'active' and en.category = 'insurance'
                           and (clinic_reception.payer_price(c.id, o.service_id, clinic_reception.cairo_day(i.created_at))->>'price')::numeric >= 1
                         -- prefer a contract price ABOVE the cash price (exercises the owner's 2026-12-13 uplift), else any
                         order by (clinic_reception.payer_price(c.id, o.service_id, clinic_reception.cairo_day(i.created_at))->>'price')::numeric * o.quantity > i.amount desc, c.id
                         limit 1) k
   where i.workspace_id = ws and i.kind = 'service' and o.status = 'completed' and i.created_at > now() - interval '12 days'
     and coalesce(o.discount, 0) = 0 and o.entitlement_id is null and not clinic_reception.is_consultation(o.service_id)
     and clinic_reception.due(i.id) = 0 and i.payer_amount = 0 and coalesce(i.credit_amount, 0) = 0
     and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id)
     and not exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.status in ('pending', 'approved'))
   order by (o.doctor_fee > 0) desc, i.created_at desc limit 1;
  insert into rcm_result values ('01 a live paid service with an active contract price (after-service case)', inv is not null and proof is not null,
    'case found ' || (inv is not null) || ' · approval photo object found ' || (proof is not null));
  if inv is null or rec_u is null or acc_u is null or fm_u is null then return; end if;
  update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = con, payer_pending = true where id = ap;
  cid := clinic_reception.approval_case_start(ap, ord, rec, 'live-test');

  -- 02 customer service: no money, no write; bank + finance list refused
  if na_u is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', na_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', na_u::text, true);
    n := 0;
    begin x := public.clinic_reception_approval(ws, 'view', jsonb_build_object('case_id', cid), null); if x ? 'temp_paid' then n := n - 10; end if; exception when others then null; end;
    begin perform public.clinic_reception_approval(ws, 'record', jsonb_build_object('case_id', cid, 'auth_ref', 'T-1', 'coverage_percent', 80, 'proof_path', proof), gen_random_uuid()); exception when others then n := n + 1; end;
    begin perform public.clinic_reception_approval(ws, 'confirm', jsonb_build_object('case_id', cid), gen_random_uuid()); exception when others then n := n + 1; end;
    begin perform public.clinic_finance_patient_bank_command('search', '{}'); exception when others then n := n + 1; end;
    begin perform public.clinic_finance_approval_cases(null, null); exception when others then n := n + 1; end;
    insert into rcm_result values ('02 customer service / no-money account: no amounts, record / confirm / bank / finance list refused', n = 4, n || ' of 4');
  else insert into rcm_result values ('02 customer service / no-money account', true, 'skipped: no such account on live');
  end if;

  -- 03 reception records (inside 15 days) — then cannot confirm its own record
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    x := public.clinic_reception_approval(ws, 'record', jsonb_build_object('case_id', cid, 'auth_ref', 'TEST-AUTH-1', 'coverage_percent', 80, 'proof_path', proof), gen_random_uuid());
    insert into rcm_result values ('03 reception records the approval (day ' || (x->>'days_passed') || ' of 15)', x->>'status' = 'recorded' and (x->>'can_confirm')::boolean = false,
      'status ' || (x->>'status') || ' · bucket ' || coalesce(x->>'bucket', '-'));
  exception when others then insert into rcm_result values ('03 reception records the approval', false, sqlerrm); end;
  n := 0;
  begin perform public.clinic_reception_approval(ws, 'confirm', jsonb_build_object('case_id', cid), gen_random_uuid()); exception when others then n := n + 1; end;
  begin perform public.clinic_finance_patient_bank_command('search', '{}'); exception when others then n := n + 1; end;
  begin perform public.clinic_finance_approval_cases(null, null); exception when others then n := n + 1; end;
  insert into rcm_result values ('04 reception: confirm / bank / finance list refused', n = 3, n || ' of 3');

  -- 05 accountant confirms → approval_conversion request; cannot decide
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    x := public.clinic_reception_approval(ws, 'confirm', jsonb_build_object('case_id', cid), gen_random_uuid());
    rid := (x->'pending_request'->>'id')::uuid;
    insert into rcm_result values ('05 accountant confirms → «اعتماد تحويل موافقة» request', x->>'status' = 'confirmed' and rid is not null
      and (select kind from clinic_reception.requests where id = rid) = 'approval_conversion', 'confirmed by ' || (x->'confirmed'->>'role_label'));
  exception when others then insert into rcm_result values ('05 accountant confirms', false, sqlerrm); end;
  begin perform public.clinic_reception_approval(ws, 'decide', jsonb_build_object('request_id', rid, 'approve', true), gen_random_uuid());
    insert into rcm_result values ('06 accountant cannot approve', false, 'approved!');
  exception when others then insert into rcm_result values ('06 accountant cannot approve', true, 'refused'); end;

  -- 07 financial manager approves → conversion posted, invoice 1122 = 0, claim = J
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  select count(*) into j0 from clinic_reception.journal where workspace_id = ws;
  begin
    x := public.clinic_reception_approval(ws, 'decide', jsonb_build_object('request_id', rid, 'approve', true), gen_random_uuid());
    insert into rcm_result values ('07 FM approves → after-service conversion posted',
      x->>'status' = 'approved' and x->'conversion'->>'mode' = 'after_service'
        and clinic_reception.balance(ws, '1122', 'invoice_id', inv::text) = (x->'conversion'->>'patient_due')::numeric
        and (select amount from clinic_reception.claims where invoice_id = inv) = (select payer_share from clinic_reception.approval_cases where id = cid)
        and (select count(*) from clinic_reception.journal j where j.workspace_id = ws and j.dimensions->>'approval_case_id' = cid::text) >= 2
        and not exists (select 1 from clinic_reception.journal j where j.dimensions->>'approval_case_id' = cid::text and j.finance_entry_id is null
                          and (select mode from clinic_reception.workspaces where id = ws) = 'live'),
      'journal rows +' || ((select count(*) from clinic_reception.journal where workspace_id = ws) - j0) || ' · credit ' || coalesce(x->'conversion'->>'credit', '-')
        || ' · doctor cut ' || coalesce(x->'conversion'->>'doctor_fee_cut', '-') || ' · doctor debt ' || coalesce(x->'conversion'->>'doctor_debt', '-')
        || ' · uplift ' || coalesce(x->'conversion'->>'uplift', '-') || ' · patient due ' || coalesce(x->'conversion'->>'patient_due', '-'));
  exception when others then insert into rcm_result values ('07 FM approves → after-service conversion posted', false, sqlerrm); end;

  -- 08 refund request (reception) ≤ X → FM approves
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    b := least((select credit_remaining from clinic_reception.approval_cases where id = cid), clinic_reception.credit_free(ws, (select patient_id from clinic_reception.approval_cases where id = cid)));
    if b > 0 then
      x := public.clinic_reception_approval(ws, 'request_refund', jsonb_build_object('case_id', cid, 'amount', least(b, 10)), gen_random_uuid());
      perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
      x := public.clinic_reception_approval(ws, 'decide', jsonb_build_object('case_id', cid, 'approve', true), gen_random_uuid());
      insert into rcm_result values ('08 refund requested by reception, approved by FM', x->>'status' = 'approved', 'refund status ' || (x->>'status'));
    else insert into rcm_result values ('08 refund requested by reception, approved by FM', true, 'skipped: no difference left on this case'); end if;
  exception when others then insert into rcm_result values ('08 refund request + FM approval', false, sqlerrm); end;

  -- 09 bank accounts: the key is the owner's decision — without it the server refuses clearly
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    x := public.clinic_finance_patient_bank_command('propose', jsonb_build_object('patient_id', (select patient_id from clinic_reception.approval_cases where id = cid),
           'holder_name', 'TEST HOLDER', 'bank_name', 'TEST BANK', 'account_no', '1234567890', 'iban', 'EG380019000500000000263180002', 'relationship', 'self'));
    insert into rcm_result values ('09 bank account proposed (key present) — pending a second person', x->>'status' = 'pending' and not (x ? 'iban'), 'status ' || (x->>'status'));
  exception when others then
    insert into rcm_result values ('09 bank account without the Vault key → clear refusal', sqlerrm like '%مفتاح تشفير الحسابات البنكية%', sqlerrm);
  end;

  -- 10 accountant records the bank transfer (in-txn test account when the key is missing), Dr 2150 / Cr 1112, FM cannot pay what it approved
  if exists (select 1 from clinic_reception.approval_case_refunds where case_id = cid and status = 'approved') then
    select id into acc_row from clinic_finance.patient_bank_accounts where patient_id = (select patient_id from clinic_reception.approval_cases where id = cid) and status = 'active';
    if acc_row is null then
      insert into clinic_finance.patient_bank_accounts(branch_id, workspace_id, patient_id, holder_name_enc, account_no_enc, iban_enc, bank_name, holder_hint, last4, iban_last4,
          iban_hash, relationship, status, created_by, approved_by, approved_at)
      select c.branch_id, c.workspace_id, c.patient_id, '\x00', '\x00', '\x00', 'TEST BANK', 'TE***', '7890', '0002', 'test-' || gen_random_uuid(), 'self', 'active', acc, fm, now()
        from clinic_reception.approval_cases c where c.id = cid returning id into acc_row;
    end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    begin perform public.clinic_reception_approval(ws, 'pay_refund', jsonb_build_object('case_id', cid, 'bank_account_id', acc_row, 'reference', v_ref), gen_random_uuid());
      insert into rcm_result values ('10a FM cannot record the transfer of a refund it approved', false, 'recorded!');
    exception when others then insert into rcm_result values ('10a FM cannot record the transfer of a refund it approved', true, 'refused'); end;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
    begin
      x := public.clinic_reception_approval(ws, 'pay_refund', jsonb_build_object('case_id', cid, 'bank_account_id', acc_row, 'reference', v_ref), gen_random_uuid());
      insert into rcm_result values ('10b accountant records the bank transfer → Dr 2150 / Cr 1112',
        x->>'status' = 'paid' and exists (select 1 from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
          where j.source = 'approval_refund' and j.source_id = (x->>'refund_id')::uuid and l.account = '1112' and l.credit > 0)
          and not exists (select 1 from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
          where j.source = 'approval_refund' and j.source_id = (x->>'refund_id')::uuid and l.account in ('1111', '1115', '2135')),
        'case ' || (x->'case'->>'status'));
    exception when others then insert into rcm_result values ('10b accountant records the bank transfer', false, sqlerrm); end;
  end if;

  -- 11 no direct table access for the client role
  n := 0;
  begin set local role authenticated; perform 1 from clinic_finance.patient_bank_accounts limit 1; exception when others then n := n + 1; end;
  reset role;
  begin set local role authenticated; perform 1 from clinic_reception.approval_cases limit 1; exception when others then n := n + 1; end;
  reset role;
  insert into rcm_result values ('11 authenticated cannot read the new tables directly', n = 2, n || ' of 2 refused');

  -- 12 day 16+: late_rejected from the server, nothing posted
  select i.id, o.id, v.appointment_id into inv_l, ord_l, ap_l
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id join clinic_reception.visits v on v.id = o.visit_id
   where i.workspace_id = ws and i.kind = 'service' and o.status = 'completed' and i.created_at between now() - interval '60 days' and now() - interval '17 days'
     and not clinic_reception.is_consultation(o.service_id) and coalesce(o.discount, 0) = 0 and o.entitlement_id is null
     and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
   order by i.created_at desc limit 1;
  if inv_l is not null then
    update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = con, payer_pending = true where id = ap_l;
    cid_l := clinic_reception.approval_case_start(ap_l, ord_l, rec, 'live-test');
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    select count(*) into j0 from clinic_reception.journal;
    begin
      x := public.clinic_reception_approval(ws, 'record', jsonb_build_object('case_id', cid_l, 'auth_ref', 'TEST-LATE', 'coverage_percent', 80, 'proof_path', proof), gen_random_uuid());
      select count(*) into j1 from clinic_reception.journal;
      insert into rcm_result values ('12 approval after 15 days → late_rejected, nothing posted', x->>'status' = 'late_rejected' and j1 = j0, 'days ' || (x->>'days_passed'));
    exception when others then insert into rcm_result values ('12 approval after 15 days', false, sqlerrm); end;
  else insert into rcm_result values ('12 approval after 15 days', true, 'skipped: no service 17–60 days old'); end if;

  -- 13 booking with «الموافقة مستنية» through the REAL command chain (set_payer), then a before-service conversion
  select k.id, s.id into con, svc from clinic_reception.services s
    cross join lateral (select c.id from public.contracting_entity_contracts c join public.contracting_entities en on en.id = c.entity_id
                         where c.status = 'active' and en.category = 'insurance' and coalesce((clinic_reception.payer_price(c.id, s.id, clinic_reception.rcm_today())->>'blocked')::boolean, true) = false
                         order by c.id limit 1) k
   where s.workspace_id = ws and not clinic_reception.is_consultation(s.id) order by s.id limit 1;
  select a.provider_id, a.patient_id into prov, pat from clinic_reception.appointments a where a.workspace_id = ws and a.status = 'completed' order by a.created_at desc limit 1;
  if svc is not null then
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, created_by, status)
      values (ws, pat, prov, svc, now() + interval '30 days', now() + interval '30 days 15 minutes', rec, 'booked') returning id into ap_p;
    if recb_u is not null then
      perform set_config('request.jwt.claims', jsonb_build_object('sub', recb_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', recb_u::text, true);
      via := 'command chain';
    else
      perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
      via := 'set_payer wrapper directly (every reception user is shift-locked today)';
    end if;
    begin
      n := 0;
      begin
        if recb_u is not null then
          perform public.clinic_reception_command(ws, 'set_payer', jsonb_build_object('id', ap_p, 'payer_kind', 'contract', 'payer_contract_id', con, 'payer_coupon_no', 'TEST-77'), gen_random_uuid());
        else perform clinic_reception.set_payer(ws, ap_p, jsonb_build_object('payer_kind', 'contract', 'payer_contract_id', con, 'payer_coupon_no', 'TEST-77'), rec); end if;
      exception when others then if sqlerrm like '%موافقة%' then n := 1; else n := -1; e := sqlerrm; end if; end;
      if recb_u is not null then
        x := public.clinic_reception_command(ws, 'set_payer', jsonb_build_object('id', ap_p, 'payer_kind', 'contract', 'payer_contract_id', con, 'payer_coupon_no', 'TEST-77', 'payer_pending', true), gen_random_uuid());
      else
        x := clinic_reception.set_payer(ws, ap_p, jsonb_build_object('payer_kind', 'contract', 'payer_contract_id', con, 'payer_coupon_no', 'TEST-77', 'payer_pending', true), rec);
      end if;
      cid_p := (select c.id from clinic_reception.approval_cases c where c.appointment_id = ap_p and c.status = 'cash_temporary');
      insert into rcm_result values ('13 hard gate stays default; booking «الموافقة مستنية» saved without approval no / photo',
        n = 1 and (select payer_pending from clinic_reception.appointments where id = ap_p) and cid_p is not null,
        'via ' || via || ' · gate refusal ' || case n when 1 then 'approval no / photo' when -1 then 'other: ' || e else 'none' end || ' · case ' || (cid_p is not null));
      x := public.clinic_reception_approval(ws, 'record', jsonb_build_object('case_id', cid_p, 'auth_ref', 'TEST-PRE', 'approved_amount', round((clinic_reception.payer_price(con, svc, clinic_reception.rcm_today())->>'price')::numeric / 2, 2), 'proof_path', proof), gen_random_uuid());
      perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
      x := public.clinic_reception_approval(ws, 'confirm', jsonb_build_object('case_id', cid_p), gen_random_uuid());
      -- 14 the FM confirmed → the FM cannot approve, the super admin can
      begin perform public.clinic_reception_approval(ws, 'decide', jsonb_build_object('case_id', cid_p, 'approve', true), gen_random_uuid()); e := 'approved!';
      exception when others then e := 'refused'; end;
      perform set_config('request.jwt.claims', jsonb_build_object('sub', sup_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sup_u::text, true);
      select count(*) into j0 from clinic_reception.journal;
      x := public.clinic_reception_approval(ws, 'decide', jsonb_build_object('case_id', cid_p, 'approve', true), gen_random_uuid());
      select count(*) into j1 from clinic_reception.journal;
      insert into rcm_result values ('14 FM-confirmed → FM refused, super admin approves; before-service = nothing posted, pending cleared',
        e = 'refused' and x->'conversion'->>'mode' = 'before_service' and j1 = j0
          and not (select payer_pending from clinic_reception.appointments where id = ap_p)
          and (select payer_auth_ref from clinic_reception.appointments where id = ap_p) = 'TEST-PRE', 'FM ' || e);
    exception when others then insert into rcm_result values ('13/14 pending booking + before-service conversion', false, sqlerrm); end;
  else insert into rcm_result values ('13/14 pending booking', false, 'no service with an active contract price'); end if;
end $$;
select step, ok, info from rcm_result order by step;
rollback;
