// ci:fast
// The approval window (today-review-details.js + today-review-inbox.js dialog, SQL 20261224150000): a payment from the MAIN treasury shows that treasury open
// and what can be spent now — the red «الوردية مقفولة» sentence only when the request's own shift is really closed; the same for a salary advance and an
// expense; a supplier payment above the supplier's balance says so FIRST, with numbers, and «اعتماد» is disabled with the reason next to it («رفض» still
// works). Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs');
const src = f => fs.readFileSync(path.join(__dirname, '..', 'assets/js/today', f), 'utf8'), details = src('today-review-details.js'), inbox = src('today-review-inbox.js');
const AT = '2026-12-20T10:00:00Z', tick = ms => new Promise(r => setTimeout(r, ms || 20));
const act = (id, amount, o) => Object.assign({ id, kind: 'supplier_payment', supplier_id: 'sup1', amount, method: 'cash', shift_id: 'main1', reference: 'T-' + id, note: 'x', created_at: AT, payload: {} }, o || {});
const ACTS = [act('s1', 400), act('s2', 900), act('s3', 100, { supplier_id: 'sup0' }), act('s4', 200, { kind: 'supplier_refund' }), act('s5', 100, { shift_id: 'gone' }), act('s6', 300, { shift_id: 'desk1' }), act('s7', 600), act('s8', 250, { method: 'outside', shift_id: null })];
const snap = { supplier_actions: ACTS, suppliers: [{ id: 'sup1', name: 'مورد تجربة', balance: 1000 }, { id: 'sup0', name: 'مورد صفر', balance: 0 }],
  business_requests: [{ id: 'b1', kind: 'advance', subject: 'T-7', amount: 100, payload: { employee_name: 'موظف تجربة', method: 'cash', shift_id: 'main1' } }], employment_contracts: [], employee_balances: [],
  requests: [{ id: 'e1', kind: 'general_expense', amount: 100, payload: { method: 'cash', shift_id: 'main1' } }, { id: 'e2', kind: 'fund', amount: 5000, shift_id: 'main1', payload: {} }] };
const MAIN = { id: 'main1', register: 'الخزينة الرئيسية', cashier: 'أمين تجربة', opened_at: AT, available: 750, book: 1050, counted_at: AT };
const data = o => Object.assign({ visible: true, can_review: true, treasury: null, shifts: [], handovers: [], counts: { total: 1 }, main_shifts: [MAIN], open_shifts: [{ id: 'desk1', register: 'درج', cashier: 'موظف استقبال', expected: 1200 }],
  requests: ACTS.map(a => ({ source: 'supplier', id: a.id, kind: a.kind, amount: a.amount, by: 'طالب', at: AT, mine: false })).concat([{ source: 'business', id: 'b1', kind: 'advance', amount: 100, by: 'طالب', at: AT, mine: false },
    { source: 'fin_request', id: 'e1', kind: 'general_expense', amount: 100, by: 'طالب', at: AT, mine: false }, { source: 'fin_request', id: 'e2', kind: 'fund', amount: 5000, by: 'طالب', at: AT, mine: false }]) }, o || {});
async function boot(role, o) {
  const w = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">x</button></div><div data-journey-root><div class="journey-top"><div class="journey-top-row"><span class="journey-top-gap"></span></div></div></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' }).window, calls = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role } }; w.SSMPDRoles = { rolesOf: a => [a.role] }; w.SSMPDToast = { show() {}, error() {} };
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); return Promise.resolve({ data: n === 'clinic_review_inbox' ? data(o) : n === 'clinic_finance_snapshot' ? snap : n === 'clinic_finance_supplier_outside' ? { payer_name: 'شريك تجربة', paid_on: '2026-12-19', by: 'محاسب تجربة', proof: 'suppliers/x/y/a.jpg', debts: [{ kind: 'invoice', label: '77', amount: 250 }], twins: [{ what: 'سداد للمورد نفسه بالمبلغ نفسه', day: '2026-12-18', ref: 'T-1' }] } : { ok: true }, error: null }); } } };
  w.eval(details); w.eval(inbox); await tick(50);
  return async (id, approve) => { w.document.querySelectorAll('.tri-modal').forEach(x => x.remove()); w.SSMPDReviewInbox.dialog(w.SSMPDReviewInbox.find(id), approve !== false);
    for (let i = 0; i < 40 && w.document.querySelector('[data-rvd][aria-busy]'); i++) await tick(10); await tick();
    const m = w.document.querySelector('.tri-modal'); return { m, w, calls, ok: m.querySelector('[type=submit]'), q: s => m.querySelector(s), text: (m.querySelector('[data-rvd]').textContent || '').replace(/\u00a0/g, ' '),
      send: async () => { const f = m.querySelector('form'); f.elements.note.value = 'راجعت'; f.dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(40); } }; };
}
(async () => {
  for (const role of ['financial_manager', 'super_admin']) {
    const open = await boot(role);
    // main treasury open, enough
    let t = await open('supplier:s1');
    assert(!t.q('[data-rvd-cash="closed"]'), 'main treasury shift open → no red alert'); assert(!/ارفض الطلب/.test(t.text), 'no advice to reject');
    assert(t.q('[data-rvd-main="open"]').textContent.includes('مفتوحة · مع أمين تجربة')); assert(/750/.test(t.q('[data-rvd-cash-now]').textContent), 'what can be spent now'); assert(/1,050/.test(t.q('[data-rvd-cash-book]').textContent), 'and the book balance when it is higher');
    assert(/مش محسوب فيه الفلوس اللي اتبعتت ولسه ما اتستلمتش، ولا اللي طلع ناقص في آخر جرد/.test(t.text), 'and why it is less than the book'); assert(/350/.test(t.q('[data-rvd-cash="ok"]').textContent)); assert(!t.ok.disabled && !t.q('[data-tri-block]') && !t.q('[data-rvd-supplier-short]'));
    await t.send(); assert(t.calls.some(c => c[0] === 'clinic_finance_supplier_command'), 'approve still calls the same RPC');
    // main treasury open, not enough, measured on what is available and not on the book
    t = await open('supplier:s2'); assert(/ناقص 150/.test(t.q('[data-rvd-cash="short"]').textContent)); assert(!t.ok.disabled, 'the supplier is covered: cash alone does not stop the button');
    // paid by a partner from outside the safe (20270103303000): who, when, the photo, what looks like the same money; no word about the safe's cash
    t = await open('supplier:s8'); assert(/شريك تجربة[\s\S]*19\/12\/2026[\s\S]*محاسب تجربة[\s\S]*فاتورة 77/.test(t.text)); assert(/يوجد تسجيل مشابه: سداد للمورد نفسه/.test(t.text)); assert(t.q('[data-rvd-proof]')); assert(!t.q('[data-rvd-main]') && !t.q('[data-rvd-cash]') && !t.ok.disabled);
    // the shift is really closed
    t = await open('supplier:s5'); assert(t.q('[data-rvd-cash="closed"]'), 'closed → the alert stays');
    // a reception drawer as before
    t = await open('supplier:s6'); assert(t.q('[data-rvd-cash="ok"]') && /1,200/.test(t.q('[data-rvd-cash-now]').textContent)); assert(!t.q('[data-rvd-main]'));
    // the supplier's balance does not cover it: first, with numbers, and the button stops
    t = await open('supplier:s3'); const first = t.q('[data-rvd] > section'); assert(first.hasAttribute('data-rvd-supplier-short'), 'the first thing in the window');
    assert(/عندنا 0.*والمطلوب 100.*ناقص 100/.test(first.textContent), 'balance, requested, missing: ' + first.textContent); assert(t.ok.disabled, '«اعتماد» disabled');
    assert.equal(t.ok.nextElementSibling, t.q('[data-tri-block]'), 'the reason next to it'); assert(/ناقص 100/.test(t.q('[data-tri-block]').textContent)); assert.equal(t.ok.getAttribute('aria-describedby'), t.q('[data-tri-block]').id);
    const n = t.calls.length; await t.send(); assert.equal(t.calls.length, n, 'Enter does not send it either');
    t = await open('supplier:s3', false); assert(t.q('[data-rvd-supplier-short]') && !t.ok.disabled, '«رفض» works'); await t.send(); assert(t.calls.slice(n).some(c => c[0] === 'clinic_finance_supplier_command'));
    // money that comes in is not compared; the other requests that use the same helper
    t = await open('supplier:s4'); assert(t.q('[data-rvd-main="open"]') && !t.q('[data-rvd-cash="short"]') && !t.q('[data-rvd-cash="ok"]') && !t.ok.disabled, 'رد مورد');
    t = await open('fin_request:e2'); assert(t.q('[data-rvd-main="open"]') && !t.q('[data-rvd-cash="short"]'), 'تغذية الخزينة');
    for (const id of ['business:b1', 'fin_request:e1']) { t = await open(id); assert(!t.q('[data-rvd-cash="closed"]') && t.q('[data-rvd-cash="ok"]'), id); }
    assert(!/[٠-٩]/.test(t.text));
    // two pending payments of one supplier (400 + 600 of 1,000 are both covered; after one is approved the other is checked on what is left)
    snap.suppliers[0].balance = 600; const again = await boot(role); t = await again('supplier:s7'); assert(!t.ok.disabled); snap.suppliers[0].balance = 200;
    t = await (await boot(role))('supplier:s1'); assert(t.ok.disabled && /عندنا 200.*والمطلوب 400.*ناقص 200/.test(t.q('[data-rvd-supplier-short]').textContent)); snap.suppliers[0].balance = 1000;
    // open, but this account may not read the figure; closed main; and an inbox from before the migration
    t = await (await boot(role, { main_shifts: [{ id: 'main1' }] }))('supplier:s1'); assert(!t.q('[data-rvd-cash="closed"]') && !t.q('[data-rvd-cash-now]') && /مش ظاهر هنا/.test(t.text));
    t = await (await boot(role, { main_shifts: [], treasury: { register: 'x', shift: { id: 'main1' } } }))('supplier:s1'); assert(t.q('[data-rvd-cash="closed"]'), 'main treasury closed → alert');
    const tre = { configured: true, register: 'الخزينة الرئيسية', balance: 1050, shift: { id: 'main1', custodian: 'أمين تجربة' } };
    t = await (await boot(role, { main_shifts: undefined, treasury: tre }))('supplier:s1'); assert(!t.q('[data-rvd-cash="closed"]') && /1,050/.test(t.q('[data-rvd-cash-book]').textContent), 'old server: no false alert');
    t = await (await boot(role, { main_shifts: undefined, treasury: tre }))('supplier:s5'); assert(t.q('[data-rvd-cash="closed"]'));
    console.log('PASS ' + role);
  }
  console.log('PASS supplier-pay-review-window-dom'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
