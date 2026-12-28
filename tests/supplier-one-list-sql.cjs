// ci:fast
// 20261227140000 (one table of a supplier's charges and credits) and 20261227142000 («سداد من خارج الخزينة»). PGlite with the REAL supplier migrations: both live dry-run files as
// written (each shows the fault before the change), the order of the files, twice refused, the exact rollbacks. Then the payment window on the new list. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { JSDOM } = require('jsdom'), { stand, PAGE } = require('./fixtures/pay-credit-choice-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), MG = 'supabase/migrations/', between = (s, k) => s.split('-- >>> ' + k + ' >>>\n')[1].split('-- <<< ' + k + ' <<<')[0];
const FILES = [['20261227140000_supplier_one_list', 'supplier-one-list'], ['20261227142000_supplier_paid_outside', 'supplier-paid-outside']].map(([n, t]) => ({ n, M: R(MG + n + '.sql'), RB: R('supabase/rollbacks/' + n + '.rollback.sql'), L: R('tests/' + t + '-live-rollback.sql') }));
for (const { M, RB, L } of FILES) { assert.equal(between(L, 'body'), between(M, 'body'), 'live file body == migration body'); assert.equal(between(L, 'rollback'), between(RB, 'rollback'), 'live file rollback == rollback file'); assert.ok(/\nrollback;\s*$/.test(L) && !/^commit;/m.test(L)); }
// the parts of the reception, the partners and the platforms the files read: shapes only
const MORE = `create schema if not exists clinic_reception; create table if not exists clinic_reception.workspaces(id uuid primary key, mode text); create table if not exists clinic_reception.suppliers(id uuid primary key, workspace_id uuid, inventory_supplier_id uuid);
  create table if not exists clinic_reception.journal(id uuid primary key, workspace_id uuid, dimensions jsonb, created_at timestamptz default now(), description text); create table if not exists clinic_reception.journal_lines(entry_id uuid, account text, debit numeric, credit numeric);
  create table if not exists clinic_finance.partners(id uuid primary key default gen_random_uuid(), name text, account text unique, active boolean default true);
  create table clinic_finance.month_end_parties(key text primary key, name text, account text, sort int); insert into clinic_finance.month_end_parties values ('vezeeta', 'منصة', '5233', 1);
  insert into clinic_finance.accounts values ('2135', 'مستحقات العاملين', 'liability') on conflict do nothing;`;
(async () => {
  const db = await stand(new PGlite()), q = async s => (await db.query(s)).rows; await db.exec(PAGE); await db.exec(MORE);
  await assert.rejects(db.exec(FILES[0].M), /الأول/); await db.exec('rollback');
  for (const f of ['20261224400000_supplier_page', '20261224470000_pay_credit_choice', '20261224480000_supplier_page_credit_lines']) await db.exec(R(MG + f + '.sql'));
  const all = `select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') order by 1`;
  const cons = `select conrelid::regclass::text t, conname, pg_get_constraintdef(oid) d from pg_constraint where conrelid::regclass::text ~ 'supplier|drawer' order by 1, 2`, state = async () => [await q(all), await q(cons)];
  await assert.rejects(db.exec(FILES[1].M), /20261227140000 الأول/); await db.exec('rollback');
  const befores = [];
  for (const [i, { M, L }] of FILES.entries()) {
    const before = await state(); befores.push(before);
    const rows = (await db.exec(L)).find(x => x.fields.some(f => f.name === 'chk')).rows; for (const x of rows) assert.equal(x.ok, true, x.chk + ' — ' + x.detail); assert.equal(rows.length, [18, 21][i]);
    assert.deepEqual(await state(), before, 'nothing is kept');
    await db.exec(M); await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  }
  await assert.rejects(db.exec(FILES[0].RB), /رجّع اللي بعده الأول/); await db.exec('rollback');
  for (const i of [1, 0]) { await db.exec(FILES[i].RB); assert.deepEqual(await state(), befores[i], 'rollback: byte for byte'); await assert.rejects(db.exec(FILES[i].RB), /مش متطبق/); await db.exec('rollback'); }

  // the payment window: an invoice of 300 with an old payment of 100 nobody linked offers 200; one wholly covered is not offered, and its red notice with the link stays
  const w = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', url: 'https://example.test/' }).window, d = w.document;
  const inv = (id, open, can_pay) => ({ id, reference: id, invoice_date: '2026-12-01', total: open, returns: 0, paid: 0, reserved: 0, open, can_pay });
  const ctx = { suppliers: [{ id: 's', name: 'مورد تجربة', balance: 350 }], invoices: [inv('A-1', 100, 0), inv('A-2', 300, 200), { ...inv('u', 150, 150), kind: 'charge', reference: 'شراء عاجل تجربة' }],
    unlinked: [{ kind: 'event', id: 'o', amount: 200, at: '2026-12-02T10:00:00Z', label: 'سداد قديم' }, { kind: 'event', id: 'o1', amount: 100, at: '2026-12-03T10:00:00Z', label: 'سداد قديم 2' }], open_total: 350, held: 0, requests: [], can_create: true, can_review: false, notices: [] };
  w.SSMPDDb = { client: { rpc: async () => ({ data: ctx }) } }; w.SSMPDFinanceControls = { panel: () => '', act: () => false }; w.eval(R('assets/js/money-format.js')); w.eval(R('assets/js/finance/finance-supplier-pay.js'));
  w.SSMPDSupplierPay.openPay({ supplier_id: 's' }); await new Promise(r => setTimeout(r, 60));
  const picks = [...d.querySelectorAll('[data-pick]')].map(p => [p.getAttribute('data-pick'), Number(p.querySelector('[data-amt]').getAttribute('data-max'))]);
  assert.deepEqual(picks, [['A-2', 200], ['u', 150]], 'what may be paid'); assert.match(d.querySelector('[data-pick="u"]').textContent, /شراء عاجل تجربة/);
  assert.ok(d.querySelector('[data-flag="A-1"] [data-link]'), 'the notice «غالبًا اتسددت» and its link button stay'); assert.ok(d.querySelector('[data-paid-alert]'), 'the red alert stays');
  console.log('PASS supplier-one-list-sql: both live files, order, twice refused, exact rollbacks, the payment window'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
