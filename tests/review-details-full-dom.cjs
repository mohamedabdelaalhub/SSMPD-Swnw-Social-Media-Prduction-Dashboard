// ci:fast
// «زرار تفاصيل ما بيفتحش حاجة» (owner 2026-12-12, the three «الزيارة اتسجلت غلط» requests of visit 498). «تفاصيل» on a reception request —
// in «طلبات مستنية موافقتك» (approvals-banner.js) and in the inbox (today-review-inbox.js) — now opens the SAME full details as the «اعتماد /
// رفض» window (today-review-details.js fullSlot): the patient + visit, every service with its price AND its doctor, the invoice and what
// was paid, the request's own details — plus the existing «اللي هيحصل» sentence. Pressing «تفاصيل» again closes it; ✕ closes the window.
// Read-only: clinic_review_inbox + clinic_reception_snapshot only. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs');
const root = path.join(__dirname, '..'), read = (f) => fs.readFileSync(path.join(root, f), 'utf8');
const details = read('assets/js/today/today-review-details.js'), inbox = read('assets/js/today/today-review-inbox.js'), banner = read('assets/js/approvals-banner.js');
const WS = '11111111-1111-4111-8111-111111111111', AT = new Date().toISOString();
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 30));
const reqs = ['rq1', 'rq2'].map((id, i) => ({ source: 'rx_request', id, kind: 'service_void', amount: [300, 500][i], workspace_id: WS, patient: 'مريض تجريبي', visit_no: 498, service: ['أشعة أسنان', 'خلع'][i], by: 'موظفة تجريبية', reason: 'الزيارة اتسجلت غلط', at: AT, mine: false, rpc: 'clinic_reception_command' }));
const data = { visible: true, can_review: true, treasury: null, shifts: [], handovers: [], counts: { total: 2 }, open_shifts: [], requests: reqs };
const snap = { patients: [{ id: 'pt', file_no: '1', name: 'مريض تجريبي' }], providers: [{ id: 'pd', name: 'د. أسنان تجريبي' }, { id: 'pr', name: 'د. أشعة تجريبي' }],
  visits: [{ id: 'v1', visit_no: 498, patient_id: 'pt', opened_at: AT }],
  orders: [{ id: 'o1', visit_id: 'v1', provider_id: 'pr', status: 'completed', price: 300, quantity: 1, snapshot: { name: 'أشعة أسنان' } }, { id: 'o2', visit_id: 'v1', provider_id: 'pd', status: 'completed', price: 500, quantity: 1, snapshot: { name: 'خلع' } }],
  invoices: [{ id: 'i1', visit_id: 'v1', order_id: 'o1', amount: 300, due: 0, invoice_no: 11 }, { id: 'i2', visit_id: 'v1', order_id: 'o2', amount: 500, due: 0, invoice_no: 12 }],
  requests: [{ id: 'rq1', kind: 'service_void', subject_id: 'i1', payload: { reason: 'الزيارة اتسجلت غلط' } }, { id: 'rq2', kind: 'service_void', subject_id: 'i2', payload: { reason: 'الزيارة اتسجلت غلط' } }], payments: [], allocations: [] };
(async () => {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">الاستقبال</button></div><div data-journey-root><div class="journey-top"><div class="journey-top-row"><span class="journey-top-gap"></span></div></div><div class="journey-layout"></div></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, d = w.document, calls = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'financial_manager' } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show: () => {}, error: () => {} };
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a && a.p_action]); const ok = (v) => Promise.resolve({ data: v, error: null });
    if (n === 'clinic_review_inbox') return ok(data); if (n === 'clinic_reception_snapshot') return ok(snap); return ok({ ok: true }); } } };
  w.eval(details); w.eval(inbox); w.eval(banner); await tick(80); w.SSMPDApprovalsBanner.tick(); await tick(60);
  d.querySelector('[data-apb-open]').click(); await tick(60);
  const m = d.querySelector('[data-apb-modal]'); assert(m, 'the approvals window opens');
  assert(!m.querySelector('[data-rvf-for]'), 'closed until «تفاصيل» is pressed');
  const btn = m.querySelector('[data-tri-details]'); assert.equal(btn.textContent, 'تفاصيل'); btn.click(); await tick(20);
  let slot; for (let i = 0; i < 60; i++) { slot = m.querySelector('[data-rvf-for="rx_request:rq1"]'); if (slot && slot.querySelector('[data-rvd-services]')) break; await tick(15); }
  assert(slot, '«تفاصيل» opens the full details under the card');
  assert(m.querySelector('.tri-details'), 'the «اللي هيحصل» sentence is still there');
  const t = slot.textContent;
  for (const s of ['مريض تجريبي', 'زيارة 498', 'أشعة أسنان', 'د. أشعة تجريبي', 'خلع', 'د. أسنان تجريبي', 'RX-11']) assert(t.includes(s), 'shows ' + s);
  assert(slot.querySelector('[data-rvd-doctor-name]'), 'each service names its doctor');
  assert(!/[٠-٩]/.test(t), 'English digits');
  m.querySelector('[data-tri-details]').click(); await tick(20); assert(!m.querySelector('[data-rvf-for="rx_request:rq1"]'), 'pressing «تفاصيل» again closes it');
  assert.deepEqual([...new Set(calls.map((c) => c[0]))].sort(), ['clinic_reception_snapshot', 'clinic_review_inbox'], 'read-only: no command / decision sent');
  const x = m.querySelector('[data-apb-x], .apb-x, [aria-label="قفل"]'); assert(x, '✕ exists'); x.click(); await tick(20); assert(!d.querySelector('[data-apb-modal]:not([hidden])') || d.querySelector('[data-apb-modal]').hidden, '✕ closes the window');
  console.log('PASS «تفاصيل» on a reception request shows the full case (patient, visit, services + price + doctor, invoice), toggles, read-only, ✕ closes (approvals window)');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
