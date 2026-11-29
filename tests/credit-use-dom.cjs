// Owner 2026-11-29 (Hagar: owes 360, has 600 credit, and the receptionist found NO way to pay from the credit):
//  a) top search «استخدام رصيد المريض» opens the «استخدام رصيد سابق للمريض» form itself, even when the live screen loads slowly and the
//     user was inside another section (it used to land on «تشغيل اليوم»);
//  b) «الحساب والفواتير»: a patient who owes AND has credit shows «استخدام الرصيد» next to «تحصيل»;
//  c) «تسجيل تحصيل» for that invoice shows «ادفع من رصيده (360)» → the credit form for that invoice, amount = min(credit, due).
// Real reception-workspace.js + reception-services.js + reception-look.js + search-destinations.js, role RECEPTION, LIVE workspace.
// Every window has its ✕; the saved command is the existing credit_apply. Sample data only.
const { JSDOM } = require('jsdom'), fs = require('fs'), assert = require('node:assert/strict'), { webcrypto } = require('crypto');
(async () => {
  const d = new JSDOM('<main id="view-container"></main>', { url: 'https://reception.test/', runScripts: 'outside-only' }), w = d.window, errors = [], cmds = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', e => errors.push(e.message)); w.HTMLElement.prototype.scrollIntoView = function () {};
  w.SSMPDAuth = { currentAdmin: { id: 'me', role: 'reception' } };
  const data = { workspace: { id: 'w', mode: 'live' }, patients: [{ id: 'pt', file_no: 'F-1', name: 'مريضة تجريبية', due: 360, credit: 600 }, { id: 'pt2', file_no: 'F-2', name: 'مريض تاني', due: 0, credit: 100 }],
    invoices: [{ id: 'i1', patient_id: 'pt', description: 'كشف تجريبي', amount: 360, due: 360 }], services: [], providers: [], visits: [], orders: [], packages: [], appointments: [], availability: [], catalog_unavailable: [], shifts: [], registers: [], can_manage: false };
  let delay = 0;
  w.SSMPDDb = { receptionWorkspaces: async () => [{ id: 'w', mode: 'live' }], receptionBootstrap: async () => 'w',
    receptionSnapshot: async () => { if (delay) await new Promise(r => setTimeout(r, delay)); return JSON.parse(JSON.stringify(data)); },
    receptionCommand: async (ws, a, p) => { cmds.push([a, p]); return { id: 'x' }; } };
  try { w.localStorage.setItem('swnw-reception-guide-v2:me:live', 'done'); } catch (e) {}
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  w.SSMPDRoles.canSeeTab = () => true;
  for (const f of ['reception-workspace', 'reception-services', 'reception-look', 'search-destinations']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const q = s => w.document.querySelector(s), sleep = ms => new Promise(r => setTimeout(r, ms));
  const wait = async (fn, msg) => { for (let n = 0; n < 400; n++) { if (fn()) return; await sleep(10); } throw Error('timeout: ' + msg); };
  const host = q('#view-container');
  w.SSMPDReception.render(host); await wait(() => q('[data-rx-section]'), 'reception screen');
  const toSummary = async () => {
    if (!q('[data-rx-section="operations"]')) { q('[data-rx-action="back"]').click(); await wait(() => q('[data-rx-section="operations"]'), 'sections'); }
    q('[data-rx-section="operations"]').click(); await wait(() => q('[data-rx-action="operations-tab"][data-id="summary"]'), 'tabs');
    q('[data-rx-action="operations-tab"][data-id="summary"]').click(); await wait(() => q('.rv-bal'), 'balances');
  };
  const closeModal = () => { const m = q('.rx-modal'); assert.ok(m && m.querySelector('.modal-close'), 'window has ✕'); m.querySelector('.modal-close').click(); assert.ok(!q('.rx-modal'), '✕ closes'); };
  const creditForm = () => { const m = q('.rx-modal'); assert.equal(m.querySelector('#rx-title').textContent, 'استخدام رصيد سابق للمريض'); return m.querySelector('form'); };

  // ---- b) the patient row: owes 360 + credit 600 → «تحصيل» AND «استخدام الرصيد»
  await toSummary();
  const row = [...host.querySelectorAll('.rv-prow')].find(r => r.textContent.includes('مريضة تجريبية'));
  assert.ok(row.querySelector('[data-rx-action="collect-invoice"][data-id="i1"]'), '«تحصيل» kept');
  const use = row.querySelector('[data-rx-action="credit_apply"][data-id="i1"]'); assert.ok(use && use.textContent === 'استخدام الرصيد', '«استخدام الرصيد» next to «تحصيل»');
  const row2 = [...host.querySelectorAll('.rv-prow')].find(r => r.textContent.includes('مريض تاني')); assert.ok(row2.querySelector('[data-rv-credit]'), 'credit-only patient keeps its old button');
  use.click(); let f = creditForm();
  assert.equal(f.elements.invoice_id.value, 'i1', 'invoice filled in'); assert.equal(f.elements.amount.value, '360', 'amount = min(credit 600, due 360)');
  assert.match(q('[data-rx-credit-tip]').textContent, /600.*360/, 'explains credit and due');
  f.dispatchEvent(new w.Event('submit', { cancelable: true })); await wait(() => cmds.length === 1, 'credit_apply sent');
  assert.equal(cmds[0][0], 'credit_apply'); assert.equal(cmds[0][1].invoice_id, 'i1'); assert.equal(cmds[0][1].amount, '360');
  await wait(() => !q('.rx-modal'), 'modal closed after save');

  // ---- c) «تسجيل تحصيل» for the invoice → «ادفع من رصيده (360)»
  await toSummary();
  [...host.querySelectorAll('.rv-prow')].find(r => r.textContent.includes('مريضة تجريبية')).querySelector('[data-rx-action="collect-invoice"]').click();
  await wait(() => q('.rx-modal [data-rx-pay-credit]'), 'pay-from-credit button');
  assert.match(q('[data-rx-pay-credit]').textContent, /ادفع من رصيده \(360/);
  q('[data-rx-pay-credit]').click(); f = creditForm(); assert.equal(f.elements.invoice_id.value, 'i1'); assert.equal(f.elements.amount.value, '360');
  closeModal();
  // the old top button still opens the empty form
  await toSummary(); host.querySelector('.rv-top-actions [data-rx-action="credit_apply"]').click(); f = creditForm(); assert.equal(f.elements.amount.value, ''); closeModal();

  // ---- a) top search from inside another section, slow live screen (700 ms per load)
  q('[data-rx-action="back"]').click(); await wait(() => q('[data-rx-section="packages"]'), 'home'); q('[data-rx-section="packages"]').click(); await sleep(50);
  delay = 700;
  assert.ok(w.SSMPDSearchDestinations.open('rx-credit', w.SSMPDAuth.currentAdmin, ['reception_services'], () => { w.SSMPDReception.render(host); }));
  await wait(() => q('.rx-modal #rx-title'), 'search opened the credit form');
  assert.equal(q('.rx-modal #rx-title').textContent, 'استخدام رصيد سابق للمريض', 'the form itself, not «تشغيل اليوم»');
  closeModal();
  assert.ok(!/[٠-٩]/.test(w.document.body.textContent), 'English digits'); assert.deepEqual(errors, []);
  console.log('PASS credit use (reception, live): row «استخدام الرصيد» next to «تحصيل» → credit form for the invoice (360 of 600) → credit_apply; «ادفع من رصيده» in «تسجيل تحصيل»; top search opens the form even from another section on a slow screen; ✕ on every window.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
