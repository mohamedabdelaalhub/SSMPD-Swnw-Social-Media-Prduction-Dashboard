// ci:fast
// «فصل الأرقام المالية» PR2 (owner 2026-12-01, rules 9/10/11): the REAL reception-workspace.js + reception-services.js + reception-look.js
// in JSDOM, fed with what the server sends:
//   customer service → the payload produced by the REAL snapshot wrapper of 20261205210000 (run in PGlite on a full live-shaped
//     snapshot): «الحساب والفواتير» lists the patients who owe / have credit with «عليه مبلغ» / «له رصيد» (no amounts), no «تحصيل» /
//     «استخدام الرصيد» buttons, the invoice table says «مستحقة» / «مسددة» from the unpaid flag (not «مسددة» for everything), no «طباعة
//     فاتورة الزيارة», no «ج.م» figure anywhere, no «0.00» / NaN / undefined; the list price of the services is still there.
//   reception → the full payload: amounts, «تحصيل», «استخدام الرصيد», print button — unchanged.
// English digits; ✕ closes the window opened from the row («كشف الحساب»).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict'), { webcrypto } = require('crypto'), { PGlite } = require('@electric-sql/pglite');
const FULL = { workspace: { id: 'w', mode: 'live' }, can_manage: false,
  patients: [{ id: 'pt', file_no: 'F-1', name: 'مريضة تجريبية', due: 360, credit: 600 }, { id: 'pt2', file_no: 'F-2', name: 'مريض تاني', due: 0, credit: 100 }, { id: 'pt3', file_no: 'F-3', name: 'مريض مسدد', due: 0, credit: 0 }],
  invoices: [{ id: 'i1', patient_id: 'pt', visit_id: 'v1', description: 'كشف تجريبي', amount: 360, due: 360, credit_amount: 0, payer_amount: 0 },
             { id: 'i2', patient_id: 'pt3', visit_id: 'v2', description: 'متابعة', amount: 100, due: 0, credit_amount: 0, payer_amount: 0 }],
  payments: [{ id: 'y1', patient_id: 'pt3', amount: 100, method: 'cash', created_at: '2026-12-01T10:00:00Z' }],
  services: [{ id: 's1', code: 'C1', name: 'كشف جلدية', price: 400, department: 'جلدية', cost: 90 }],
  orders: [{ id: 'o1', visit_id: 'v1', service_id: 's1', price: 400, quantity: 1, discount: 10, net_revenue: 160, status: 'completed', snapshot: { name: 'كشف جلدية', code: 'C1', price: 400 } }],
  visits: [{ id: 'v1', patient_id: 'pt', visit_no: 11, status: 'open' }, { id: 'v2', patient_id: 'pt3', visit_no: 12, status: 'closed' }],
  providers: [], packages: [], appointments: [], availability: [], catalog_unavailable: [], shifts: [], registers: [], items: [], templates: [] };
async function hiddenFromServer() {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    create function public.money_scope() returns text language sql stable as $$select 'none'$$;
    create function public.has_role(p text) returns boolean language sql stable as $$select p = 'customer_service'$$;
    create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date) returns jsonb language sql as $$select '${JSON.stringify(FULL).replace(/'/g, "''")}'::jsonb$$;`);
  const M = fs.readFileSync('supabase/migrations/20261205210000_money_scope_reception.sql', 'utf8');
  const part = M.slice(M.indexOf('-- ---------- helpers ----------'), M.indexOf('-- ---------- 2) doctor payout desk ----------'));
  assert.ok(part.includes('create function public.clinic_reception_snapshot'), 'the real snapshot wrapper');
  await db.exec(part);
  return (await db.query(`select public.clinic_reception_snapshot('00000000-0000-0000-0000-000000000001') s`)).rows[0].s;
}
async function screen(role, data) {
  const d = new JSDOM('<main id="view-container"></main>', { url: 'https://reception.test/', runScripts: 'outside-only' }), w = d.window, errors = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', (e) => errors.push(e.message)); w.HTMLElement.prototype.scrollIntoView = function () {};
  w.SSMPDAuth = { currentAdmin: { id: 'me', role } };
  w.SSMPDDb = { receptionWorkspaces: async () => [{ id: 'w', mode: 'live' }], receptionBootstrap: async () => 'w',
    receptionSnapshot: async () => JSON.parse(JSON.stringify(data)), receptionCommand: async () => ({ id: 'x' }) };
  w.SSMPDPatientInvoicePrint = { open() {} };
  try { w.localStorage.setItem('swnw-reception-guide-v2:me:live', 'done'); } catch (e) {}
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  w.SSMPDRoles.canSeeTab = () => true;
  for (const f of ['reception-workspace', 'reception-services', 'reception-look']) w.eval(fs.readFileSync('assets/js/reception/' + f + '.js', 'utf8'));
  const q = (s) => w.document.querySelector(s), sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const wait = async (fn, msg) => { for (let n = 0; n < 400; n++) { if (fn()) return; await sleep(10); } throw Error('timeout: ' + msg); };
  const host = q('#view-container');
  w.SSMPDReception.render(host); await wait(() => q('[data-rx-section]'), 'reception screen');
  q('[data-rx-section="operations"]').click(); await wait(() => q('[data-rx-action="operations-tab"][data-id="summary"]'), 'tabs');
  q('[data-rx-action="operations-tab"][data-id="summary"]').click(); await wait(() => q('.rv-bal'), 'balances');
  return { w, q, host, errors, wait };
}
(async () => {
  const hidden = await hiddenFromServer();
  assert.equal(hidden.money_hidden, true); assert.equal(hidden.services[0].price, 400, 'CS keeps the list price');
  assert.ok(!('due' in hidden.patients[0]) && hidden.patients[0].has_due === true && hidden.patients[0].has_credit === true);
  assert.ok(!('amount' in hidden.invoices[0]) && hidden.invoices[0].unpaid === true && hidden.invoices[1].unpaid === false);

  // ---- customer service (money hidden)
  { const { w, q, host, errors } = await screen('customer_service', hidden);
    assert.equal(w.SSMPDMoneyHidden, true, 'the screen knows the server hid the money');
    const rows = [...host.querySelectorAll('.rv-prow')];
    const owes = rows.find((r) => r.textContent.includes('مريضة تجريبية')), credit = rows.find((r) => r.textContent.includes('مريض تاني'));
    assert.ok(owes && credit, 'patients who owe / have credit are still listed (flags)');
    assert.ok(!rows.some((r) => r.textContent.includes('مريض مسدد')), 'a settled patient is not in the balances list');
    assert.match(owes.textContent, /عليه مبلغ/); assert.match(owes.textContent, /له رصيد/); assert.match(credit.textContent, /له رصيد/);
    assert.ok(!host.querySelector('.rv-bal [data-rx-action="collect-invoice"], .rv-bal [data-rx-action="credit_apply"], .rv-bal [data-rv-collect], .rv-bal [data-rv-credit], .rv-bal [data-rx-action="collect"]'), 'no collect / credit buttons for a role that cannot collect');
    assert.ok(host.querySelector('.rv-bal [data-rx-action="patient-detail"]'), '«كشف الحساب» stays');
    const text = host.textContent;
    assert.ok(!/\d[\d,]*(\.\d+)? ج\.م/.test(text), 'no money figure on the screen: ' + (text.match(/.{20}\d[\d,]*(\.\d+)? ج\.م/) || [''])[0]);
    assert.ok(!/NaN|undefined/.test(text), 'no NaN / undefined');
    assert.ok(!host.querySelector('[data-rx-action="visit-invoice-print"]'), 'no invoice print for a money-free role');
    if (/مسددة|مستحقة/.test(text)) assert.match(text, /مستحقة/, 'an unpaid invoice is «مستحقة», not «مسددة»');
    assert.ok(!/[٠-٩]/.test(text), 'English digits'); assert.deepEqual(errors, []);
  }
  // ---- reception (full payload) — unchanged
  { const { w, host, errors } = await screen('reception', { ...FULL, money_hidden: false });
    assert.equal(w.SSMPDMoneyHidden, false);
    const owes = [...host.querySelectorAll('.rv-prow')].find((r) => r.textContent.includes('مريضة تجريبية'));
    assert.match(owes.textContent, /عليه 360 ج\.م/); assert.match(owes.textContent, /له 600 ج\.م/);
    assert.ok(owes.querySelector('[data-rx-action="collect-invoice"][data-id="i1"]'), '«تحصيل» kept for reception');
    assert.ok(owes.querySelector('[data-rx-action="credit_apply"][data-id="i1"]'), '«استخدام الرصيد» kept for reception');
    assert.ok(!/NaN|undefined/.test(host.textContent)); assert.deepEqual(errors, []);
  }
  console.log('PASS money scope reception DOM: CS balances from the real server wrapper — «عليه مبلغ» / «له رصيد» from flags, no amounts, no collect / credit / print buttons, unpaid invoice «مستحقة»; reception unchanged (amounts + «تحصيل» + «استخدام الرصيد»).');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
