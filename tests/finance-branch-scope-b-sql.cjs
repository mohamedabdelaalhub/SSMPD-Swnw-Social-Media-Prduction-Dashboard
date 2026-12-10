// ci:fast
// 20261210160000 «فصل الفروع في الحسابات — PR B» (PGlite) on the LIVE bodies of the 7 functions it patches (read 2026-12-10 through the
// mailbox, tests/fixtures/finance-branch-scope-b-functions-live.sql), with the PR A helpers (20261210150000) taken verbatim from its file.
// Owner 2026-12-10: «عايز فصل تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني» / «عايز الفصل يبقي آمن تماما»; the patient
// archive is per branch, so no patient-linked money of another branch either.
//   1) Sono only: account statement (account + register), cash vouchers, entry origin, entry people, tax report are BYTE-IDENTICAL
//      before / after for a Sono accountant, the FM, a super_admin on «all» and on Sono.
//   2) With Zamzam rows: the Sono accountant / SA on Sono get the same Sono output (no Zamzam line, voucher, patient invoice, «as of»);
//      a Zamzam register statement is refused, a Zamzam entry origin is «القيد غير موجود», entry people skips it; SA on Zamzam gets only
//      Zamzam; SA «all» both.
//   3) Refused without PR A, second run refused, exact rollback, live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210160000_finance_branch_scope_b.sql'), RB = R('supabase/rollbacks/20261210160000_finance_branch_scope_b.rollback.sql');
const MIG_A = R('supabase/migrations/20261210150000_finance_branch_scope_a.sql');
const HELPERS = MIG_A.slice(MIG_A.indexOf('create function clinic_finance.visible_branches()'), MIG_A.indexOf('revoke all on function clinic_finance.visible_branches()'));
const LIVE = R('tests/finance-branch-scope-b-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const FX = R('tests/fixtures/finance-branch-scope-b-functions-live.sql').split('\n-- ---\n');
assert.equal(FX.length, 7);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3);
const SREG = U(11), ZREG = U(12), SSH = U(21), ZSH = U(22), SE = U(31), ZE = U(32), SV = U(41), ZV = U(42), SI = U(51), ZI = U(52);
const D = "(now() at time zone 'Africa/Cairo')::date";
const PEOPLE_TABLES = ['doctor_payouts', 'requests', 'supplier_actions', 'month_end_settlements', 'treasury_transfers', 'peer_handovers', 'instapay_deposits', 'drawer_requests', 'float_moves', 'business_requests', 'partner_moves', 'employee_debts', 'advance_uses', 'manual_batches', 'pos_settlements', 'ec_claim_payments'];
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    set check_function_bodies = off;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true);
    insert into public.admins values ('${SA}','super_admin','مالك تجربة'),('${FM}','financial_manager','مدير مالي تجربة'),('${ACC}','accountant','محاسب سونو تجربة');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = $1) $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}'::uuid, '${ZM}'::uuid] else array[public.default_branch_id()] end $$;
    create function public.active_branch_id() returns uuid language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.money_scope() returns text language sql stable as $$ select 'all' $$;
    create table clinic_finance.accounts(code text primary key, name text, kind text);
    create table clinic_finance.account_config(code text primary key, parent_code text);
    create table clinic_finance.registers(id uuid primary key, name text, branch_id uuid not null, account_code text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, branch_id uuid not null);
    create table clinic_finance.entries(id uuid primary key, business_date date, created_at timestamptz default now(), created_by uuid, branch_id uuid not null, shift_id uuid,
      description text, source text, source_id uuid, event_no bigserial);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_finance.cash_vouchers(id uuid primary key, shift_id uuid, account text, amount numeric, reference text, gross numeric, withheld numeric, branch text, recipient text,
      created_by uuid, reviewed_by uuid, created_at timestamptz default now());
    create table clinic_finance.invoices(id uuid primary key, reference text, patient_ref text, amount numeric, created_at timestamptz default now(), voided boolean default false, branch_id uuid not null);
    create table clinic_finance.payments(id uuid primary key, reference text, branch_id uuid);
    create table clinic_finance.recurring_expenses(id uuid primary key, branch_id uuid);
    create table clinic_finance.supplier_receipts(id uuid primary key, invoice_date date);
    create table clinic_finance.invoice_tax_status(doc_kind text, doc_id uuid);
    create table clinic_finance.tax_settings(id boolean, rate numeric);
    ${PEOPLE_TABLES.map(t => `create table clinic_finance.${t}(id uuid primary key, created_by uuid, reviewed_by uuid, decided_by uuid, requested_by uuid, approved_by uuid, reference text, evidence text, gross numeric, withheld numeric, doctor_key text, branch_id uuid);`).join('\n    ')}
    create table clinic_finance.cash_cases(id uuid primary key, settle_by uuid, settle_reviewed_by uuid);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid);
    create table clinic_reception.patients(id uuid primary key, name text);
    create table clinic_reception.payments(id uuid primary key, workspace_id uuid, shift_id uuid, patient_id uuid, method text, amount numeric, reference text, created_at timestamptz default now());
    create table clinic_reception.allocations(payment_id uuid, invoice_id uuid);
    create table clinic_reception.visits(id uuid primary key, workspace_id uuid, opened_at timestamptz);
    create table clinic_reception.invoices(id uuid primary key, visit_id uuid);
    create table clinic_reception.journal(id uuid primary key, actor_id uuid, dimensions jsonb);
    create table clinic_reception.requests(id uuid primary key, created_by uuid, reviewed_by uuid);
    create function clinic_finance.require_access(text) returns uuid language plpgsql stable as $$ begin if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if; return public.my_admin_id(); end $$;
    create function clinic_finance.require_books() returns void language plpgsql stable as $$ begin perform clinic_finance.require_access('view'); end $$;
    create function clinic_finance.allowed(text) returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.can_view_books() returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.statement_entry_details(uuid) returns jsonb language sql stable as $$ select '{}'::jsonb $$;
    create function clinic_finance.statement_invoice_people(uuid) returns jsonb language sql stable as $$ select '{}'::jsonb $$;
    create function clinic_finance.tax_doc(text, uuid) returns jsonb language sql stable as $$ select jsonb_build_object('date', i.created_at, 'amount', i.amount, 'patient', i.patient_ref, 'is_tax_invoice', true) from clinic_finance.invoices i where i.id = $2 $$;
    create function clinic_finance.tax_effective(text, timestamptz, clinic_finance.invoice_tax_status) returns jsonb language sql stable as $$ select jsonb_build_object('portal_status', 'pending') $$;
    insert into clinic_finance.accounts values ('0102010201','خزنة تحصيل سونو','asset'),('0102010204','خزنة تحصيل زمزم','asset'),('0401','إيرادات','income'),('0102','النقدية','asset');
    insert into clinic_finance.account_config values ('0102010201','0102'),('0102010204','0102'),('0401',null),('0102',null);
    insert into clinic_reception.workspaces values ('${U(90)}','live');
    ${HELPERS}`);
  for (const f of FX) await db.exec(f);
  await db.exec(`insert into clinic_finance.registers values ('${SREG}','تحصيل سونو','${SONO}','0102010201');
    insert into clinic_finance.shifts values ('${SSH}','${SREG}','${SONO}');
    insert into clinic_finance.cash_vouchers(id, shift_id, account, amount, reference, created_by) values ('${SV}','${SSH}','0401',100,'SV-1','${ACC}');
    insert into clinic_finance.entries(id, business_date, created_by, branch_id, shift_id, description, source, source_id) values ('${SE}',${D},'${ACC}','${SONO}','${SSH}','سند سونو','cash_voucher','${SV}');
    insert into clinic_finance.lines values ('${SE}','0102010201',100,0),('${SE}','0401',0,100);
    insert into clinic_finance.invoices(id, reference, patient_ref, amount, branch_id) values ('${SI}','INV-S','مريض سونو',200,'${SONO}');
    insert into clinic_reception.patients values ('${U(61)}','مريض سونو كاش');
    insert into clinic_reception.shifts values ('${U(62)}','${SSH}');
    insert into clinic_reception.payments values ('${U(63)}','${U(90)}','${U(62)}','${U(61)}','pos',300,'POS-S',now());`);
  const as = async (who, sql) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const call = async (who, sql) => { try { const [r] = await as(who, sql); return JSON.stringify(r.v); } catch (e) { return 'ERR ' + e.message; } };
  const pick = async (who, b) => { await db.query('delete from public.admin_active_branch where admin_id = $1', [who]); if (b) await db.query('insert into public.admin_active_branch values ($1,$2)', [who, b]); };
  const outputs = async (who, reg = SREG, entry = SE) => ({
    statement: await call(who, `select public.clinic_finance_account_statement('0102', ${D} - 30, ${D}, true, null, 0, 200, null) v`),
    register: await call(who, `select public.clinic_finance_account_statement(null, ${D} - 30, ${D}, true, '${reg}', 0, 200, null) v`),
    vouchers: await call(who, `select public.clinic_finance_cash_vouchers(${D} - 30, ${D}, 0) v`),
    origin: await call(who, `select public.clinic_finance_entry_origin('${entry}') v`),
    people: await call(who, `select public.clinic_finance_entry_people(array['${SE}','${ZE}']::uuid[]) v`),
    tax: await call(who, `select public.clinic_finance_tax_report(${D} - 30, ${D}) v`),
  });
  const PEOPLE = [['accountant', ACC], ['fm', FM], ['sa_all', SA], ['sa_sono', SA]];
  const all = async () => { const o = {}; for (const [k, who] of PEOPLE) { await pick(SA, k === 'sa_sono' ? SONO : null); o[k] = await outputs(who); } await pick(SA, null); return o; };
  const before = await all();
  for (const [k, v] of Object.entries(before.accountant)) assert.ok(!v.startsWith('ERR'), 'sanity: ' + k + ' works before: ' + v);
  assert.match(before.accountant.statement, /سند سونو/); assert.match(before.accountant.register, /مريض سونو كاش/); assert.match(before.accountant.tax, /مريض سونو/);
  await db.exec('create schema tmp_hide; alter function clinic_finance.visible_branches() set schema tmp_hide');
  await assert.rejects(() => db.exec(MIG), /طبّق migration 20261210150000_finance_branch_scope_a الأول/); await db.exec('rollback');
  await db.exec('alter function tmp_hide.visible_branches() set schema clinic_finance');
  await assert.rejects(() => db.exec(RB), /الملف ده مش متطبق/); await db.exec('rollback');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = await all();
  for (const [k] of PEOPLE) for (const part of Object.keys(before[k])) assert.equal(after[k][part], before[k][part], `Sono byte-identical: ${k} / ${part}`);
  // Zamzam rows
  await db.exec(`insert into clinic_finance.registers values ('${ZREG}','تحصيل زمزم','${ZM}','0102010204');
    insert into clinic_finance.shifts values ('${ZSH}','${ZREG}','${ZM}');
    insert into clinic_finance.cash_vouchers(id, shift_id, account, amount, reference, created_by) values ('${ZV}','${ZSH}','0401',700,'ZV-1','${SA}');
    insert into clinic_finance.entries(id, business_date, created_by, branch_id, shift_id, description, source, source_id) values ('${ZE}',${D},'${SA}','${ZM}','${ZSH}','سند زمزم','cash_voucher','${ZV}');
    insert into clinic_finance.lines values ('${ZE}','0102010204',700,0),('${ZE}','0401',0,700);
    insert into clinic_finance.invoices(id, reference, patient_ref, amount, branch_id) values ('${ZI}','INV-Z','مريض زمزم',900,'${ZM}');
    insert into clinic_reception.patients values ('${U(71)}','مريض زمزم كاش');
    insert into clinic_reception.shifts values ('${U(72)}','${ZSH}');
    insert into clinic_reception.payments values ('${U(73)}','${U(90)}','${U(72)}','${U(71)}','pos',800,'POS-Z',now());`);
  const leak = /زمزم|ZV-1|INV-Z|POS-Z/;
  const withZ = await all();
  for (const k of ['accountant', 'sa_sono']) for (const part of Object.keys(withZ[k])) {
    assert.doesNotMatch(withZ[k][part], leak, `${k} / ${part}: Zamzam leaked`);
    assert.equal(withZ[k][part], before[k][part], `Sono unchanged with Zamzam rows present: ${k} / ${part}`);
  }
  for (const k of ['fm', 'sa_all']) { assert.match(withZ[k].statement, /سند زمزم/); assert.match(withZ[k].tax, /مريض زمزم/); assert.match(withZ[k].vouchers, /ZV-1/); }
  // direct calls with Zamzam ids by the Sono accountant
  const z = await outputs(ACC, ZREG, ZE);
  assert.match(z.register, /الخزينة غير مربوطة بحساب/, 'Zamzam register statement refused'); assert.doesNotMatch(z.register, /مريض زمزم كاش/);
  assert.match(z.origin, /القيد غير موجود/, 'Zamzam entry origin: not found');
  assert.deepEqual(Object.keys(JSON.parse(z.people)), [SE], 'entry people: the Zamzam entry is skipped');
  // SA on Zamzam: only Zamzam
  await pick(SA, ZM); const sz = await outputs(SA, ZREG, ZE); await pick(SA, null);
  assert.match(sz.statement, /سند زمزم/); assert.doesNotMatch(sz.statement, /سند سونو/); assert.match(sz.register, /مريض زمزم كاش/);
  assert.match(sz.vouchers, /ZV-1/); assert.doesNotMatch(sz.vouchers, /SV-1/); assert.match(sz.tax, /مريض زمزم/); assert.doesNotMatch(sz.tax, /مريض سونو/);
  assert.match(sz.origin, /ZV-1/);
  // rollback: exact bodies
  const def = async f => (await db.query(`select pg_get_functiondef('${f}'::regprocedure) d`)).rows[0].d;
  await db.exec(RB);
  for (const f of FX) {
    const name = f.match(/CREATE OR REPLACE FUNCTION ([\w.]+)\(/)[1], sig = (await db.query(`select p.oid::regprocedure::text s from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = $1`, [name])).rows[0].s;
    assert.equal((await def(sig)).trim(), f.trim(), 'rollback exact: ' + name);
  }
  assert.equal((await db.query("select to_regclass('clinic_finance.branch_scope_b_saved_defs') t")).rows[0].t, null);
  console.log('PASS finance branch scope B: statements / register statement (patient names) / vouchers / entry origin / entry people / tax report byte-identical for accountant / FM / SA all / SA Sono, also with Zamzam rows present; Sono accountant: Zamzam register refused, entry «القيد غير موجود», people skipped; SA on Zamzam only Zamzam; needs PR A; exact rollback; live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
