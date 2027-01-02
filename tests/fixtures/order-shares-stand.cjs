// The reception and salary-debt tables a cancelled service touches (shapes only) with the REAL functions, taken from their own migrations. Used by tests/cancelled-service-shares-sql.cjs.
const fs = require('fs'), path = require('path'), dir = path.join(__dirname, '..', '..', 'supabase', 'migrations');
const read = v => fs.readFileSync(path.join(dir, fs.readdirSync(dir).find(f => f.startsWith(v))), 'utf8');
/** One function's whole statement out of a migration; `as` renames it (a later file renamed it on the server). */
function real(version, name, as) {
  const s = read(version), i = s.search(new RegExp('create (or replace )?function ' + name.replace('.', '\\.') + '\\s*\\(')); if (i < 0) throw new Error(name + ' is not in ' + version);
  const tag = s.slice(i).match(/\bas\s+(\$[a-z_]*\$)/i), a = s.indexOf(tag[1], i) + tag[1].length, b = s.indexOf(tag[1], a), end = s.indexOf(';', b) + 1;
  return s.slice(i, end).replace(/^create (or replace )?function/, 'create or replace function').replace(name, as || name) + '\n';
}
const T = (n, cols) => `create table ${n}(${cols});\n`, ID = 'id uuid primary key default gen_random_uuid()', AT = 'created_at timestamptz not null default now()';
const TABLES = `create role anon; create role authenticated; create schema auth; create schema clinic_reception; create schema clinic_finance; create schema clinic_people; create schema ro_inner;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
` + T('auth.users', 'id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz')
  + T('public.admins', ID + ', user_id uuid, email text, name text, role text, active boolean') + T('public.admin_active_branch', 'admin_id uuid primary key, branch_id uuid')
  + `create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = auth.uid() $$;
create function public.default_branch_id() returns uuid language sql immutable as $$ select '00000000-0000-4000-8000-000000000002'::uuid $$;
` + T('clinic_reception.workspaces', ID + ', name text, mode text, branch_id uuid, ' + AT) + T('clinic_reception.members', 'workspace_id uuid, admin_id uuid, capabilities text[], primary key (workspace_id, admin_id)')
  + T('clinic_reception.providers', ID + ', workspace_id uuid, name text, doctor_key text, department text, branch text, active boolean default true')
  + T('clinic_reception.services', ID + ', workspace_id uuid, code text, name text, department text, price numeric, active boolean default true, pricing_service_id uuid, nursing boolean default false, ' + AT)
  + T('clinic_reception.patients', ID + ', workspace_id uuid, file_no text, name text, phone text, created_by uuid')
  + T('clinic_reception.appointments', ID + ", workspace_id uuid, patient_id uuid, provider_id uuid, service_id uuid, starts_at timestamptz, ends_at timestamptz, status text, source text, created_by uuid, performer_mode text, nurse_admin_id uuid, discount_kind text")
  + T('clinic_reception.visits', ID + ', visit_no bigint generated always as identity, workspace_id uuid, appointment_id uuid, patient_id uuid, status text, opened_by uuid, opened_at timestamptz')
  + T('clinic_reception.orders', ID + ", workspace_id uuid, visit_id uuid, service_id uuid, provider_id uuid, quantity numeric not null default 1, price numeric, discount numeric not null default 0, snapshot jsonb, status text not null default 'ordered', created_by uuid, completed_at timestamptz, doctor_fee numeric, net_revenue numeric, performed_by uuid, " + AT)
  + T('clinic_reception.invoices', ID + ', invoice_no bigint generated always as identity, workspace_id uuid, patient_id uuid, visit_id uuid, order_id uuid, package_id uuid, kind text, amount numeric, payer_amount numeric not null default 0, credit_amount numeric not null default 0, description text, ' + AT)
  + T('clinic_reception.allocations', ID + ', workspace_id uuid, invoice_id uuid, payment_id uuid, source text, amount numeric')
  + T('clinic_reception.payments', ID + ', patient_id uuid, method text, amount numeric, shift_id uuid, reference text') + T('clinic_reception.shifts', ID + ', workspace_id uuid, status text')
  + T('clinic_reception.claims', ID + ', invoice_id uuid, entity_id uuid, amount numeric, contractual numeric not null default 0, status text, snapshot jsonb')
  + T('clinic_reception.movements', 'workspace_id uuid, source_id uuid, kind text, quantity numeric, sale_price numeric')
  + T('clinic_reception.journal', ID + ", workspace_id uuid, source text, source_id uuid, description text, dimensions jsonb not null default '{}', actor_id uuid, finance_entry_id uuid, " + AT + ', unique (workspace_id, source, source_id)')
  + T('clinic_reception.journal_lines', 'entry_id uuid, account text, debit numeric not null default 0, credit numeric not null default 0')
  + T('clinic_reception.requests', ID + ", workspace_id uuid, kind text, subject_id uuid, amount numeric, payload jsonb not null default '{}', reason text, evidence text, status text not null default 'pending', created_by uuid, reviewed_by uuid, review_note text, " + AT)
  + T('clinic_reception.cancel_refunds', ID + ', workspace_id uuid, visit_id uuid, appointment_id uuid, order_ids uuid[], request_id uuid, amount numeric, status text, direct boolean, payer_amount numeric, done_by uuid, done_at timestamptz')
  + T('clinic_reception.home_unit_nurse', 'order_id uuid primary key, workspace_id uuid, provider_id uuid, nurse_key text, nurse_admin uuid, rate numeric, updated_at timestamptz')
  + ['referral_issues', 'home_nurse_issues', 'home_unit_nurse_issues'].map(n => T('clinic_reception.' + n, 'order_id uuid primary key, workspace_id uuid, reason text, detail text, resolved_at timestamptz')).join('')
  + T('clinic_reception.home_visit_split', 'service_code text, nurse_fee numeric, active boolean') + T('clinic_finance.accounts', 'code text primary key') + T('clinic_finance.registers', ID + ', account_code text') + T('clinic_finance.shifts', ID + ", register_id uuid, status text not null default 'open', opened_at timestamptz not null default now(), opening_book numeric") + T('clinic_finance.entries', ID + ', source text, source_id uuid, description text, shift_id uuid, created_by uuid, ' + AT)
  + T('clinic_finance.lines', 'entry_id uuid, account text, debit numeric, credit numeric') + T('clinic_finance.audit', 'actor uuid not null, action text, entity_id uuid, detail jsonb, ' + AT)
  + T('clinic_finance.business_requests', ID + ", kind text, subject text, reference text unique, amount numeric check (amount >= 0), payload jsonb, created_by uuid, token uuid, status text not null default 'pending', reviewed_by uuid, review_note text")
  + T('clinic_finance.opening_details', 'account text, subject text, debit numeric, credit numeric')
  + T('clinic_finance.employee_debts', ID + ", kind text, workspace_id uuid, patient_id uuid, invoice_id uuid, payment_id uuid, person_id uuid, person_name text, relation text, amount numeric check (amount > 0), months int, first_month date, reason text, status text not null default 'pending', requested_by uuid, requested_at timestamptz not null default now(), token uuid, reviewed_by uuid, reviewed_at timestamptz, review_note text, journal_id uuid, entry_id uuid, advance_id uuid, shift_open boolean, visit_id uuid, cash_case_id uuid")
  + T('clinic_finance.employee_debt_installments', ID + ', debt_id uuid, month date, amount numeric check (amount > 0), payroll_id uuid, unique (debt_id, month)') + T('clinic_finance.employee_debt_changes', ID + ', debt_id uuid, status text')
  + T('clinic_finance.doctor_payouts', ID + ', doctor_key text, gross numeric, withheld numeric, method text, reference text, period_from date, period_to date, payload jsonb, created_by uuid, token uuid, status text, reviewed_by uuid, reviewed_at timestamptz')
  + T('clinic_finance.desk_payout_rx', 'payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric') + T('clinic_finance.month_end_parties', 'key text primary key, name text, percent numeric') + T('clinic_finance.month_end_items', 'party text, day date, ref text, description text, amount numeric, voided_at timestamptz')
  + T('clinic_people.people', ID + ', code text, full_name text, kind text, finance_subject text, created_by uuid');
const settle = read('20261207850000'), si = settle.indexOf('create table clinic_reception.refund_settlements');
const SMALL = settle.slice(si, settle.indexOf(';\n', si) + 2) + `
create function clinic_reception.balance(w uuid, a text, k text, v text) returns numeric language sql stable as $$ select coalesce(sum(l.debit - l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.workspace_id = w and l.account = a and j.dimensions->>k = v $$;
create function clinic_reception.account(c text) returns text language sql immutable as $$ select c $$;
create function clinic_reception.due(i_ uuid) returns numeric language sql stable as $$ select i.amount - i.payer_amount - i.credit_amount - coalesce((select sum(amount) from clinic_reception.allocations where invoice_id = i.id), 0) from clinic_reception.invoices i where i.id = i_ $$;
create function clinic_reception.service_value(i_ uuid) returns numeric language sql stable as $$ select coalesce(o.net_revenue, 0) from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id where i.id = i_ $$;
create function clinic_reception.consult_kind(n text) returns text language sql immutable as $$ select 'K'::text $$;
create function clinic_reception.void_direct_ok(o uuid, s uuid) returns boolean language sql stable as $$ select true $$;
create function clinic_reception.review_operation_before_corrections(w uuid, p jsonb, m uuid) returns jsonb language sql as $$ select p $$;
create function clinic_reception.home_unit_nurse_pick(p_order uuid, out provider_id uuid, out nurse_key text, out nurse uuid, out rate numeric, out why text) language sql stable as $$ select null::uuid, null::text, null::uuid, null::numeric, 'skip' $$;
-- event_post without the drawer and the day lock: the journal, its lines and their copy in the ledger
create function clinic_reception.event_post(w uuid, s text, i uuid, t text, dr text, cr text, a numeric, d jsonb default '{}') returns uuid language plpgsql as $$ declare v uuid; e uuid; begin
  if a = 0 then return null; end if;
  insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id) values (w, s, i, t, d, public.my_admin_id()) returning id into v; insert into clinic_reception.journal_lines values (v, dr, a, 0), (v, cr, 0, a);
  insert into clinic_finance.entries(source, source_id, description, created_by) values ('reception_' || s, v, t, public.my_admin_id()) returning id into e; insert into clinic_finance.lines values (e, dr, a, 0), (e, cr, 0, a); return v; end $$;
-- the report reads one thing here: the referral fees per order
create function public.report_referral_efficiency(p_from date, p_to date, p_branch uuid) returns jsonb language plpgsql stable as $$ declare v jsonb; begin
  with fees as (
    select j.source_id order_id, sum(l.credit - l.debit) fee from clinic_reception.journal j
      join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120'
     where j.source in ('referral_fee', 'referral_reversal', 'referral_restore') group by j.source_id),
  g as (select 1) select jsonb_agg(f) into v from fees f; return v; end $$;
`;
const REAL = [['20261017051044', 'clinic_reception.post'], ['20261119010000', 'clinic_reception.sync_referral'], ['20261119010000', 'clinic_reception.referral_follow_cut'],
  ['20261126060000', 'clinic_reception.home_nurse_booked'], ['20261126060000', 'clinic_reception.home_nurse_sync'], ['20261126060000', 'clinic_reception.home_nurse_try'], ['20261126060000', 'clinic_reception.home_nurse_follow_cut'], ['20261126060000', 'clinic_reception.home_nurse_on_order'],
  ['20261205390000', 'clinic_reception.home_unit_nurse_held'], ['20261205390000', 'clinic_reception.home_unit_nurse_sync'], ['20261205390000', 'clinic_reception.home_unit_nurse_try'], ['20261205390000', 'clinic_reception.home_unit_nurse_follow_cut'], ['20261205390000', 'clinic_reception.home_unit_nurse_on_order'],
  ['20261115240000', 'clinic_reception.review_operation', 'clinic_reception.review_operation_before_conditional'], ['20261224160000', 'clinic_reception.void_direct_apply'], ['20261126200000', 'clinic_reception.platform_cut'], ['20261126110000', 'clinic_finance.month_end_lines'],
  ['20261126210000', 'clinic_finance.employee_debt_post'], ['20261126210000', 'clinic_finance.employee_debt_row'], ['20261126210000', 'clinic_finance.employee_debt_materialize'], ['20261127090000', 'clinic_finance.employee_debt_open_schedule'], ['20261017012749', 'clinic_finance.employee_advance']];
const TRIGGERS = ['referral', 'home_nurse', 'home_unit_nurse'].map(n => `create trigger ${n}_follow_credit after update of credit_amount on clinic_reception.invoices for each row when (new.credit_amount is distinct from old.credit_amount) execute function clinic_reception.${n}_follow_cut();\n`).join('')
  + ['home_nurse', 'home_unit_nurse'].map(n => `create trigger ${n}_on_order after update of status, performed_by on clinic_reception.orders for each row execute function clinic_reception.${n}_on_order();\n`).join('')
  + `create function clinic_reception.void_amount() returns trigger language plpgsql as $$ begin -- as clinic_reception.correction_request_check: the server sets the amount
  if new.kind = 'service_void' then new.amount := (select i.amount - i.payer_amount from clinic_reception.invoices i where i.id = new.subject_id) - coalesce((select sum(q.amount) from clinic_reception.requests q where q.subject_id = new.subject_id and q.status = 'approved' and q.kind in ('credit_note', 'service_void')), 0); end if; return new; end $$;
create trigger void_amount before insert on clinic_reception.requests for each row execute function clinic_reception.void_amount();\n`;
const DATA = `insert into clinic_reception.workspaces(name, mode, branch_id) values ('live', 'live', public.default_branch_id()); insert into clinic_reception.services(workspace_id, code, name, department, price) select id, 'K1', 'كشف تجربة', 'تجربة', 400 from clinic_reception.workspaces;
insert into clinic_finance.accounts values ('1111'); insert into clinic_finance.registers(account_code) values ('1111'); insert into clinic_finance.shifts(register_id, opened_at, opening_book) select id, now() - interval '1 hour', 50 from clinic_finance.registers;
insert into clinic_finance.month_end_parties values ('vezeeta', 'منصة', 25);`;
exports.stand = async db => { for (const s of ['set check_function_bodies = off;', TABLES, SMALL, ...REAL.map(r => real(...r).replace("p_source='doctor_fee' then", "p_source in ('doctor_fee','referral_fee') then")), TRIGGERS, DATA]) await db.exec(s); return db; };
/** What the approval of a credit note needs on top: its REAL body (20261017043735, renamed on the server) and a thin clinic_reception_command that hands over the two actions of the screens. */
exports.notes = async db => {
  for (const s of [T('clinic_reception.packages', ID) + T('clinic_reception.registers', ID), real('20261017043735', 'clinic_reception.review_operation', 'clinic_reception.financial_review_operation'),
    `create function public.clinic_reception_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$ declare me uuid := public.my_admin_id(); v uuid; begin
  if a = 'request' then insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by) values (w, p->>'kind', (p->>'subject_id')::uuid, (p->>'amount')::numeric, p, p->>'reason', p->>'evidence', me) returning id into v; return jsonb_build_object('id', v);
  elsif a = 'request_review' then if (select role from public.admins where id = me) <> 'financial_manager' then raise exception 'القرار ده للمدير المالي'; end if; return clinic_reception.financial_review_operation(w, p, me); end if; raise exception 'action'; end $$;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;`]) await db.exec(s);
};
