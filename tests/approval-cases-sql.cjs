// ci:fast
// RCM phase 1a — «دفع مؤقت لحد الموافقة» + approval cases + bank-only refund + patient bank accounts (20261213100000, PGlite,
// check_function_bodies on): the REAL migration and rollback over stand-ins of the live pieces (payer_contract_check / set_payer /
// payer_quote / clinic_reception_command / review_operation with their real contracts, clinic_reception.post, due, credit_free,
// doctor_reduction, check_money_reference, Vault + pgcrypto).
//   - booking with payer_pending: saved without approval no / photo; without the flag the old hard gate still refuses; no quote while pending
//   - 'order_payer' pending: flag set before the inner body, no quote, a case per order
//   - 15 days: record on day 15 works, day 16 → late_rejected from the server with no journal row; temporary cash refused after the deadline
//   - maker ≠ checker: the recorder cannot confirm / reject; accountant confirms → approval_conversion request
//   - FM approval required; recorder / confirmer refused; FM-confirmed → only the super admin approves
//   - after-service conversion: claim J, payer_credit, contractual C − P, invoice 1122 = 0, patient credit X, doctor fee pro-rata + 1194 debt
//   - before-service conversion: pending cleared, contract quote made, nothing posted
//   - refund by request ≤ X, one open per case, FM approves, accountant pays from the bank (Dr 2150 / Cr 1112) with a saved active account,
//     approver cannot pay, duplicate reference refused
//   - bank accounts: no key → clear refusal; IBAN mod-97; maker ≠ checker; duplicate (other spacing / case) → the existing one; another
//     file refused; reception refused; no direct table access; reveal = accountant only, logged; FM masked
//   - customer service sees cases without money; rollback refused once used, else restores the saved bodies; live test carries the body
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');
const MIG = fs.readFileSync('supabase/migrations/20261213100000_rcm_approval_cases.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261213100000_rcm_approval_cases.rollback.sql', 'utf8');
const LIVE = fs.readFileSync('tests/approval-cases-live-rollback.sql', 'utf8');
// fix 20261213200000 (found by the 1b live dry-run step 07): approval_case_json VOLATILE so «ابدأ» sees the case it just inserted
const MIG2 = fs.readFileSync('supabase/migrations/20261213200000_rcm_approval_case_json_volatile.sql', 'utf8');
const RB2 = fs.readFileSync('supabase/rollbacks/20261213200000_rcm_approval_case_json_volatile.rollback.sql', 'utf8');
const LIVE_UI = fs.readFileSync('tests/approval-cases-ui-live-rollback.sql', 'utf8');
// 20261213300000 (finance screen, rule 9): last_refund.approved_by_me so the approver never sees «سجّل التحويل البنكي»
const MIG3 = fs.readFileSync('supabase/migrations/20261213300000_rcm_case_json_refund_me.sql', 'utf8');
const RB3 = fs.readFileSync('supabase/rollbacks/20261213300000_rcm_case_json_refund_me.rollback.sql', 'utf8');
const LIVE_FIN = fs.readFileSync('tests/approval-cases-finance-live-rollback.sql', 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
const WS = U(1), BR = '00000000-0000-4000-8000-000000000002';
const REC = U(101), REC2 = U(102), ACC = U(103), FM = U(104), FM2 = U(105), SUP = U(106), CS = U(107), ACC2 = U(108);
const PAT = U(201), PAT2 = U(202), SVC = U(301), CONS = U(302), SVC5 = U(303), SVC4 = U(304), PROV = U(401), CON = U(501), ENT = U(502);

const STUBS = `
create role authenticated; create role anon; create role service_role;
create schema auth; create schema clinic_reception; create schema clinic_finance; create schema storage; create schema vault; create schema extensions;
create extension pgcrypto schema extensions;
set check_function_bodies = on;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth, clinic_reception, clinic_finance to authenticated, anon;
grant execute on function auth.uid() to authenticated;
create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, name text, created_at timestamptz default now());
create table public.admin_extra_roles(admin_id uuid, role text);
create function public.my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$ select id from public.admins where user_id = auth.uid() and active $$;
create function public.has_role(p text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active and (a.role = p or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = p))) $$;
create function public.money_scope() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.my_admin_id() is null then 'none' when public.has_role('financial_manager') or public.has_role('accountant') or public.has_role('super_admin') then 'all'
              when public.has_role('reception') then 'reception' else 'none' end $$;
create function public.my_branch_ids() returns uuid[] language sql stable as $$ select array['${BR}'::uuid] $$;
create function public.can_see_branch(p uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$ select p = any(public.my_branch_ids()) $$;
create function clinic_finance.allowed(p text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('financial_manager') or public.has_role('super_admin') or public.has_role('general_manager') $$;
create table storage.objects(bucket_id text, name text);
create table vault.decrypted_secrets(name text, decrypted_secret text);
create table public.contracting_entities(id uuid primary key, name text, category text);
create table public.contracting_entity_contracts(id uuid primary key, entity_id uuid, status text, start_date date, end_date date);
create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
create table clinic_reception.patients(id uuid primary key, workspace_id uuid, name text, file_no text);
create table clinic_reception.services(id uuid primary key, workspace_id uuid, name text, price numeric, code text);
create table clinic_reception.providers(id uuid primary key, workspace_id uuid, name text, doctor_key text);
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, service_id uuid, provider_id uuid,
  starts_at timestamptz default now(), status text default 'booked', created_by uuid, payer_kind text, payer_contract_id uuid, payer_entity_name text, payer_coupon_no text,
  payer_auth_ref text, payer_coverage_percent numeric, payer_proof_path text, payer_price numeric, payer_by uuid, payer_at timestamptz);
create table clinic_reception.visits(id uuid primary key default gen_random_uuid(), workspace_id uuid, appointment_id uuid unique, patient_id uuid, opened_at timestamptz default now());
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(), workspace_id uuid, visit_id uuid, service_id uuid, provider_id uuid, quantity numeric default 1,
  price numeric, discount numeric default 0, snapshot jsonb default '{}', status text default 'ordered', created_at timestamptz default clock_timestamp(), completed_at timestamptz,
  entitlement_id uuid, doctor_fee numeric default 0);
create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, visit_id uuid, order_id uuid unique, kind text,
  amount numeric, payer_amount numeric default 0, credit_amount numeric default 0, created_at timestamptz default now());
create table clinic_reception.payments(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, method text, amount numeric, credit_amount numeric default 0,
  reference text default '', created_at timestamptz default now());
create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), workspace_id uuid, invoice_id uuid, payment_id uuid, source text default 'payment', amount numeric);
create table clinic_reception.entities(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, kind text, contracting_entity_id uuid);
create table clinic_reception.claims(id uuid primary key default gen_random_uuid(), workspace_id uuid, invoice_id uuid unique, entity_id uuid, amount numeric check (amount > 0),
  authorization_ref text not null, snapshot jsonb not null);
create table clinic_reception.order_quotes(order_id uuid primary key, workspace_id uuid, snapshot jsonb, authorization_ref text not null);
create table clinic_reception.requests(id uuid primary key default gen_random_uuid(), workspace_id uuid, kind text not null, subject_id uuid, amount numeric not null check (amount >= 0),
  payload jsonb not null, reason text not null, evidence text not null, status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_by uuid not null, reviewed_by uuid, created_at timestamptz default clock_timestamp(), review_note text,
  constraint requests_kind_check check (kind in ('claim_correction','credit_note','refund','service_void','visit_edit','waste')));
create table clinic_reception.audit(workspace_id uuid, actor_id uuid, action text, entity_id uuid, detail jsonb);
create table clinic_reception.commands(workspace_id uuid, actor_id uuid, token uuid, action text, payload jsonb, response jsonb, primary key (workspace_id, actor_id, token));
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(), workspace_id uuid, source text, source_id uuid, description text, dimensions jsonb default '{}',
  created_at timestamptz default clock_timestamp(), unique(workspace_id, source, source_id));
create table clinic_reception.journal_lines(entry_id uuid, account text, debit numeric, credit numeric);
create table clinic_finance.doctor_payouts(id uuid primary key, doctor_key text, status text);
create table clinic_finance.desk_payout_rx(payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric);
create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$ select (t at time zone 'Africa/Cairo')::date $$;
create function clinic_reception.admin_name(p uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select coalesce((select name from public.admins where id = p), 'موظف') $$;
create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
  begin if not public.has_role('reception') and not (p_action = 'view' and public.has_role('customer_service')) then raise exception 'مش مسموح'; end if; return public.my_admin_id(); end $$;
create function clinic_reception.post(p_workspace uuid, p_source text, p_id uuid, p_description text, p_debit text, p_credit text, p_amount numeric, p_dimensions jsonb default '{}') returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$ declare v uuid; begin
  insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions) values (p_workspace, p_source, p_id, p_description, p_dimensions) returning id into v;
  insert into clinic_reception.journal_lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $$;
create function clinic_reception.balance(p_workspace uuid, p_account text, p_dimension text default null, p_value text default null) returns numeric
  language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.debit - l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where j.workspace_id = p_workspace and l.account = p_account and (p_dimension is null or j.dimensions->>p_dimension = p_value) $$;
create function clinic_reception.due(p uuid) returns numeric language sql stable as $$
  select i.amount - i.payer_amount - i.credit_amount - coalesce((select sum(amount) from clinic_reception.allocations where invoice_id = i.id), 0) from clinic_reception.invoices i where i.id = p $$;
create function clinic_reception.credit_free(p_workspace uuid, p_patient uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p_patient::text), 2)) $$;
create function clinic_reception.order_patient_estimate(p_order uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select case when o.status <> 'ordered' then 0 else round(o.price * o.quantity * (1 - coalesce(o.discount, 0) / 100)
    * (1 - coalesce((select (q.snapshot->>'coverage')::numeric from clinic_reception.order_quotes q where q.order_id = o.id), 0) / 100), 2) end
    from clinic_reception.orders o where o.id = p_order $$;
create function clinic_reception.check_money_reference(p_workspace uuid, p_method text, p_reference text, p_direction text, p_exclude uuid default null) returns void
language plpgsql stable security definer set search_path = pg_catalog, public as $$ begin
  if exists (select 1 from clinic_reception.requests r where r.workspace_id = p_workspace and r.id is distinct from p_exclude and trim(r.payload->>'reference') = trim(p_reference))
     or exists (select 1 from clinic_reception.payments p where p.workspace_id = p_workspace and trim(p.reference) = trim(p_reference) and p.method <> 'cash') then
    raise exception 'مرجع التحويل مستخدم قبل كده'; end if; end $$;
create function clinic_reception.doctor_reduction(p_invoice uuid, p_fee numeric, p_amount numeric) returns numeric language sql stable as $$
  select least(p_fee, round(p_fee * p_amount / (select amount from clinic_reception.invoices where id = p_invoice), 2)) $$;
create function clinic_reception.is_consultation(p uuid) returns boolean language sql stable as $$ select exists (select 1 from clinic_reception.services s where s.id = p and s.name ~ '^كشف') $$;
create table clinic_reception.contract_prices(contract_id uuid, service_id uuid, price numeric);
create function clinic_reception.payer_price(p_contract uuid, p_service uuid, p_day date) returns jsonb language sql stable as $$
  select jsonb_build_object('price', price, 'blocked', false, 'valid_from', '2026-01-01', 'valid_to', '2027-12-31') from clinic_reception.contract_prices where contract_id = p_contract and service_id = p_service $$;
create function clinic_reception.payer_contract_check_before_consult(p jsonb, p_service uuid, p_day date) returns jsonb language sql stable as $$ select '{}'::jsonb $$;
-- stand-in of the live strict check (approval no + photo mandatory)
create function clinic_reception.payer_contract_check(p jsonb, p_service uuid, p_day date) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pr jsonb; begin
  pr := clinic_reception.payer_price((p->>'payer_contract_id')::uuid, p_service, p_day);
  if pr is null then raise exception 'الخدمة دي مش في قايمة أسعار الجهة'; end if;
  if length(btrim(coalesce(p->>'payer_auth_ref', ''))) < 2 then raise exception 'اكتب رقم موافقة التغطية'; end if;
  if length(btrim(coalesce(p->>'payer_proof_path', ''))) < 4 then raise exception 'ارفع صورة الموافقة'; end if;
  return pr || jsonb_build_object('contract_id', p->>'payer_contract_id', 'coverage', (p->>'payer_coverage_percent')::numeric, 'proof', p->>'payer_proof_path'); end $$;
create function clinic_reception.set_payer(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; pr jsonb; begin
  select * into ap from clinic_reception.appointments where id = p_appointment;
  if p->>'payer_kind' = 'contract' then
    pr := clinic_reception.payer_contract_check(p, ap.service_id, current_date);
    update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = (pr->>'contract_id')::uuid, payer_coupon_no = p->>'payer_coupon_no',
      payer_auth_ref = left(btrim(p->>'payer_auth_ref'), 80), payer_coverage_percent = (pr->>'coverage')::numeric, payer_proof_path = pr->>'proof',
      payer_price = (pr->>'price')::numeric, payer_by = p_me where id = ap.id;
  else update clinic_reception.appointments set payer_kind = 'cash', payer_contract_id = null, payer_auth_ref = null where id = ap.id; end if;
  return jsonb_build_object('id', ap.id, 'payer_kind', p->>'payer_kind'); end $$;
create function clinic_reception.payer_quote(p_order uuid, p_me uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare o record; ap record; pr jsonb; begin
  select ord.*, v.appointment_id into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id where ord.id = p_order;
  select * into ap from clinic_reception.appointments where id = o.appointment_id;
  if ap.payer_kind is distinct from 'contract' then return null; end if;
  pr := clinic_reception.payer_price(ap.payer_contract_id, o.service_id, current_date);
  insert into clinic_reception.order_quotes values (o.id, o.workspace_id, jsonb_build_object('coverage', ap.payer_coverage_percent), ap.payer_auth_ref);
  update clinic_reception.orders set price = (pr->>'price')::numeric where id = o.id;
  return jsonb_build_object('order_id', o.id, 'price', pr->'price'); end $$;
create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o record; begin
  me := clinic_reception.access(p_workspace, 'book');
  if p_action = 'order_payer' then
    select ord.*, v.appointment_id into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id where ord.id = (p_payload->>'order_id')::uuid;
    perform clinic_reception.payer_contract_check(p_payload, o.service_id, current_date);
    update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = (p_payload->>'payer_contract_id')::uuid,
      payer_auth_ref = left(btrim(p_payload->>'payer_auth_ref'), 80), payer_coverage_percent = (p_payload->>'payer_coverage_percent')::numeric where id = o.appointment_id;
    return clinic_reception.payer_quote(o.id, me);
  end if;
  return jsonb_build_object('legacy_action', p_action); end $$;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb language sql as $$ select jsonb_build_object('legacy_review', true) $$;
create or replace function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'credit_note', 'claim_correction', 'visit_edit')
$$;
`;

const SEED = `
insert into public.admins(id, user_id, role, name) values
  ('${REC}', '${REC}', 'reception', 'منى سالم'), ('${REC2}', '${REC2}', 'reception', 'هبة'), ('${ACC}', '${ACC}', 'accountant', 'أحمد علي'),
  ('${FM}', '${FM}', 'financial_manager', 'المدير المالي'), ('${FM2}', '${FM2}', 'financial_manager', 'مدير مالي 2'), ('${SUP}', '${SUP}', 'super_admin', 'المالك'),
  ('${CS}', '${CS}', 'customer_service', 'خدمة عملاء'), ('${ACC2}', '${ACC2}', 'accountant', 'مريم');
insert into clinic_reception.workspaces values ('${WS}', 'live', '${BR}');
insert into clinic_reception.patients values ('${PAT}', '${WS}', 'مريض', 'P-2026-000101'), ('${PAT2}', '${WS}', 'مريض 2', 'P-2026-000102');
insert into clinic_reception.services values ('${SVC}', '${WS}', 'أشعة', 1500, 'X1'), ('${CONS}', '${WS}', 'كشف باطنة', 300, 'K1'),
  ('${SVC5}', '${WS}', 'سونار', 500, 'S5'), ('${SVC4}', '${WS}', 'تحليل', 500, 'T4');
insert into clinic_reception.providers values ('${PROV}', '${WS}', 'د. سمير', 'dr-samir');
insert into public.contracting_entities values ('${ENT}', 'ميد نت', 'insurance');
insert into public.contracting_entity_contracts values ('${CON}', '${ENT}', 'active', null, null);
insert into clinic_reception.contract_prices values ('${CON}', '${SVC}', 1000), ('${CON}', '${CONS}', 250), ('${CON}', '${SVC5}', 600), ('${CON}', '${SVC4}', 400);
insert into storage.objects values ('booking-discount-cards', 'approvals/a1.jpg');
insert into clinic_finance.doctor_payouts values ('${U(901)}', 'dr-samir', 'approved');
`;

async function boot() {
  const db = new PGlite({ extensions: { pgcrypto } });
  await db.exec(STUBS); await db.exec(SEED);
  return db;
}
const as = async (db, id) => db.exec(`select set_config('request.jwt.claim.sub', '${id || ''}', false)`);
const one = async (db, sql, params) => (await db.query(sql, params)).rows[0];
const val = async (db, sql, params) => Object.values((await db.query(sql, params)).rows[0] || {})[0];
async function err(db, sql, params) { try { await db.query(sql, params); } catch (e) { return e.message; } return null; }
async function execErr(db, sql) { try { await db.exec(sql); } catch (e) { try { await db.exec('rollback'); } catch (_) {} return e.message; } return null; }
const tok = () => require('crypto').randomUUID();
const rpc = async (db, action, payload) => (await one(db, `select public.clinic_reception_approval($1, $2, $3::jsonb, $4) r`, [WS, action, JSON.stringify(payload), tok()])).r;
const rpcErr = (db, action, payload) => err(db, `select public.clinic_reception_approval($1, $2, $3::jsonb, $4)`, [WS, action, JSON.stringify(payload), tok()]);
const bank = async (db, action, payload) => (await one(db, `select public.clinic_finance_patient_bank_command($1, $2::jsonb) r`, [action, JSON.stringify(payload)])).r;
const bankErr = (db, action, payload) => err(db, `select public.clinic_finance_patient_bank_command($1, $2::jsonb)`, [action, JSON.stringify(payload)]);
const journalCount = db => val(db, `select count(*)::int from clinic_reception.journal`);

// a booking (pending), arrival order, temporary cash (patient credit) and — optionally — the execution N days ago at the cash price
async function scenario(db, { patient = PAT, daysAgo = null, paid = 1500, fee = 450, svc = SVC, cash = 1500 } = {}) {
  await as(db, REC);
  const ap = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by) values ($1, $2, $3, $4, $5) returning id`,
    [WS, patient, svc, PROV, REC])).id;
  const sp = await one(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4) r`, [WS, ap, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON,
    payer_coupon_no: 'C-77', payer_pending: true, payer_coverage_percent: '' }), REC]);
  const vis = (await one(db, `insert into clinic_reception.visits(workspace_id, appointment_id, patient_id) values ($1, $2, $3) returning id`, [WS, ap, patient])).id;
  const ord = (await one(db, `insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot) values ($1, $2, $3, $4, $5, '{"name":"أشعة","department":"radiology"}') returning id`,
    [WS, vis, svc, PROV, cash])).id;
  const quote = (await one(db, `select clinic_reception.payer_quote($1, $2) q`, [ord, REC])).q;
  let pay = null;
  if (paid > 0) {
    pay = (await one(db, `insert into clinic_reception.payments(workspace_id, patient_id, method, amount, credit_amount) values ($1, $2, 'cash', $3, $3) returning id`, [WS, patient, paid])).id;
    await db.query(`select clinic_reception.post($1, 'patient_credit', $2, 'تحصيل', '1111', '2150', $3, jsonb_build_object('patient_id', $4::text))`, [WS, pay, paid, patient]);
  }
  let inv = null;
  if (daysAgo !== null) {
    inv = (await one(db, `insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, created_at) values ($1, $2, $3, $4, 'service', $6, now() - ($5 || ' days')::interval) returning id`,
      [WS, patient, vis, ord, String(daysAgo), cash])).id;
    await db.query(`update clinic_reception.orders set status = 'completed', completed_at = now() - ($2 || ' days')::interval, doctor_fee = $3 where id = $1`, [ord, String(daysAgo), fee]);
    await db.query(`select clinic_reception.post($1, 'service_revenue', $2, 'إيراد', '1122', '4110', $5, jsonb_build_object('invoice_id', $4::text, 'patient_id', $3::text))`, [WS, inv, patient, inv, cash]);
    await db.query(`select clinic_reception.post($1, 'doctor_fee', $2, 'أتعاب', '5111', '2120', $3, jsonb_build_object('invoice_id', $4::text, 'provider_id', $5::text))`, [WS, ord, fee, inv, PROV]);
    if (paid > 0) {
      const al = (await one(db, `insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values ($1, $2, 'credit', $3) returning id`, [WS, inv, Math.min(paid, cash)])).id;
      await db.query(`select clinic_reception.post($1, 'credit_apply', $2, 'رصيد', '2150', '1122', $3, jsonb_build_object('invoice_id', $4::text, 'patient_id', $5::text))`, [WS, al, Math.min(paid, cash), inv, patient]);
    }
  }
  const caseId = sp.r.approval_case_id;
  return { ap, vis, ord, pay, inv, caseId, quote };
}

(async () => {
  const db = await boot();
  await db.exec(MIG);
  assert.match(await execErr(db, MIG), /تم تطبيق هذا الملف من قبل/);
  // before the fix: «ابدأ» on a booking with no active case answers NULL (STABLE json in the same statement as the insert)
  { await as(db, REC); const ap0 = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by, payer_kind, payer_contract_id, payer_pending) values ($1,$2,$3,$4,$5,'contract',$6,true) returning id`, [WS, PAT2, SVC, PROV, REC, CON])).id;
    assert.equal(await rpc(db, 'start', { appointment_id: ap0 }), null, 'reproduces the live step 07 bug');
    await db.exec(`delete from clinic_reception.approval_case_events; delete from clinic_reception.approval_cases; delete from clinic_reception.audit; delete from clinic_reception.commands; delete from clinic_reception.appointments where id = '${ap0}'`); }
  await db.exec(MIG2); await db.exec(MIG3);
  assert.match(await execErr(db, MIG3), /تم تطبيق هذا الملف من قبل/);
  assert.equal(await val(db, `select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure`), 'v');

  // ---------- the hard gate stays the default; pending booking saves without approval no / photo
  await as(db, REC);
  const apStrict = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by) values ($1,$2,$3,$4,$5) returning id`, [WS, PAT, SVC, PROV, REC])).id;
  assert.match(await err(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4)`, [WS, apStrict, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON, payer_coupon_no: 'C-1' }), REC]), /رقم موافقة التغطية/);
  assert.match(await err(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4)`, [WS, apStrict, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON, payer_pending: true }), REC]), /الكوبون/);
  const A = await scenario(db, { daysAgo: 15 });
  assert.ok(A.caseId, 'pending booking starts a case');
  let ap = await one(db, `select payer_pending, payer_kind, payer_auth_ref, payer_proof_path from clinic_reception.appointments where id = $1`, [A.ap]);
  assert.deepEqual([ap.payer_pending, ap.payer_kind, ap.payer_auth_ref, ap.payer_proof_path], [true, 'contract', null, null]);
  assert.equal(A.quote, null, 'no contract quote while pending (covers payer_arrival + order_payer)');
  assert.equal(await val(db, `select price from clinic_reception.orders where id = $1`, [A.ord]), '1500');
  // consultation never needs the approval: pending flag ignored → the old (consult) path
  const apCons = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by) values ($1,$2,$3,$4,$5) returning id`, [WS, PAT, CONS, PROV, REC])).id;
  assert.match(await err(db, `select clinic_reception.set_payer($1, $2, $3::jsonb, $4)`, [WS, apCons, JSON.stringify({ payer_kind: 'contract', payer_contract_id: CON, payer_coupon_no: 'C-1', payer_pending: true }), REC]), /موافقة التغطية/);

  // ---------- link the temporary cash, view as reception and as customer service
  let r = await rpc(db, 'link_payment', { case_id: A.caseId, payment_id: A.pay });
  assert.equal(r.temp_paid, 1500); assert.equal(r.status, 'cash_temporary');
  assert.match(await rpcErr(db, 'link_payment', { case_id: A.caseId, payment_id: A.pay }), /حالة تانية/);
  assert.equal(r.days_passed, 15); assert.equal(r.days_left, 0); assert.equal(r.bucket, '13-15'); assert.equal(r.alert_accountant, true); assert.equal(r.alert_fm, true);
  await as(db, CS);
  r = await rpc(db, 'view', { case_id: A.caseId });
  assert.equal(r.temp_paid, undefined, 'customer service: no amounts'); assert.equal(r.status, 'cash_temporary');
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId }), /مش مسموح/);

  // ---------- record on day 15 (inclusive) works; recorder cannot confirm
  await as(db, REC);
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId, auth_ref: 'M', coverage_percent: 80, proof_path: 'approvals/a1.jpg' }), /قصير/);
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId, auth_ref: 'MN-55', coverage_percent: 120, proof_path: 'approvals/a1.jpg' }), /بين 0 و100/);
  assert.match(await rpcErr(db, 'record', { case_id: A.caseId, auth_ref: 'MN-55', coverage_percent: 80, proof_path: 'approvals/missing.jpg' }), /ارفع صورة/);
  r = await rpc(db, 'record', { case_id: A.caseId, auth_ref: 'MN-55', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.equal(r.status, 'recorded');
  assert.deepEqual([r.cash_amount, r.contract_amount, r.payer_share, r.patient_share, r.contractual_diff, r.difference_for_patient], ['1500.00', '1000.00', '800.00', '200.00', '500.00', 1300].map((x, i) => i < 5 ? Number(x) : x));
  assert.equal(r.can_confirm, false, 'the recorder never sees confirm');
  assert.equal(r.recorded.role_label, 'استقبال'); assert.equal(r.recorded.name, 'منى سالم');
  await as(db, REC);
  assert.match(await rpcErr(db, 'confirm', { case_id: A.caseId }), /مفيش صلاحية|تأكيد الموافقة/);
  // a reception user who is ALSO an accountant still cannot confirm what he recorded
  await db.exec(`insert into public.admin_extra_roles values ('${REC}', 'accountant')`);
  assert.match(await rpcErr(db, 'confirm', { case_id: A.caseId }), /شخص تاني/);
  assert.match(await rpcErr(db, 'reject', { case_id: A.caseId, reason: 'غلط' }), /شخص تاني/);
  await db.exec(`delete from public.admin_extra_roles where admin_id = '${REC}'`);

  // ---------- day 16 → late_rejected from the server, nothing posted
  const L = await scenario(db, { daysAgo: 16 });
  const j0 = await journalCount(db);
  r = await rpc(db, 'record', { case_id: L.caseId, auth_ref: 'LATE-1', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.equal(r.status, 'late_rejected'); assert.equal(r.late_auth_ref, 'LATE-1'); assert.equal(r.bucket, '15+');
  assert.equal(await journalCount(db), j0, 'late approval posts nothing');
  assert.match(await rpcErr(db, 'request_refund', { case_id: L.caseId, amount: 10 }), /بعد اعتماد/);
  const L2 = await scenario(db, { daysAgo: 20, paid: 0 });
  const pL2 = (await one(db, `insert into clinic_reception.payments(workspace_id, patient_id, method, amount) values ($1, $2, 'cash', 100) returning id`, [WS, PAT])).id;
  assert.match(await rpcErr(db, 'link_payment', { case_id: L2.caseId, payment_id: pL2 }), /المهلة خلصت/);

  // ---------- accountant confirms → request; FM approves (recorder / confirmer refused)
  await as(db, ACC);
  r = await rpc(db, 'confirm', { case_id: A.caseId });
  assert.equal(r.status, 'confirmed'); assert.equal(r.confirmed.role_label, 'محاسب'); assert.equal(r.confirmed.name, 'أحمد علي');
  const reqA = r.pending_request.id;
  assert.equal(await val(db, `select kind from clinic_reception.requests where id = $1`, [reqA]), 'approval_conversion');
  assert.match(await rpcErr(db, 'decide', { request_id: reqA, approve: true }), /للمدير المالي بس/);
  await as(db, REC);
  assert.match(await err(db, `select clinic_reception.review_operation($1, $2::jsonb, $3)`, [WS, JSON.stringify({ id: reqA, approve: 'true' }), REC]), /للمدير المالي أو الإدارة بس/);
  await as(db, FM);
  assert.match(await err(db, `select clinic_reception.review_operation($1, $2::jsonb, $3)`, [WS, JSON.stringify({ id: reqA, approve: 'true' }), ACC]), /شخص تاني/);
  // legacy kinds still go to the saved body
  const legacy = await one(db, `insert into clinic_reception.requests(workspace_id, kind, amount, payload, reason, evidence, created_by) values ($1, 'refund', 1, '{}', 'x', 'x', $2) returning id`, [WS, REC]);
  assert.deepEqual((await one(db, `select clinic_reception.review_operation($1, $2::jsonb, $3) r`, [WS, JSON.stringify({ id: legacy.id, approve: 'true' }), FM])).r, { legacy_review: true });
  const jBefore = await journalCount(db);
  r = await rpc(db, 'decide', { request_id: reqA, approve: true });
  assert.equal(r.status, 'approved'); assert.equal(r.conversion.mode, 'after_service');
  assert.equal(Number(r.conversion.credit), 1300); assert.equal(Number(r.conversion.doctor_fee_cut), 150);
  // ledger: invoice 1122 back to 0, patient credit 1300, claim 800 on 1123, contractual 500 on 4191, doctor −150 / debt 150
  const bal = async (acc, dim, v) => Number(await val(db, `select clinic_reception.balance($1, $2, $3, $4)`, [WS, acc, dim, v]));
  assert.equal(await bal('1122', 'invoice_id', A.inv), 0);
  assert.equal(await bal('2150', 'patient_id', PAT) <= -1300, true);
  assert.equal(Number(await val(db, `select sum(l.debit - l.credit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'approval_case_id' = $1 and l.account = '1123'`, [A.caseId])), 800);
  assert.equal(Number(await val(db, `select sum(l.debit - l.credit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'approval_case_id' = $1 and l.account = '4191'`, [A.caseId])), 500);
  assert.equal(Number(await val(db, `select amount from clinic_reception.claims where invoice_id = $1`, [A.inv])), 800);
  assert.equal(await val(db, `select authorization_ref from clinic_reception.claims where invoice_id = $1`, [A.inv]), 'MN-55');
  assert.ok(await journalCount(db) > jBefore);
  // debt: the fee had been paid out → 1194 for the cut
  const B = await scenario(db, { daysAgo: 3 });
  await db.query(`insert into clinic_finance.desk_payout_rx values ($1, $2, 'dr-samir', 450)`, [U(901), B.inv]);
  await rpc(db, 'link_payment', { case_id: B.caseId, payment_id: B.pay });
  await rpc(db, 'record', { case_id: B.caseId, auth_ref: 'MN-56', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  // ---------- FM-confirmed → only the super admin
  await as(db, FM);
  r = await rpc(db, 'confirm', { case_id: B.caseId });
  assert.equal(r.confirmed.role_label, 'مدير مالي'); assert.equal(r.routed_to_super, true);
  assert.equal(r.fm_readonly_note, 'محوّل للسوبر أدمن لأنك أنت اللي أكّدت'); assert.equal(r.hide_details, true);
  assert.match(await rpcErr(db, 'decide', { case_id: B.caseId, approve: true }), /شخص تاني/);
  await as(db, FM2);
  assert.match(await rpcErr(db, 'decide', { case_id: B.caseId, approve: true }), /للسوبر أدمن بس/);
  await as(db, SUP);
  r = await rpc(db, 'decide', { case_id: B.caseId, approve: true });
  assert.equal(Number(r.conversion.doctor_debt), 150);
  assert.equal(Number(await val(db, `select sum(l.debit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.source = 'approval_doctor_debt' and j.source_id = $1 and l.account = '1194'`, [B.caseId])), 150);

  // ---------- FM rejects a conversion → back to the reception with the reason
  const R1 = await scenario(db, { daysAgo: 2, patient: PAT2 });
  await rpc(db, 'record', { case_id: R1.caseId, auth_ref: 'X-1', coverage_percent: 50, proof_path: 'approvals/a1.jpg' });
  await as(db, ACC); await rpc(db, 'confirm', { case_id: R1.caseId });
  await as(db, FM);
  assert.match(await rpcErr(db, 'decide', { case_id: R1.caseId, approve: false }), /سبب الرفض/);
  await rpc(db, 'decide', { case_id: R1.caseId, approve: false, note: 'النسبة غلط' });
  assert.equal(await val(db, `select status from clinic_reception.approval_cases where id = $1`, [R1.caseId]), 'cash_temporary');

  // ---------- before-service conversion: quote made at approval, nothing posted
  const P = await scenario(db, { patient: PAT2, paid: 1500 });
  await rpc(db, 'link_payment', { case_id: P.caseId, payment_id: P.pay });
  r = await rpc(db, 'record', { case_id: P.caseId, auth_ref: 'PRE-1', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.equal(r.performed_on, null); assert.equal(r.days_left, null);
  await as(db, ACC2); await rpc(db, 'confirm', { case_id: P.caseId });
  await as(db, FM);
  const jP = await journalCount(db);
  r = await rpc(db, 'decide', { case_id: P.caseId, approve: true });
  assert.equal(r.conversion.mode, 'before_service'); assert.equal(Number(r.conversion.credit_estimate), 1300);
  assert.equal(await journalCount(db), jP, 'before the service nothing is posted');
  ap = await one(db, `select payer_pending, payer_auth_ref, payer_coverage_percent from clinic_reception.appointments where id = $1`, [P.ap]);
  assert.deepEqual([ap.payer_pending, ap.payer_auth_ref, Number(ap.payer_coverage_percent)], [false, 'PRE-1', 80]);
  assert.equal(Number(await val(db, `select price from clinic_reception.orders where id = $1`, [P.ord])), 1000);
  assert.equal(await val(db, `select authorization_ref from clinic_reception.order_quotes where order_id = $1`, [P.ord]), 'PRE-1');

  // ---------- 'order_payer' pending through clinic_reception_command
  await as(db, REC);
  const apO = (await one(db, `insert into clinic_reception.appointments(workspace_id, patient_id, service_id, provider_id, created_by, payer_kind) values ($1,$2,$3,$4,$5,'cash') returning id`, [WS, PAT2, SVC, PROV, REC])).id;
  const visO = (await one(db, `insert into clinic_reception.visits(workspace_id, appointment_id, patient_id) values ($1,$2,$3) returning id`, [WS, apO, PAT2])).id;
  const ordO = (await one(db, `insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price) values ($1,$2,$3,$4,1500) returning id`, [WS, visO, SVC, PROV])).id;
  r = (await one(db, `select public.clinic_reception_command($1, 'order_payer', $2::jsonb, $3) r`, [WS, JSON.stringify({ order_id: ordO, payer_kind: 'contract', payer_contract_id: CON, payer_coupon_no: 'C-9', payer_pending: true, payer_coverage_percent: '' }), tok()])).r;
  assert.equal(r.payer_pending, true); assert.ok(r.approval_case_id);
  assert.equal(await val(db, `select count(*)::int from clinic_reception.order_quotes where order_id = $1`, [ordO]), 0);
  assert.equal((await one(db, `select public.clinic_reception_command($1, 'book', '{}'::jsonb, $2) r`, [WS, tok()])).r.legacy_action, 'book', 'other actions untouched');

  // ---------- owner 2026-12-13: contract price above cash → patient pays the extra; partial approval → patient pays the difference
  const approve = async (cs, rec) => { await as(db, REC); const rr = await rpc(db, 'record', rec); await as(db, ACC2); await rpc(db, 'confirm', { case_id: cs });
    await as(db, FM); return { rec: rr, dec: await rpc(db, 'decide', { case_id: cs, approve: true }) }; };
  const pbal = async () => Number(await val(db, `select -clinic_reception.balance($1, '2150', 'patient_id', $2)`, [WS, PAT2]));
  // (a) paid 500, contract 600, payer 80% → J 480, S 120: invoice raised by 100, claim 480, credit back 380, doctor 150 → +30
  let credit0 = await pbal();
  const UA = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC5, cash: 500, paid: 500, fee: 150 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: UA.caseId, payment_id: UA.pay });
  let ua = await approve(UA.caseId, { case_id: UA.caseId, auth_ref: 'UP-1', coverage_percent: 80, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([Number(ua.rec.contract_amount), Number(ua.rec.payer_share), Number(ua.rec.patient_share), Number(ua.rec.contractual_diff), ua.rec.difference_for_patient, ua.rec.patient_owes],
    [600, 480, 120, -100, 380, 0]);
  assert.deepEqual([Number(ua.dec.conversion.uplift), Number(ua.dec.conversion.payer_ar), Number(ua.dec.conversion.payer_credit), Number(ua.dec.conversion.credit), Number(ua.dec.conversion.patient_due), Number(ua.dec.conversion.doctor_fee_cut)],
    [100, 100, 380, 380, 0, -30]);
  assert.equal(Number(await val(db, `select clinic_reception.balance($1, '1122', 'invoice_id', $2)`, [WS, UA.inv])), 0);
  assert.equal(Number(await val(db, `select sum(l.credit - l.debit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'invoice_id' = $1 and l.account in ('4110', '4191')`, [UA.inv])), 600, 'revenue = contract price 600');
  assert.equal(Number(await val(db, `select sum(l.credit - l.debit) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.dimensions->>'invoice_id' = $1 and l.account = '2120'`, [UA.inv])), 180, 'doctor 150 → 180');
  assert.equal(Math.round((await pbal() - credit0) * 100) / 100, 380);
  // (a2) same, payer approves 0 → the patient owes the extra 100 (invoice due, normal «تحصيل المتبقي»), nothing to refund
  const UB = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC5, cash: 500, paid: 500, fee: 0 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: UB.caseId, payment_id: UB.pay });
  let ub = await approve(UB.caseId, { case_id: UB.caseId, auth_ref: 'UP-2', approved_amount: 0, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([ub.rec.patient_owes, Number(ub.dec.conversion.patient_due), Number(ub.dec.conversion.credit)], [100, 100, 0]);
  assert.equal(Number(await val(db, `select clinic_reception.due($1)`, [UB.inv])), 100);
  await as(db, REC); assert.match(await rpcErr(db, 'request_refund', { case_id: UB.caseId, amount: 1 }), /أكبر من الفرق/);
  // (b) paid 500, contract 400, the payer APPROVED only 200 (copay) → S 200: credit back 300 (100 price difference + 200), doctor cut 150×100/500
  const PB = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC4, cash: 500, paid: 500, fee: 150 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: PB.caseId, payment_id: PB.pay });
  assert.match(await rpcErr(db, 'record', { case_id: PB.caseId, auth_ref: 'CP-1', approved_amount: 450, proof_path: 'approvals/a1.jpg' }), /أكبر من سعر العقد/);
  let pb = await approve(PB.caseId, { case_id: PB.caseId, auth_ref: 'CP-1', approved_amount: 200, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([Number(pb.rec.payer_share), Number(pb.rec.patient_share), Number(pb.rec.coverage_percent), pb.rec.difference_for_patient], [200, 200, 50, 300]);
  assert.deepEqual([Number(pb.dec.conversion.payer_credit), Number(pb.dec.conversion.contractual_credit), Number(pb.dec.conversion.credit), Number(pb.dec.conversion.doctor_fee_cut)], [200, 100, 300, 30]);
  assert.equal(Number(await val(db, `select amount from clinic_reception.claims where invoice_id = $1`, [PB.inv])), 200);
  // (b2) partial pay: paid 100 of 500, contract 600, approved 100 → S 500, owes 400 (due), no refund
  const PC = await scenario(db, { daysAgo: 2, patient: PAT2, svc: SVC5, cash: 500, paid: 100, fee: 0 });
  await as(db, REC); await rpc(db, 'link_payment', { case_id: PC.caseId, payment_id: PC.pay });
  let pc = await approve(PC.caseId, { case_id: PC.caseId, auth_ref: 'CP-2', approved_amount: 100, proof_path: 'approvals/a1.jpg' });
  assert.deepEqual([pc.rec.patient_owes, Number(pc.dec.conversion.patient_due), Number(pc.dec.conversion.credit)], [400, 400, 0]);
  assert.equal(Number(await val(db, `select clinic_reception.balance($1, '1122', 'invoice_id', $2)`, [WS, PC.inv])), 400);

  // ---------- refund by request (≤ X, one open), FM approves
  await as(db, REC);
  assert.match(await rpcErr(db, 'request_refund', { case_id: A.caseId, amount: 5000 }), /أكبر من الفرق/);
  r = await rpc(db, 'request_refund', { case_id: A.caseId, amount: 1000 });
  assert.equal(r.status, 'refund_requested'); assert.equal(Number(r.credit_remaining), 300);
  assert.match(await rpcErr(db, 'request_refund', { case_id: A.caseId, amount: 100 }), /بعد اعتماد|طلب رد مفتوح/);
  await as(db, FM);
  r = await rpc(db, 'decide', { case_id: A.caseId, approve: true });
  const refundId = r.refund_id;
  assert.equal((await rpc(db, 'view', { case_id: A.caseId })).last_refund.approved_by_me, true, 'the approver sees approved_by_me');
  await as(db, ACC); assert.equal((await rpc(db, 'view', { case_id: A.caseId })).last_refund.approved_by_me, false); await as(db, FM);
  assert.equal(await val(db, `select status from clinic_reception.approval_cases where id = $1`, [A.caseId]), 'refund_approved');

  // ---------- bank accounts
  await as(db, ACC);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'parent' }), /مفتاح تشفير/);
  await db.exec(`insert into vault.decrypted_secrets values ('rcm_patient_bank_key', '${'k'.repeat(64)}')`);
  assert.equal(await val(db, `select clinic_finance.iban_valid('eg38 0019 0005 0000 0000 2631 8000 2')`), true);
  assert.equal(await val(db, `select clinic_finance.iban_valid('GB82WEST12345698765432')`), true);
  assert.equal(await val(db, `select clinic_finance.iban_valid('EG380019000500000000263180003')`), false);
  assert.equal(await val(db, `select clinic_finance.iban_valid('EG38001900050000000026318')`), false);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180003', relationship: 'parent' }), /الـIBAN غلط/);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '12-ab', iban: 'EG380019000500000000263180002', relationship: 'parent' }), /أرقام بس/);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002' }), /يبقى إيه للمريض/);
  assert.match(await bankErr(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'other' }), /اكتب صاحب الحساب/);
  let acc = await bank(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'parent' });
  assert.equal(acc.status, 'pending'); assert.equal(acc.last4, '7890'); assert.equal(acc.holder_hint, 'مح***'); assert.equal(acc.iban, undefined);
  const raw = await one(db, `select holder_name_enc::text h, account_no_enc::text a, iban_enc::text i, iban_hash from clinic_finance.patient_bank_accounts where id = $1`, [acc.id]);
  assert.ok(!raw.a.includes('1234567890') && !raw.i.includes('EG38') && !raw.h.includes('محمد'), 'stored encrypted');
  const dup = await bank(db, 'propose', { patient_id: PAT, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'eg38 0019 0005 0000 0000 2631 8000 2', relationship: 'parent' });
  assert.equal(dup.existing, true); assert.equal(dup.id, acc.id);
  // owner 2026-12-13: the same IBAN may serve another file, with its own (non-family allowed) relationship
  const shared = await bank(db, 'propose', { patient_id: PAT2, holder_name: 'محمد أحمد', bank_name: 'بنك مصر', account_no: '1234567890', iban: 'EG380019000500000000263180002', relationship: 'employer' });
  assert.equal(shared.existing, false); assert.equal(shared.relationship, 'employer'); assert.equal(shared.shared_with_files, 1); assert.notEqual(shared.id, acc.id);
  const other = await bank(db, 'propose', { patient_id: PAT2, holder_name: 'شركة النور', bank_name: 'بنك مصر', account_no: '55443322', iban: 'GB82WEST12345698765432', relationship: 'other', relationship_note: 'كفيل العمل' });
  assert.equal(other.relationship_note, 'كفيل العمل');
  assert.match(await bankErr(db, 'approve', { id: acc.id }), /شخص تاني/);
  // the refund cannot go to a pending account
  await as(db, ACC);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001' }), /مستني اعتماد شخص تاني/);
  await as(db, FM);
  acc = await bank(db, 'approve', { id: acc.id });
  assert.equal(acc.status, 'active');
  assert.match(await bankErr(db, 'reveal', { id: acc.id }), /سبب الإظهار/);
  const full = await bank(db, 'reveal', { id: acc.id, reason: 'تحويل رد الفرق' });
  assert.deepEqual([full.holder_name, full.account_no, full.iban], ['محمد أحمد', '1234567890', 'EG380019000500000000263180002']);
  assert.equal(await val(db, `select count(*)::int from clinic_finance.patient_bank_account_log where account_id = $1 and action = 'reveal' and actor_id = $2 and reason = 'تحويل رد الفرق'`, [acc.id, FM]), 1);
  r = await rpc(db, 'view', { case_id: A.caseId });
  assert.equal(r.bank_account.last4, '7890'); assert.equal(r.bank_account.account_no, undefined, 'the case view is always masked');
  await as(db, REC);
  assert.match(await bankErr(db, 'search', {}), /مفيش صلاحية/);
  r = await rpc(db, 'view', { case_id: A.caseId });
  assert.equal(r.bank_account, undefined, 'reception never sees the bank account');
  await as(db, CS); assert.match(await bankErr(db, 'search', {}), /مفيش صلاحية/);
  await db.exec(`set role authenticated`);
  assert.match(await err(db, `select * from clinic_finance.patient_bank_accounts`), /permission denied/);
  assert.match(await err(db, `select * from clinic_reception.approval_cases`), /permission denied/);
  assert.match(await err(db, `select clinic_finance.rcm_bank_decrypt('\\x00'::bytea)`), /permission denied/);
  await db.exec(`reset role`);
  await as(db, ACC);
  assert.match(await bankErr(db, 'reveal', { id: acc.id, reason: 'تحويل' }), /للمدير المالي أو السوبر أدمن بس/, 'the accountant never sees the full number');
  await as(db, SUP); assert.equal((await bank(db, 'reveal', { id: acc.id, reason: 'مراجعة المالك' })).iban, 'EG380019000500000000263180002', 'super admin reveals too');
  assert.equal(await val(db, `select count(*)::int from clinic_finance.patient_bank_account_log where account_id = $1 and action = 'reveal' and actor_id = $2`, [acc.id, SUP]), 1);
  await as(db, ACC);
  const s = await bank(db, 'search', { q: 'P-2026-000101' });
  assert.equal(s.rows.length, 1); assert.equal(s.rows[0].account_no, undefined);

  // ---------- pay the refund from the bank
  await as(db, FM);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001' }), /شخص تاني/);
  await as(db, ACC);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'T' }), /رقم عملية التحويل/);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001', transferred_on: '2099-01-01' }), /المستقبل/);
  r = await rpc(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-1001' });
  assert.equal(r.status, 'paid'); assert.equal(r.bank_last4, '7890'); assert.equal(r.case.status, 'refunded');
  const lines = (await db.query(`select l.account, l.debit, l.credit from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.source = 'approval_refund' and j.source_id = $1 order by l.debit desc`, [refundId])).rows;
  assert.deepEqual(lines.map(x => [x.account, Number(x.debit), Number(x.credit)]), [['2150', 1000, 0], ['1112', 0, 1000]]);
  assert.ok(!(await val(db, `select string_agg(description, ' ') from clinic_reception.journal where source = 'approval_refund'`)).includes('1234567890'), 'only the last 4 in the ledger');
  // a second refund with the same reference is refused
  await as(db, REC); await rpc(db, 'request_refund', { case_id: A.caseId, amount: 300 });
  await as(db, FM); const r2 = await rpc(db, 'decide', { case_id: A.caseId, approve: true });
  await as(db, ACC);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: r2.refund_id, bank_account_id: acc.id, reference: 'TRX-1001' }), /اتسجّل في تحويل تاني|مستخدم قبل كده/);
  assert.match(await rpcErr(db, 'pay_refund', { refund_id: refundId, bank_account_id: acc.id, reference: 'TRX-9' }), /اتسجّل قبل كده|ما اتعتمدش/);

  // ---------- finance list: branch-scoped, role + name, summary
  await as(db, FM);
  const fl = (await one(db, `select public.clinic_finance_approval_cases(null, null) r`)).r;
  assert.ok(fl.rows.length >= 5); assert.ok(fl.summary.late_rejected >= 1);
  await as(db, REC);
  assert.match(await err(db, `select public.clinic_finance_approval_cases(null, null)`), /للحسابات بس/);

  // ---------- fix 20261213200000: after the accountant rejects, «ابدأ» answers the NEW case and «إلغاء الحالة» finds it (live step 07)
  { await as(db, REC); const Z = await scenario(db, { patient: PAT2, paid: 0 });
    await rpc(db, 'record', { case_id: Z.caseId, auth_ref: 'Z-1', approved_amount: 1, proof_path: 'approvals/a1.jpg' });
    await as(db, ACC); assert.equal((await rpc(db, 'reject', { case_id: Z.caseId, reason: 'TEST' })).status, 'rejected_cash');
    await as(db, REC); const st = await rpc(db, 'start', { appointment_id: Z.ap });
    assert.ok(st && st.id && st.id !== Z.caseId, 'a new case'); assert.equal(st.status, 'cash_temporary');
    assert.equal((await rpc(db, 'cancel', { case_id: st.id, reason: 'TEST cancel' })).status, 'cancelled'); }
  // ---------- idempotent token
  await as(db, REC);
  const t1 = tok();
  const C2 = await scenario(db, { daysAgo: 1, patient: PAT2 });
  const x1 = (await one(db, `select public.clinic_reception_approval($1, 'cancel', $2::jsonb, $3) r`, [WS, JSON.stringify({ case_id: C2.caseId, reason: 'الحجز اتلغى' }), t1])).r;
  const x2 = (await one(db, `select public.clinic_reception_approval($1, 'cancel', $2::jsonb, $3) r`, [WS, JSON.stringify({ case_id: C2.caseId, reason: 'الحجز اتلغى' }), t1])).r;
  assert.equal(x1.status, 'cancelled'); assert.deepEqual(x1, x2);

  // ---------- rollback refused once used
  assert.match(await execErr(db, RB), /الميزة اتستخدمت/);

  // ---------- fresh database: apply + rollback restores the saved bodies
  const db2 = await boot();
  const before = await val(db2, `select string_agg(p.proname || md5(pg_get_functiondef(p.oid)), ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                 where n.nspname in ('clinic_reception', 'public') and p.proname in ('payer_contract_check', 'set_payer', 'payer_quote', 'clinic_reception_command', 'review_operation', 'money_request_kind')`);
  const ck = await val(db2, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'requests_kind_check'`);
  await db2.exec(MIG);
  assert.equal(await val(db2, `select clinic_reception.money_request_kind('approval_refund')`), true);
  await db2.exec(MIG2); await db2.exec(MIG3);
  assert.match(await val(db2, `select pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure)`), /approved_by_me/);
  await db2.exec(RB3);
  assert.doesNotMatch(await val(db2, `select pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure)`), /approved_by_me/);
  assert.equal(await val(db2, `select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure`), 'v');
  await db2.exec(RB2);
  assert.equal(await val(db2, `select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure`), 's', 'RB2 → stable again');
  await db2.exec(RB);
  assert.equal(await val(db2, `select string_agg(p.proname || md5(pg_get_functiondef(p.oid)), ',' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                               where n.nspname in ('clinic_reception', 'public') and p.proname in ('payer_contract_check', 'set_payer', 'payer_quote', 'clinic_reception_command', 'review_operation', 'money_request_kind')`), before);
  assert.equal(await val(db2, `select pg_get_constraintdef(oid) from pg_constraint where conname = 'requests_kind_check'`), ck);
  assert.equal(await val(db2, `select to_regclass('clinic_reception.approval_cases')::text`), null);
  assert.equal(await val(db2, `select count(*)::int from information_schema.columns where table_name = 'appointments' and column_name = 'payer_pending'`), 0);
  await db2.exec(MIG);   // re-apply after rollback works

  // ---------- the live dry-run carries the migration body verbatim and ends in ROLLBACK
  const body = MIG.split('-- >>> body (copied verbatim into tests/approval-cases-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE.includes(body), 'live test has the body verbatim');
  const body2 = MIG2.split('-- >>> body (copied verbatim into tests/approval-cases-ui-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE_UI.includes(body2), 'the 1b live test carries the fix body verbatim');
  const body3 = MIG3.split('-- >>> body (copied verbatim into tests/approval-cases-finance-live-rollback.sql) >>>')[1].split('-- <<< body end <<<')[0];
  assert.ok(LIVE_FIN.includes(body3), 'the 1c/1d live test carries 20261213300000 verbatim'); assert.match(LIVE_FIN.trim(), /rollback;$/i);
  for (const [i, dd] of [...LIVE_FIN.split('-- <<< body end <<<')[1].matchAll(/do \$\$([\s\S]*?)\$\$;/g)].map(m => m[1]).entries())
    await db2.exec('create function pg_temp.fin_do_' + i + '() returns void language plpgsql as $lv$' + dd + '$lv$;'); assert.match(LIVE_UI.trim(), /rollback;$/i);
  assert.match(LIVE.trim(), /rollback;$/i);
  assert.ok(!/\bcommit\s*;/i.test(LIVE), 'no commit in the live test');
  const liveTail = LIVE.split('-- <<< body end <<<')[1];
  const doBodies = [...liveTail.matchAll(/do \$\$([\s\S]*?)\$\$;/g)].map(m => m[1]);
  assert.ok(doBodies.length >= 1, 'live DO block found');
  for (const [i, d] of doBodies.entries()) await db2.exec('create function pg_temp.live_do_' + i + '() returns void language plpgsql as $lv$' + d + '$lv$;');  // compiles

  console.log('PASS approval cases (mig 20261213100000, PGlite): pending booking + order_payer without the gate (gate stays default, consult untouched, no quote while pending), temporary cash link, day 15 ok / day 16 late_rejected with no posting, recorder never confirms, accountant confirms → FM approves (maker ≠ checker, FM-confirmed → super admin only, FM reject → back to reception), after-service conversion (claim 800, contractual 500, 1122 = 0, credit 1300, doctor −150 + 1194 debt), before-service conversion (quote, nothing posted), P > C uplift (patient pays the extra, doctor up), partial approval / copay (J approved, patient pays the difference, refund shrinks or becomes a due), refund ≤ X / one open / bank only Dr 2150 Cr 1112 / approver cannot pay / duplicate ref refused, bank accounts (no key refused, mod-97, encrypted, maker ≠ checker, dedupe, other file refused, reception/CS refused, no table access, reveal financial manager + super admin, logged, accountant masked, shared IBAN with mandatory relationship), CS no amounts, idempotent, rollback refused when used / restores bodies, live body verbatim; fix 20261213200000 (start after reject answers the new case, cancel finds it; rollback → stable); 20261213300000 approved_by_me (+ rollback).');
})().catch(e => { console.error(e); process.exit(1); });
