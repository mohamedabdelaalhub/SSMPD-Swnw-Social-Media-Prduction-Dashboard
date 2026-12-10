// ci:fast
// 20261210140000 «حساب كل فرع لوحده» (PGlite) on the 29 LIVE bodies the migration is built on (tests/fixtures/doctor-balance-branch-live.sql,
// read 2026-12-10 through the mailbox; the migration checks md5(prosrc) of each) with stand-ins of what they call:
//   - Sono-only data (today): every balance / held / payable / desk number and the statement / dues / accounts / payable / report / desk
//     detail JSON is the same before and after, for the owner, the FM and the Sono-scoped accountant; old payouts are Sono;
//   - a Zamzam earning: the doctor's Sono and Zamzam balances are separate; a payout from a Zamzam shift can't take Sono money and one from
//     a Sono shift can't take Zamzam money (trigger, desk request, accounting payout cap, approval); the desk in Zamzam offers only Zamzam
//     cases; the drawer float (Sono) never pays a Zamzam payout;
//   - statement filter: one branch through the 4-arg RPCs; the accountant (Sono only) is refused Zamzam and sees Sono by default;
//   - anchors exact, second run refused, the rollback restores every body exactly and drops the rest; the live dry-run carries the body.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210140000_doctor_balance_per_branch.sql'), RB = R('supabase/rollbacks/20261210140000_doctor_balance_per_branch.rollback.sql');
const LIVE = R('tests/doctor-balance-per-branch-live-rollback.sql'), FIX = R('tests/fixtures/doctor-balance-branch-live.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3), REC = U(4), ZREC = U(5);
const WS = U(10), WS2 = U(11), PR1 = U(20), PR2 = U(21), PR1Z = U(22), REG_S = U(30), REG_Z = U(31), SH_S = U(32), SH_Z = U(33);
const RX1 = U(40), RX2 = U(41), RX3 = U(42), RX4 = U(43);
const D1 = 'EMP-1', D2 = 'EMP-2';
const PATCHED = ['clinic_finance.doctor_payout_before_review(text,jsonb,uuid)', 'clinic_finance.desk_row(clinic_reception.providers,date)',
  'public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'clinic_finance.doctor_command_before_fixed(text,jsonb,uuid)', 'clinic_finance.float_doctor_pay(uuid)',
  'clinic_finance.doctor_statement(text,date,date)', 'clinic_finance.doctor_statement_detail(text,date,date)', 'clinic_finance.doctor_dues_before_rx(text,date,date)',
  'clinic_finance.doctor_dues_before_overpaid(text,date,date)', 'clinic_finance.doctor_dues(text,date,date)', 'clinic_finance.doctor_accounts()',
  'public.clinic_finance_doctor_payable(text)', 'public.report_doctor_dues_before_balances(date,date,uuid,uuid)', 'public.report_doctor_dues(date,date,uuid,uuid)',
  'public.clinic_reception_doctor_debts(uuid,uuid)', 'public.hr_offboarding_command(text,jsonb)'];
(async () => {
  const db = new PGlite();
  await db.exec(`set check_function_bodies = off; create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text, active boolean default true, name text, email text);
    insert into public.admins(id, role, name) values ('${SA}','super_admin','مالك'),('${FM}','financial_manager','مدير مالي'),('${ACC}','accountant','محاسب'),('${REC}','reception','استقبال'),('${ZREC}','reception','استقبال زمزم');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','حدائق الأهرام',true),('${ZM}','زمزم',true);
    create table public.branch_settings(branch_id uuid primary key, is_default boolean, sort int); insert into public.branch_settings values ('${SONO}',true,1),('${ZM}',false,2);
    create view clinic_finance.branch_list as select branch_id id, true active, sort from public.branch_settings;
    create function public.default_branch_id() returns uuid language sql stable as $$ select branch_id from public.branch_settings where is_default $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active)
        else coalesce((select array_agg(ab.branch_id) from public.admin_branches ab where ab.admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$
      select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable as $$
      select coalesce(public.active_branch_id(), case when public.default_branch_id() = any(public.my_branch_ids()) then public.default_branch_id() end, (public.my_branch_ids())[1], public.default_branch_id()) $$;
    create function public.money_scope() returns text language sql stable as $$ select 'finance' $$;
    create function public.report_require(p text) returns void language sql as $$ select $$;
    create function public.report_workspaces(p_branch uuid) returns table(workspace_id uuid, branch_id uuid, branch_name text) language sql stable as $$
      select w.id, w.branch_id, 'x' from clinic_reception.workspaces w where w.mode = 'live' and (p_branch is null or w.branch_id = p_branch) $$;
    -- reception
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid);
    create table clinic_reception.providers(id uuid primary key, workspace_id uuid, name text, doctor_key text, department text default '', branch text default '', active boolean default true, capacity int default 0, booking_gap boolean default false);
    create table clinic_reception.journal(id uuid primary key default gen_random_uuid(), workspace_id uuid, source text, source_id uuid default gen_random_uuid(), description text default '', dimensions jsonb, created_at timestamptz default now());
    create table clinic_reception.journal_lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_reception.invoices(id uuid primary key, invoice_no text, description text default 'كشف', amount numeric, created_at timestamptz default now(), finance_invoice_id uuid, patient_id uuid, order_id uuid, visit_id uuid, due_amt numeric default 0);
    create table clinic_reception.claims(invoice_id uuid, amount numeric, paid numeric, contractual numeric, entity_id uuid);
    create table clinic_reception.entities(id uuid primary key, name text);
    create table clinic_reception.patients(id uuid primary key, name text, file_no text);
    create table clinic_reception.orders(id uuid primary key, snapshot jsonb, doctor_fee numeric, provider_id uuid, workspace_id uuid, service_id uuid, status text, completed_at timestamptz, created_at timestamptz, price numeric, quantity numeric, discount numeric);
    create table clinic_reception.services(id uuid primary key, code text, name text, department text);
    create table clinic_reception.requests(id uuid primary key, reason text, workspace_id uuid, subject_id uuid, kind text, status text);
    create table clinic_reception.refund_settlements(id uuid primary key, request_id uuid, reason_kind text, reason text, paid_at timestamptz, paid_by uuid, channel text, timing text, amount numeric);
    create table clinic_reception.visits(id uuid primary key, status text);
    create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(), workspace_id uuid, cashier_id uuid, status text, opened_at timestamptz default now(), finance_shift_id uuid);
    create table clinic_reception.appointments(provider_id uuid, status text, starts_at timestamptz);
    create function clinic_reception.due(p uuid) returns numeric language sql stable as $$ select coalesce((select due_amt from clinic_reception.invoices where id = p), 0) $$;
    create function clinic_reception.access(p_ws uuid, p_action text) returns uuid language sql as $$ select p_ws $$;
    create function clinic_reception.refund_rx(p uuid) returns text language sql stable as $$ select 'RX' $$;
    create function clinic_reception.refund_reason_label(p text) returns text language sql stable as $$ select p $$;
    create function clinic_reception.admin_name(p uuid) returns text language sql stable as $$ select 'x' $$;
    create function clinic_reception.correction_staff() returns boolean language sql stable as $$ select false $$;
    -- finance
    create table clinic_finance.registers(id uuid primary key, name text, branch_id uuid);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text default 'open', branch_id uuid);
    create table clinic_finance.invoices(id uuid primary key, reference text, patient_ref text default '', description text default 'x', amount numeric, created_at timestamptz default now(), voided boolean default false, branch_id uuid not null);
    create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(), doctor_key text not null, gross numeric not null check (gross > 0), withheld numeric not null default 0,
      method text not null default 'cash', shift_id uuid references clinic_finance.shifts(id), reference text not null default 'ref', period_from date not null default current_date, period_to date not null default current_date,
      payload jsonb not null default '{}', created_by uuid not null default '${FM}', token uuid not null default gen_random_uuid(), created_at timestamptz not null default now(),
      status text not null default 'pending', reviewed_by uuid, reviewed_at timestamptz, review_note text);
    create table clinic_finance.desk_payouts(payout_id uuid, workspace_id uuid, provider_id uuid, requested_by uuid, computed_gross numeric, adjusted_by uuid, adjust_note text, handed_by uuid, handed_at timestamptz, receipt_path text, receipt_by uuid, receipt_at timestamptz, created_at timestamptz default now());
    create table clinic_finance.doctor_accruals(id uuid primary key default gen_random_uuid(), invoice_id uuid, doctor_key text, delta numeric, created_at timestamptz default now());
    create table clinic_finance.opening_details(account text, subject text, debit numeric, credit numeric);
    create table clinic_finance.doctor_allocations(invoice_id uuid, contract_id uuid, doctor_key text, doctor_name text, earned numeric default 0);
    create table clinic_finance.doctor_extra_allocations(invoice_id uuid, doctor_key text, earned numeric default 0);
    create table clinic_finance.doctor_allocation_lines(invoice_id uuid, line_no int, service_code text, service_name text, amount numeric, terms jsonb, contract_id uuid, line_deduction numeric);
    create table clinic_finance.desk_payout_rx(payout_id uuid, rx_invoice_id uuid, doctor_key text, fee numeric, created_at timestamptz default now());
    create table clinic_finance.doctor_payout_invoices(payout_id uuid, invoice_id uuid, doctor_key text, fee numeric, created_at timestamptz default now());
    create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text, doctor_name text, status text, service_scope text, valid_from date, valid_to date, fee_kind text, fixed_amount numeric);
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, status, service_scope, valid_from, valid_to) values ('${D1}','د. واحد','active','كشف','2026-01-01','2027-01-01'),('${D2}','د. اتنين','active','كشف','2026-01-01','2027-01-01');
    create table clinic_finance.requests(invoice_id uuid, kind text, status text, amount numeric);
    create table clinic_finance.insurance_claims(id uuid primary key, invoice_id uuid, insurer text, amount numeric);
    create table clinic_finance.insurance_actions(claim_id uuid, kind text, status text, amount numeric);
    create table clinic_finance.payments(invoice_id uuid, amount numeric);
    create table clinic_finance.drawer_floats(id uuid primary key default gen_random_uuid(), active boolean default true, created_at timestamptz default now(), account_code text default '1115');
    insert into clinic_finance.drawer_floats default values;
    create table clinic_finance.float_moves(id uuid primary key default gen_random_uuid(), float_id uuid, kind text, amount numeric, item text, item_label text, account text, reason text, shift_id uuid, status text, post_review text,
      reviewed_by uuid, reviewed_at timestamptz, review_note text, payout_id uuid, created_by uuid, token uuid, entry_id uuid);
    create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);
    create function clinic_finance.invoice_fully_paid(p uuid) returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.lock_day() returns void language sql as $$ select $$;
    create function clinic_finance.allowed(a text) returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager') or (public.has_role('accountant') and a <> 'review')) $$;
    create function clinic_finance.require_access(a text) returns uuid language plpgsql as $$ begin if not clinic_finance.allowed(a) then raise exception 'ليس لديك صلاحية' using errcode = '42501'; end if; return public.my_admin_id(); end $$;
    create function clinic_finance.payout_review_mode() returns text language sql stable as $$ select 'fm' $$;
    create function clinic_finance.desk_approver() returns boolean language sql stable as $$ select public.has_role('financial_manager') or public.has_role('super_admin') $$;
    create function clinic_finance.desk_payout_json(q clinic_finance.doctor_payouts) returns jsonb language sql stable as $$ select jsonb_build_object('id', q.id, 'gross', q.gross, 'status', q.status) $$;
    create function clinic_finance.desk_held_cases(k text) returns jsonb language sql stable as $$ select '[]'::jsonb $$;
    create function clinic_finance.desk_not_today(k text) returns jsonb language sql stable as $$ select '[]'::jsonb $$;
    create function clinic_finance.shift_cash(s uuid) returns numeric language sql stable as $$ select 0::numeric $$;
    create function clinic_finance.float_balance(f uuid) returns numeric language sql stable as $$ select 100000::numeric $$;
    create function clinic_finance.post(a text, b uuid, c text, d uuid, e text, f text, g numeric) returns uuid language sql as $$ select gen_random_uuid() $$;
    create function clinic_finance.doctor_payout_before_held_cases(a text, p jsonb, t uuid default null) returns jsonb language sql as $$ select clinic_finance.doctor_payout_before_review(a, p, t) $$;
    create function clinic_finance.with_patient_names(v jsonb) returns jsonb language sql stable as $$ select v $$;
    create function clinic_finance.doctor_statement_pre_names(k text, f date, t date) returns jsonb language sql stable as $$ select clinic_finance.doctor_statement(k, f, t) $$;
    create function clinic_finance.doctor_statement_detail_pre_names(k text, f date, t date) returns jsonb language sql stable as $$ select clinic_finance.doctor_statement_detail(k, f, t) $$;
    create function clinic_finance.doctor_command_before_payout2(a text, p jsonb, t uuid) returns uuid language plpgsql as $$ declare v uuid; begin
      insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, payload, created_by, token)
      values (p->>'doctor_key', (p->>'gross')::numeric, (p->>'withheld')::numeric, p->>'method', case when p->>'method' = 'cash' then (p->>'shift_id')::uuid end, p, public.my_admin_id(), t) returning id into v; return v; end $$;
    -- data: today everything is Sono
    insert into clinic_reception.workspaces values ('${WS}','live','${SONO}');
    insert into clinic_reception.providers(id, workspace_id, name, doctor_key) values ('${PR1}','${WS}','د. واحد','${D1}'),('${PR2}','${WS}','د. اتنين','${D2}');
    insert into clinic_reception.invoices(id, invoice_no, amount, due_amt) values ('${RX1}','1',2000,0),('${RX2}','2',600,300),('${RX3}','3',800,0),('${RX4}','4',1000,0);
    insert into clinic_finance.registers values ('${REG_S}','سونو','${SONO}'),('${REG_Z}','زمزم','${ZM}');
    insert into clinic_finance.shifts values ('${SH_S}','${REG_S}','${REC}','open','${SONO}'),('${SH_Z}','${REG_Z}','${ZREC}','open','${ZM}');
    insert into clinic_reception.shifts(workspace_id, cashier_id, status, finance_shift_id) values ('${WS}','${REC}','open','${SH_S}');
    insert into clinic_finance.doctor_payouts(doctor_key, gross, shift_id, status) values ('${D1}', 200, '${SH_S}', 'approved');
    create schema clinic_people;
    create table clinic_people.people(id uuid primary key, doctor_key text, finance_subject text, code text, status text default 'active', admin_id uuid, end_date date);
    create table clinic_people.offboarding_cases(id uuid primary key, request_id uuid, person_id uuid, last_day date, reason text, reason_note text, created_by uuid, status text default 'requested',
      sheet_by uuid, sheet_at timestamptz, revision int default 0, updated_at timestamptz);
    create table clinic_people.offboarding_lines(id uuid primary key default gen_random_uuid(), case_id uuid, kind text, source text, label text, amount numeric, ref_id uuid, resolution text, created_by uuid);
    create table clinic_people.custody_items(id uuid, holder_id uuid, status text, item_name text, code text, value numeric);
    create table clinic_people.audit(actor_id uuid, action text, record_id uuid, before_data jsonb, after_data jsonb);
    insert into clinic_people.people(id, doctor_key, code) values ('${U(60)}','${D1}','${D1}');
    insert into clinic_people.offboarding_cases(id, person_id, last_day, reason, created_by) values ('${U(61)}','${U(60)}',current_date,'other','${SA}');
    set check_function_bodies = off;`);
  const fee = async (ws, pr, inv, amt) => db.exec(`with j as (insert into clinic_reception.journal(workspace_id, source, dimensions) values ('${ws}','doctor_fee', jsonb_build_object('provider_id','${pr}','invoice_id','${inv}')) returning id)
    insert into clinic_reception.journal_lines(entry_id, account, credit) select id, '2120', ${amt} from j`);
  await fee(WS, PR1, RX1, 1000); await fee(WS, PR1, RX2, 300); await fee(WS, PR2, RX3, 400);
  await db.exec(FIX);
  await db.exec('set check_function_bodies = on');
  const md5s = (await db.query(`select md5(prosrc) m from pg_proc where oid = 'clinic_finance.doctor_debts(text)'::regprocedure`)).rows[0].m;
  assert.equal(md5s, 'd435b4c5ee6985d293b7931645c5c023', 'fixture = the live body');
  const as = async (who, sql, p) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql, p)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const one = async (who, sql, p) => (await as(who, sql, p))[0].v;
  const defs = async () => { const o = {}; for (const f of PATCHED) o[f] = (await db.query(`select pg_get_functiondef('${f}'::regprocedure) d`)).rows[0].d; return o; };
  const NUM = `select jsonb_build_object('bal', clinic_finance.doctor_balance($1), 'held', clinic_finance.doctor_held_fees($1), 'pn', clinic_finance.doctor_payable_now($1),
      'dh', clinic_finance.desk_held($1), 'dp', (select coalesce(sum(fee), 0) from clinic_finance.desk_payable($1)), 'debts', clinic_finance.doctor_debts($1)) v`;
  const READS = async who => ({
    st: await one(who, `select public.clinic_finance_doctor_statement('${D1}', '2026-01-01', '2027-01-01') v`),
    det: await one(who, `select public.clinic_finance_doctor_statement_detail('${D1}', '2026-01-01', '2027-01-01') v`),
    dues: await one(who, `select public.clinic_finance_doctor_dues('${D1}', '2026-01-01', '2027-01-01') v`),
    acc: await one(who, `select clinic_finance.doctor_accounts() - 'generated_at' v`),
    pay: await one(who, `select public.clinic_finance_doctor_payable(null) v`),
    rep: await one(who, `select public.report_doctor_dues('2026-01-01', '2027-01-01', null, null) v`),
    debts: await one(who, `select public.clinic_reception_doctor_debts('${WS}', '${PR1}') v`),
    desk: await one(who, `select public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id','${WS}','provider_id','${PR1}'), null) - 'payouts' v`) });
  const offb = async () => { await as(FM, `select public.hr_offboarding_command('load_defaults', jsonb_build_object('id','${U(61)}')) v`);
    return (await db.query(`select label, amount::numeric::text a from clinic_people.offboarding_lines where case_id = '${U(61)}' order by label`)).rows.map(r => [r.label, r.a]); };
  const offBefore = await offb();
  assert.deepEqual(offBefore, [['رصيد الطبيب المستحق (حساب الطبيب)', '1100']]);
  const before = { d1: await one(null, NUM, [D1]), d2: await one(null, NUM, [D2]), sa: await READS(SA), fm: await READS(FM), acc: await READS(ACC) };
  assert.equal(+before.d1.bal, 1100); assert.equal(+before.d1.pn, 800); assert.equal(+before.d1.dp, 800);
  const defsBefore = await defs();

  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // Sono identical: the same numbers / JSON for every reader, the overloads agree with the 1-arg functions
  for (const k of [D1, D2]) {
    assert.deepEqual(await one(null, NUM, [k]), before[k === D1 ? 'd1' : 'd2'], '1-arg numbers unchanged ' + k);
    const sono = await one(null, `select jsonb_build_object('bal', clinic_finance.doctor_balance($1, $2), 'held', clinic_finance.doctor_held_fees($1, $2), 'pn', clinic_finance.doctor_payable_now($1, $2),
      'dh', clinic_finance.desk_held($1, $2), 'dp', (select coalesce(sum(fee), 0) from clinic_finance.desk_payable($1, $2)), 'debts', clinic_finance.doctor_debts($1, $2)) v`, [k, [SONO]]);
    assert.deepEqual(sono, before[k === D1 ? 'd1' : 'd2'], 'Sono overloads = group today ' + k);
    assert.equal(+await one(null, 'select clinic_finance.doctor_balance($1, $2) v', [k, [ZM]]), 0, 'Zamzam empty ' + k);
  }
  for (const [w, key] of [[SA, 'sa'], [FM, 'fm'], [ACC, 'acc']]) assert.deepEqual(await READS(w), before[key], 'reads unchanged for ' + key);
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.doctor_payouts where branch_id = '${SONO}'`)).rows[0].n, 1, 'old payouts are Sono');
  assert.deepEqual(await offb(), offBefore, 'final settlement: the same single Sono line');
  const defsAfter = await defs();
  assert.match(defsAfter['clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'], /desk_payable\(p\.doctor_key, array\[clinic_finance\.ws_branch\(p\.workspace_id\)\]\) x/);

  // Sono-earned money can't leave from a Zamzam shift
  const ins = (shift, gross, status = 'pending', k = D1) => db.query(`insert into clinic_finance.doctor_payouts(doctor_key, gross, shift_id, status) values ($1, $2, $3, $4) returning id, branch_id`, [k, gross, shift, status]);
  await assert.rejects(() => ins(SH_Z, 1), /رصيد الطبيب في الفرع ده \(0\)/, 'Zamzam shift pays Sono fees');
  // a Zamzam earning for the same doctor
  await db.exec(`insert into clinic_reception.workspaces values ('${WS2}','live','${ZM}'); insert into clinic_reception.providers(id, workspace_id, name, doctor_key) values ('${PR1Z}','${WS2}','د. واحد','${D1}');
    insert into clinic_reception.shifts(workspace_id, cashier_id, status, finance_shift_id) values ('${WS2}','${ZREC}','open','${SH_Z}');`);
  await fee(WS2, PR1Z, RX4, 500);
  assert.equal(+await one(null, 'select clinic_finance.doctor_balance($1, $2) v', [D1, [SONO]]), 1100);
  assert.equal(+await one(null, 'select clinic_finance.doctor_balance($1, $2) v', [D1, [ZM]]), 500);
  assert.equal(+await one(null, 'select clinic_finance.doctor_balance($1) v', [D1]), 1600, 'group = Sono + Zamzam');
  assert.deepEqual(await offb(), [['رصيد الطبيب المستحق (حساب الطبيب)', '1100'], ['رصيد الطبيب المستحق (حساب الطبيب) — زمزم', '500']], 'final settlement: one line per branch');
  // a Sono debt is not netted against Zamzam money (and vice versa): Sono −300, Zamzam 500 → only the Zamzam line, 500 (the group would be 200)
  await db.exec(`with j as (insert into clinic_reception.journal(workspace_id, source, dimensions) values ('${WS}','doctor_receivable_refund', jsonb_build_object('provider_id','${PR1}')) returning id)
    insert into clinic_reception.journal_lines(entry_id, account, debit) select id, '1194', 1400 from j`);
  assert.equal(+await one(null, 'select clinic_finance.doctor_balance($1, $2) v', [D1, [SONO]]), -300);
  assert.deepEqual(await offb(), [['رصيد الطبيب المستحق (حساب الطبيب) — زمزم', '500']], 'no netting across branches');
  await db.exec(`delete from clinic_reception.journal_lines where account = '1194'`);
  // the offboarding bypass no longer lifts the branch cap
  await db.exec(`select set_config('swnw.offboarding_bypass', 'on', false)`);
  await assert.rejects(() => db.query(`insert into clinic_finance.doctor_payouts(doctor_key, gross, shift_id, status) values ($1, 1101, $2, 'pending')`, [D1, SH_S]), /رصيد الطبيب في الفرع ده \(1100\)/, 'bypass keeps the branch cap');
  await db.exec(`select set_config('swnw.offboarding_bypass', '', false)`);
  await assert.rejects(() => ins(SH_S, 1101), /رصيد الطبيب في الفرع ده \(1100\)/, 'Sono shift pays Zamzam fees');
  await assert.rejects(() => ins(SH_Z, 501), /رصيد الطبيب في الفرع ده \(500\)/);
  const okZ = (await ins(SH_Z, 500)).rows[0]; assert.equal(okZ.branch_id, ZM, 'payout takes the shift branch');
  await assert.rejects(() => ins(SH_Z, 1), /\(0\)/, 'Zamzam pending counts');
  await assert.rejects(() => db.query(`update clinic_finance.doctor_payouts set branch_id = '${SONO}' where id = $1`, [okZ.id]), /فرع الصرف ثابت/);
  // drawer float (Sono) never pays a Zamzam payout
  await db.query(`insert into clinic_finance.desk_payouts(payout_id, workspace_id, provider_id, requested_by, computed_gross) values ($1, '${WS2}', '${PR1Z}', '${ZREC}', 500)`, [okZ.id]);
  assert.equal((await db.query(`select branch_id from clinic_finance.desk_payouts where payout_id = $1`, [okZ.id])).rows[0].branch_id, ZM);
  await assert.rejects(() => as(FM, 'select clinic_finance.float_doctor_pay($1) v', [okZ.id]), /عهدة الدرج تخص الفرع الرئيسي/);
  await assert.rejects(() => db.query(`insert into clinic_finance.desk_payouts(payout_id, workspace_id, provider_id, requested_by, computed_gross) values ($1, '${WS}', '${PR1}', '${REC}', 500)`, [okZ.id]), /وردية الخزينة تخص فرع تاني/);
  // approval re-checks the branch balance
  await db.exec(`delete from clinic_reception.journal_lines where entry_id in (select id from clinic_reception.journal where workspace_id = '${WS2}')`);
  await assert.rejects(() => db.query(`update clinic_finance.doctor_payouts set status = 'approved' where id = $1`, [okZ.id]), /رصيد الطبيب في الفرع ده \(0\)/, 'approval in an emptied branch');
  await fee(WS2, PR1Z, RX4, 500);
  await db.exec(`delete from clinic_finance.desk_payouts; delete from clinic_finance.doctor_payouts where status = 'pending'`);

  // desk: each workspace offers and pays only its branch
  const desk = (who, action, payload) => one(who, 'select clinic_finance.doctor_payout_before_review($1, $2::jsonb, $3) v', [action, JSON.stringify(payload), U(900 + Math.floor(Math.random() * 99))]);
  const dz = await one(ZREC, `select public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id','${WS2}','provider_id','${PR1Z}'), null) v`);
  assert.equal(+dz.payable, 500); assert.equal(+dz.limit.balance, 500); assert.equal(dz.invoices.length, 1);
  const ds = await one(REC, `select public.clinic_reception_doctor_payout('detail', jsonb_build_object('workspace_id','${WS}','provider_id','${PR1}'), null) v`);
  assert.equal(+ds.payable, 800); assert.equal(+ds.limit.balance, 1100);
  const rz = await desk(ZREC, 'request', { workspace_id: WS2, provider_id: PR1Z });
  assert.equal(+rz.gross, 500, 'Zamzam desk asks for the Zamzam fees only');
  const rs = await desk(REC, 'request', { workspace_id: WS, provider_id: PR1 });
  assert.equal(+rs.gross, 800, 'a Zamzam pending does not block Sono; Sono asks for Sono fees only');
  assert.deepEqual((await db.query(`select q.branch_id, d.branch_id db from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts d on d.payout_id = q.id order by q.gross`)).rows.map(r => [r.branch_id, r.db]), [[ZM, ZM], [SONO, SONO]]);
  await db.exec(`update clinic_reception.shifts set finance_shift_id = '${SH_Z}' where workspace_id = '${WS}'; delete from clinic_finance.desk_payouts; delete from clinic_finance.doctor_payouts where status = 'pending';`);
  await assert.rejects(() => desk(REC, 'request', { workspace_id: WS, provider_id: PR1 }), /وردية الخزينة بتاعتك تخص فرع تاني/);
  await db.exec(`update clinic_reception.shifts set finance_shift_id = '${SH_S}' where workspace_id = '${WS}'`);

  // accounting payout: the cap is the paying branch's payable (Sono 800 even though the group could pay 1300)
  const cmd = (who, p) => one(who, 'select clinic_finance.doctor_command_before_fixed($1, $2::jsonb, gen_random_uuid()) v', ['payout', JSON.stringify(Object.assign({ doctor_key: D1, tax_pct: 0, withholding_pct: 0, withheld: 0, method: 'cash', reference: 'إيصال 1' }, p))]);
  await assert.rejects(() => cmd(FM, { gross: 900, shift_id: SH_S }), /المتاح 800/);
  await assert.rejects(() => cmd(FM, { gross: 501, shift_id: SH_Z }), /المتاح 500/);
  assert.ok(await cmd(FM, { gross: 500, shift_id: SH_Z }));
  await cmd(ACC, { gross: 100, method: 'bank', branch_id: ZM }).then(() => assert.fail('accountant Zamzam allowed'), e => assert.match(e.message, /الفرع ده مش من فروعك/, e.message));
  await db.exec(`delete from clinic_finance.doctor_payouts where status = 'pending'`);

  // statement filter
  const st = (who, b) => one(who, `select public.clinic_finance_doctor_statement('${D1}', '2026-01-01', '2027-01-01', $1::uuid) v`, [b]);
  assert.equal(+(await st(FM, ZM)).summary.balance, 500); assert.equal(+(await st(FM, SONO)).summary.balance, 1100); assert.equal(+(await st(FM, null)).summary.balance, 1600);
  assert.equal(+(await st(SA, ZM)).summary.balance, 500);
  await assert.rejects(() => st(ACC, ZM), e => e.code === '42501', 'accountant asks Zamzam');
  assert.equal(+(await one(ACC, `select public.clinic_finance_doctor_statement('${D1}', '2026-01-01', '2027-01-01') v`)).summary.balance, 1100, 'accountant sees Sono by default');
  assert.equal(+(await one(ZREC, `select clinic_finance.doctor_payable_now('${D1}', clinic_finance.doctor_view_branches()) v`)), 500, 'a Zamzam person reads Zamzam');
  assert.equal(+(await one(FM, `select public.clinic_finance_doctor_dues('${D1}', '2026-01-01', '2027-01-01', '${ZM}') v`)).dues.payable_now, 500);
  assert.equal(await db.query(`select current_setting('ssmpd.doctor_branch', true) v`).then(r => r.rows[0].v || ''), '', 'the filter does not leak');
  await assert.rejects(() => one(ACC, `select public.report_doctor_dues('2026-01-01', '2027-01-01', '${ZM}', null) v`), e => e.code === '42501');
  assert.equal(+(await one(FM, `select public.report_doctor_dues('2026-01-01', '2027-01-01', '${ZM}', null) v`)).totals.balance, 500);

  // rollback = the exact previous bodies, everything new gone
  await db.exec(`delete from clinic_reception.journal_lines where entry_id in (select id from clinic_reception.journal where workspace_id = '${WS2}'); delete from clinic_reception.workspaces where id = '${WS2}';`);
  await db.exec(RB);
  assert.deepEqual(await defs(), defsBefore, 'every patched body restored exactly');
  assert.deepEqual(await offb(), offBefore, 'final settlement back to one group line');
  for (const [w, key] of [[SA, 'sa'], [FM, 'fm'], [ACC, 'acc']]) assert.deepEqual(await READS(w), before[key], 'reads after rollback ' + key);
  assert.equal((await db.query(`select count(*)::int n from pg_proc where proname in ('ws_branch','payout_branch','doctor_view_branches','doctor_report_branches','payout_branch_guard') or (proname = 'doctor_balance' and pronargs = 2)`)).rows[0].n, 0);
  assert.equal((await db.query(`select count(*)::int n from information_schema.columns where table_schema = 'clinic_finance' and table_name in ('doctor_payouts','desk_payouts') and column_name = 'branch_id'`)).rows[0].n, 0);
  assert.equal((await db.query("select to_regclass('clinic_finance.doctor_branch_saved_defs') t")).rows[0].t, null);
  console.log('PASS doctor balance per branch: Sono identical for owner / FM / accountant (numbers + statement / dues / accounts / payable / report / desk / final settlement), settlement per branch with no netting, bypass keeps the cap, Sono and Zamzam balances separate, no cross-branch payout (trigger, desk, accounting cap, approval, float), statement filter + can-see, exact rollback, live bodies verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
