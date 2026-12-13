// Shared PGlite stand-ins + seed + helpers for the RCM approval-case SQL tests (tests/approval-cases-sql.cjs, tests/approval-alerts-sql.cjs).
const { PGlite } = require('@electric-sql/pglite');
const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');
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
module.exports = { U, WS, BR, REC, REC2, ACC, FM, FM2, SUP, CS, ACC2, PAT, PAT2, SVC, CONS, SVC5, SVC4, PROV, CON, ENT, STUBS, SEED, boot, as, one, val, err, execErr, tok, rpc, rpcErr, bank, bankErr, journalCount, scenario };
