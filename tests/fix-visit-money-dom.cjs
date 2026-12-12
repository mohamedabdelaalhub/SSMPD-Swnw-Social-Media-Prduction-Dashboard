// «غلط في الفلوس؟» (owner approved 2026-11-29, mockup fix-visit-money-options @ afcfcba7) — real today-operations.js + fix-visit.js +
// fix-visit-money.js + reception-drawer.js + quick-actions-fab.js on a jsdom board, role RECEPTION, LIVE workspace (not the sandbox).
// Every button is clicked (rule 9) and every window has ✕ and «→ رجوع» (rule 10):
//   «⚡ إجراءات سريعة» (fixed button) → the same sheet, titled «إجراءات سريعة», with «في غلط في زيارة أو حساب مريض»
//   panel → «غلط في الفلوس؟» with 3 choices → 1) receipt_amount_fix request · 1b) «لأ، السعر الصح» jumps to 2 · 2) credit_note + refund_now
//   · 2b) another service → service_void · 3) refund (credit) · 3b) no credit → explanation + jump · old panel buttons still there (rule 11)
//   · the section is hidden when the server refuses the context (no collect right) or the visit has no receipt.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict'), { webcrypto } = require('node:crypto');
const tick = (n = 20) => new Promise(r => setTimeout(r, n));
async function until(fn, msg) { for (let i = 0; i < 300; i++) { if (fn()) return; await tick(10); } throw new Error('timeout: ' + msg); }
const WS = 'ws-live-1', RSH = 'shift-rx-1';
function ctxFor(over) {
  return Object.assign({ appointment_id: '3', visit_id: 'v3', patient_id: 'p3', credit: 0, my_shift_id: RSH, my_shift_can_pay: true,
    invoices: [{ id: 'i1', description: 'كشف استشاري', amount: 600, payer_amount: 0, credited: 0, due: 0, paid: 600, pending: false }],
    receipts: [{ id: 'pay1', receipt_no: 'RC-2026-000901', method: 'cash', amount: 600, credit_amount: 0, created_at: new Date().toISOString(), package: false, shift_open: true, refunded: 0, pending: null, on_visit: 600 }] }, over || {});
}
async function setup(role, ctxOverride, ctxError) {
  const later = new Date(Date.now() + 60 * 60000).toISOString();
  const ap = (id, name, q, extra) => Object.assign({ id, patient_id: 'p' + id, patient_name: name, file_no: 'F' + id, phone: '0100' + id, provider_id: 'd1', provider_name: 'د. تجربة', service_name: 'كشف', starts_at: later, queue_status: q, priority: 0, wait_minutes: 0, can_view_finance: true, patient_due: 0, patient_paid: 0, due_invoices: [] }, extra || {});
  const model = { day: new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()), settings: { max_wait_minutes: 20 }, doctor_sessions: [], help_requests: [], events: [], outbox: [],
    appointments: [ap('1', 'منى أحمد', 'called', { visit_id: 'v1' }), ap('3', 'سارة علي', 'completed', { visit_id: 'v3', patient_paid: 600 })] };
  const dom = new JSDOM('<main id="host"></main>', { url: 'https://board.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, errors = [], calls = [], toasts = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', e => errors.push(e.message)); w.SSMPDToast = { show: m => toasts.push(m) };
  w.SSMPDAuth = { currentAdmin: { id: 'u1', role } }; w.SSMPDRoles = { rolesOf: () => [role], hasRole: (a, r) => r === role, hasAnyRole: (a, l) => l.includes(role), canSeeTab: () => true };
  let ctx = ctxFor(ctxOverride);
  w.SSMPDDb = { client: { rpc: async (name, args) => {
    calls.push([name, JSON.parse(JSON.stringify(args || {}))]);
    if (name === 'clinic_reception_journey_hub_snapshot') return { data: JSON.parse(JSON.stringify(model)), error: null };
    if (name === 'clinic_reception_receipt_fix_context') return ctxError ? { data: null, error: { message: ctxError } } : { data: JSON.parse(JSON.stringify(ctx)), error: null };
    if (name === 'clinic_reception_command') return { data: { id: 'req-' + calls.length }, error: null };
    return { data: null, error: null };
  } } };
  w.SSMPDReceptionLook = { _state: {} }; w.SSMPDReceptionModules = { sections: () => [], panel: () => '', act: () => true, bookingFields: () => '', bookingWire: () => {} };
  w.eval(fs.readFileSync('assets/js/reception/reception-booking-discount.js', 'utf8'));
  for (const f of ['today/today-operations', 'reception/fix-visit', 'finance/fix-visit-money', 'reception/reception-drawer', 'quick-actions-fab']) w.eval(fs.readFileSync('assets/js/' + f + '.js', 'utf8'));
  const host = w.document.querySelector('#host'), rctx = { host, workspace: WS, sandbox: false, data: { appointments: [], services: [], visits: [], orders: [] }, modal: () => null, field: () => '', select: () => '' };
  host.innerHTML = w.SSMPDReceptionModules.panel('journey', rctx); for (let n = 0; n < 200 && !host.querySelector('.journey-board'); n++) await tick(10);
  return { w, d: w.document, errors, calls, toasts, setCtx: c => { ctx = ctxFor(c); } };
}
const req = t => t.calls.filter(c => c[0] === 'clinic_reception_command').map(c => c[1]);
function set(t, el, v) { el.value = v; el.dispatchEvent(new t.w.Event('input', { bubbles: true })); el.dispatchEvent(new t.w.Event('change', { bubbles: true })); }
async function openPanel(t) {
  assert.equal(await t.w.SSMPDFixVisit.open(), true);
  t.d.querySelector('[data-fv-pick="3"]').click();
  await until(() => t.d.querySelector('[data-fvm]') || t.d.querySelector('[data-fv-money]')?.hidden === true && t.calls.some(c => c[0] === 'clinic_reception_receipt_fix_context'), 'money section');
  await tick(30);
}
const win = t => t.d.querySelector('[data-fvm-win]');
function closesBy(t, sel) { const W = win(t); assert.ok(W, 'window open'); W.querySelector(sel).click(); assert.ok(!win(t), 'closed by ' + sel); }

(async () => {
  const t = await setup('reception'), d = t.d;
  // ---- the fixed «⚡ إجراءات سريعة» button → the same sheet under its new name
  const fab = d.querySelector('[data-qa-fab]'); assert.ok(fab, 'fixed button for reception'); assert.equal(fab.textContent, '⚡ إجراءات سريعة');
  assert.ok(d.body.classList.contains('qa-has-fab'), 'page gets bottom space so nothing is hidden behind the buttons');
  fab.click(); const sheet = d.querySelector('[data-rd-want]'); assert.ok(sheet, 'sheet opens');
  assert.equal(sheet.getAttribute('aria-label'), 'إجراءات سريعة'); assert.match(sheet.querySelector('.rd-sheet-h b').textContent, /^إجراءات سريعة$/);
  assert.ok(!/عايز تعمل كذا/.test(d.body.textContent), 'old name gone from the screen');
  assert.ok(sheet.querySelector('[data-rd-go="fixvisit"]'), '«في غلط في زيارة أو حساب مريض» listed');
  sheet.querySelector('[data-rd-close]').click(); assert.ok(!d.querySelector('[data-rd-want]'), 'sheet ✕ closes');

  // ---- the panel: the money section + the OLD buttons (rule 11)
  await openPanel(t);
  const sec = d.querySelector('[data-fvm]'); assert.ok(sec, '«غلط في الفلوس؟» shown (receipt + collect right)');
  assert.deepEqual([...sec.querySelectorAll('[data-fvm-opt]')].map(b => b.getAttribute('data-fvm-opt')), ['amount', 'price', 'refund']);
  assert.ok(d.querySelector('[data-fv-back]') && d.querySelector('[data-fv-close]'), 'old panel back + ✕ still there');
  const ctxCall = t.calls.find(c => c[0] === 'clinic_reception_receipt_fix_context'); assert.deepEqual(ctxCall[1], { p_workspace: WS, p_appointment: '3' });

  // ---- 1) «المبلغ اللي اتحصّل اتكتب غلط»: ✕, رجوع, Esc, then send
  sec.querySelector('[data-fvm-opt="amount"]').click(); closesBy(t, '[data-fvm-x]');
  sec.querySelector('[data-fvm-opt="amount"]').click(); closesBy(t, '[data-fvm-back]');
  sec.querySelector('[data-fvm-opt="amount"]').click(); d.dispatchEvent(new t.w.KeyboardEvent('keydown', { key: 'Escape' })); assert.ok(!win(t), 'Esc closes');
  sec.querySelector('[data-fvm-opt="amount"]').click(); let W = win(t);
  assert.ok(W.querySelector('[data-fvm-rc="pay1"]').classList.contains('on'), 'the only receipt is chosen');
  const send = W.querySelector('[data-fvm-send]'); assert.ok(send.disabled, 'nothing to send yet');
  set(t, W.querySelector('[data-fvm-amt]'), '600'); assert.ok(send.disabled, 'same amount → no');
  set(t, W.querySelector('[data-fvm-amt]'), '360');
  assert.match(W.querySelector('[data-fvm-calc]').textContent, /360.*600.*240/, 'calc: receipt 360 instead of 600, drawer −240');
  assert.ok(!W.querySelector('[data-fvm-rest]').hidden, 'asks about the 240 left');
  send.click(); await until(() => req(t).length === 1, 'request sent');
  let p = req(t)[0]; assert.equal(p.p_workspace, WS); assert.equal(p.p_action, 'request');
  assert.equal(p.p_payload.kind, 'receipt_amount_fix'); assert.equal(p.p_payload.subject_id, 'pay1'); assert.equal(p.p_payload.amount_to, '360'); assert.equal(p.p_payload.evidence, 'RC-2026-000901');
  assert.ok(p.p_payload.reason.length >= 3 && p.p_token, 'reason + token');
  await until(() => win(t) && /مستني الموافقة/.test(win(t).textContent), 'waiting message'); assert.ok(t.toasts.includes('اتبعت للحسابات ✓'));
  win(t).querySelector('[data-fvm-done]').click(); assert.ok(!win(t));

  // ---- 1b) «لأ، السعر الصح» → jumps to «الخدمة بسعر غلط» with the price filled
  await until(() => d.querySelector('[data-fvm-opt="amount"]'), 'section re-read');
  d.querySelector('[data-fvm-opt="amount"]').click(); W = win(t); set(t, W.querySelector('[data-fvm-amt]'), '360');
  W.querySelector('[name=fvm-rest][value=price]').checked = true; W.querySelector('[data-fvm-send]').click();
  W = win(t); assert.match(W.textContent, /الخدمة أو السعر غلط/); assert.equal(W.querySelector('[data-fvm-price]').value, '360');
  assert.equal(req(t).length, 1, 'jumping sends nothing');

  // ---- 2) same service, wrong price; cash handed back → credit_note + refund_now
  assert.match(W.querySelector('[data-fvm-calc]').textContent, /240/, 'difference 240 for the patient');
  const cashRadio = W.querySelector('[name=fvm-diff][value=cash]'); assert.ok(!cashRadio.disabled, 'cash back allowed (my shift open, drawer pays)');
  cashRadio.checked = true; W.querySelector('[data-fvm-send]').click(); await until(() => req(t).length === 2, 'credit note sent');
  p = req(t)[1].p_payload; assert.equal(p.kind, 'credit_note'); assert.equal(p.subject_id, 'i1'); assert.equal(p.amount, '240');
  assert.deepEqual(p.refund_now, { amount: '240', shift_id: RSH, reference: 'كاش من الدرج' });
  await until(() => /مستني الموافقة/.test(win(t).textContent), 'waiting'); win(t).querySelector('[data-fvm-x]').click();
  // price higher → no send, tells to collect
  await until(() => d.querySelector('[data-fvm-opt="price"]'), 'section'); d.querySelector('[data-fvm-opt="price"]').click(); W = win(t);
  set(t, W.querySelector('[data-fvm-price]'), '700'); assert.ok(W.querySelector('[data-fvm-send]').disabled); assert.match(W.querySelector('[data-fvm-calc]').textContent, /أغلى/);
  // ---- 2b) another service → service_void
  set(t, W.querySelector('[data-fvm-what]'), 'other'); assert.ok(!W.querySelector('[data-fvm-otherbox]').hidden);
  W.querySelector('[data-fvm-send]').click(); assert.match(W.querySelector('[data-fvm-err]').textContent, /السبب/, 'reason required');
  set(t, W.querySelector('[data-fvm-why3]'), 'اتسجل كشف بدل متابعة'); W.querySelector('[data-fvm-send]').click();
  await until(() => req(t).length === 3, 'service void sent'); p = req(t)[2].p_payload; assert.equal(p.kind, 'service_void'); assert.equal(p.subject_id, 'i1');
  await until(() => /مستني الموافقة/.test(win(t).textContent), 'waiting'); closesBy(t, '[data-fvm-x]');

  // ---- 3b) refund with no credit → explanation + jump to 2
  await until(() => d.querySelector('[data-fvm-opt="refund"]'), 'section'); d.querySelector('[data-fvm-opt="refund"]').click(); W = win(t);
  assert.match(W.textContent, /مالوش رصيد/); W.querySelector('[data-fvm-go2]').click(); assert.match(win(t).textContent, /الخدمة أو السعر غلط/); closesBy(t, '[data-fvm-back]');
  // ---- 3) refund with credit 100
  t.setCtx({ credit: 100 }); d.querySelector('[data-fv-back]').click(); d.querySelector('[data-fv-pick="3"]').click();
  await until(() => d.querySelector('[data-fvm-opt="refund"]'), 'section re-read with credit'); await tick(30);
  d.querySelector('[data-fvm-opt="refund"]').click(); W = win(t); assert.match(W.textContent, /رصيد المريض/);
  set(t, W.querySelector('[data-fvm-amt]'), '150'); assert.ok(W.querySelector('[data-fvm-send]').disabled, 'not above the credit');
  set(t, W.querySelector('[data-fvm-amt]'), '100'); assert.ok(!W.querySelector('[data-fvm-send]').disabled);
  W.querySelector('[data-fvm-send]').click(); await until(() => req(t).length === 4, 'refund sent');
  p = req(t)[3].p_payload; assert.deepEqual([p.kind, p.subject_id, p.amount, p.shift_id, p.reference], ['refund', 'pay1', '100', RSH, 'كاش من الدرج']);
  await until(() => /مستني الموافقة/.test(win(t).textContent), 'waiting'); closesBy(t, '[data-fvm-x]');
  assert.ok(!/[٠-٩]/.test(d.body.textContent), 'English digits only'); assert.deepEqual(t.errors, []);

  // ---- hidden: server refuses (no collect right) / no receipt; fab hidden for a non-reception role
  const t2 = await setup('reception', null, 'ليس لديك صلاحية هذه المساحة'); await openPanel(t2);
  assert.ok(!t2.d.querySelector('[data-fvm]') && t2.d.querySelector('[data-fv-money]').hidden, 'no collect right → no money section');
  const t3 = await setup('reception', { receipts: [] }); await openPanel(t3); assert.ok(!t3.d.querySelector('[data-fvm]'), 'no receipt → no money section');
  const t4 = await setup('accountant'); assert.ok(!t4.d.querySelector('[data-qa-fab]'), 'no fixed button for a non-reception role');
  console.log('PASS fix-visit-money (reception, live): «⚡ إجراءات سريعة» → sheet «إجراءات سريعة»; panel → 3 choices; receipt_amount_fix / credit_note+refund_now / service_void / refund requests; every window ✕ + رجوع + Esc; hidden without collect right or receipt; old panel kept.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
