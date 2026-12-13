// ci:fast
// RCM phase 1b — reception UI for «تأمين — الموافقة مستنية» (assets/js/reception/reception-approval-cases.js + the checkbox in
// reception-payer-kind.js; server 20261213100000 public.clinic_reception_approval). Sample data only, live workspace mode.
//  A) the card item: wired in «تشغيل اليوم» and the reception ⋯ menu, only for a contract booking saved payer_pending.
//  B) RECEPTION (live): the window lists the case with its badge + 15-day counter (grey / orange from day 7 / red from day 12), the
//     temporary cash; «علّم إيصال كدفع مؤقت» sends link_payment; «سجّل وصول الموافقة» checks the approval no / photo / amount and sends
//     record with the APPROVED amount (or the coverage %); «إلغاء الحالة» needs a reason; ✕ and «← رجوع» close.
//  C) the RECORDER sees neither «تأكيد» nor «رفض» but «لازم شخص تاني يراجع الموافقة دي»; the ACCOUNTANT (confirmer) gets both and
//     «تأكيد» sends confirm; after day 15 only the red bar «المهلة خلصت — الموافقة مش هتتقبل» and no button.
//  D) after approval: «طلب رد الفرق (تحويل بنكي)» ≤ the credit (bank only); «يفضل رصيد للمريض»; patient owes → no refund button.
//  E) CUSTOMER SERVICE: status + counter, no amounts, no buttons.
//  F) the booking form: «الموافقة لسه ما وصلتش» hides the approval no / coverage / photo, drops «required», sends payer_pending=true;
//     hidden for a consultation (never needs an approval).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const root = path.join(__dirname, '..'), read = (f) => fs.readFileSync(path.join(root, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 30));
const WS = '11111111-1111-4111-8111-111111111111';
const base = { id: 'c1', case_no: 'AC-7', status: 'cash_temporary', service: 'أشعة', entity_name: 'ميد نت', patient_id: 'p1', performed_on: '2026-12-04', deadline_on: '2026-12-19',
  days_passed: 9, days_left: 6, deadline_passed: false, temp_paid: 1500, credit_remaining: 0, can_confirm: false };
function page(role, rows, extra) {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, calls = [], toasts = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto });
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k]) };
  w.SSMPDMoney = { format: (n) => Number(n).toLocaleString('en-US') + ' ج.م' };
  w.SSMPDAuth = { currentAdmin: { id: 'me', role } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] };
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a))]); if (a.p_action === 'list') return Promise.resolve({ data: { rows: rows() }, error: null });
    return Promise.resolve({ data: Object.assign({ status: 'ok' }, extra || {}), error: null }); },
    auth: { getUser: () => Promise.resolve({ data: { user: { id: 'u1' } } }) }, storage: { from: () => ({ upload: (p) => Promise.resolve({ data: { path: p }, error: null }) }) } } };
  w.eval(read('assets/js/reception/reception-approval-cases.js'));
  return { w, d: w.document, calls, toasts };
}
const ctx = { workspace: WS, data: { workspace: { id: WS, mode: 'live' }, appointments: [{ id: 'ap1', payer_kind: 'contract', payer_pending: true }],
  payments: [{ id: 'pay1', patient_id: 'p1', amount: 1500, receipt_no: 'RC-55', created_at: '2026-12-04T09:00:00Z' }, { id: 'payX', patient_id: 'other', amount: 9 }] } };
(async () => {
  // ---------------- A) wiring
  const ops = read('assets/js/today/today-operations.js'), rw = read('assets/js/reception/reception-workspace.js');
  assert.match(ops, /SSMPDReceptionApproval\.can\(ra\)\)rest\+=action\('approval_case',a\.id,/, 'today board card item');
  assert.match(ops, /name==='approval_case'\)\{.*SSMPDReceptionApproval\.open\(id,/, 'today board opens the window');
  assert.match(rw, /SSMPDReceptionApproval\.can\(a\)\?btn\('approval-case',a\.id,/, 'reception ⋯ menu item');
  assert.match(rw, /action==='approval-case'\)\{if\(window\.SSMPDReceptionApproval\)window\.SSMPDReceptionApproval\.open\(id,/, 'reception menu opens it');
  {
    const { w } = page('reception', () => []);
    const A = w.SSMPDReceptionApproval;
    assert.equal(A.can({ payer_kind: 'contract', payer_pending: true }), true);
    assert.equal(A.can({ payer_kind: 'contract', payer_pending: false }), false, 'a normal contract booking: no item');
    assert.equal(A.can({ payer_kind: 'cash', payer_pending: true }), false);
  }
  // ---------------- B) reception
  {
    let rows = [Object.assign({}, base)];
    const { w, d, calls, toasts } = page('reception', () => rows);
    w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    const m = d.querySelector('[data-apc-root]'); assert(m, 'the window opens');
    assert.equal(calls[0][1].p_action, 'list'); assert.equal(calls[0][1].p_payload.appointment_id, 'ap1');
    assert(m.textContent.includes('دفع مؤقت — الموافقة مستنية'), 'status badge');
    const cnt = m.querySelector('[data-apc-cnt]'); assert.equal(cnt.getAttribute('data-apc-cnt'), 'o', 'day 9 → orange');
    assert.match(cnt.textContent, /عدّى 9 أيام من 15 — باقي 6 أيام \(آخر يوم لتسجيل الموافقة 19 ديسمبر\)/);
    assert(m.textContent.includes('1,500 ج.م'), 'temporary cash shown');
    assert(!/[٠-٩]/.test(m.textContent), 'Latin digits only (rule 8)');
    // link a receipt
    m.querySelector('[data-apc="link"]').click(); await tick();
    let f = d.querySelectorAll('[data-apc-root]')[1]; assert(f, 'link window');
    assert.deepEqual([...f.querySelectorAll('option')].map((o) => o.value), ['pay1'], 'only this patient\'s receipts');
    f.querySelector('[data-apc-ok]').click(); await tick();
    let c = calls.find((x) => x[1].p_action === 'link_payment'); assert.deepEqual(c[1].p_payload, { case_id: 'c1', payment_id: 'pay1' }); assert.ok(c[1].p_token);
    assert(toasts.some((t) => t[0].includes('دفع مؤقت')));
    // record: validation then send with the APPROVED amount
    d.querySelector('[data-apc-root] [data-apc="record"]').click(); await tick();
    f = [...d.querySelectorAll('[data-apc-root]')].pop();
    assert(f.querySelector('[data-apc-cnt]'), 'the counter is repeated in the record window');
    f.querySelector('[data-apc-ok]').click(); await tick();
    assert.equal(f.querySelector('[data-apc-err]').textContent, 'رقم الموافقة قصير');
    f.querySelector('input[name="auth_ref"]').value = 'MN-55'; f.querySelector('[data-apc-ok]').click(); await tick();
    assert.equal(f.querySelector('[data-apc-err]').textContent, 'ارفع صورة الموافقة');
    const file = new w.File(['x'], 'a.jpg', { type: 'image/jpeg' }), inp = f.querySelector('input[name="proof"]');
    Object.defineProperty(inp, 'files', { value: [file] }); inp.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    assert.equal(f.querySelector('[data-apc-up]').textContent, '✓ الصورة جاهزة');
    f.querySelector('[data-apc-ok]').click(); await tick();
    assert.equal(f.querySelector('[data-apc-err]').textContent, 'اكتب المبلغ اللي الجهة وافقت عليه');
    f.querySelector('input[name="approved_amount"]').value = '800'; f.querySelector('[data-apc-ok]').click(); await tick();
    c = calls.find((x) => x[1].p_action === 'record');
    assert.equal(c[1].p_payload.approved_amount, '800'); assert.equal(c[1].p_payload.auth_ref, 'MN-55'); assert.match(c[1].p_payload.proof_path, /^u1\/11111111/);
    assert.equal(c[1].p_payload.coverage_percent, undefined);
    // the coverage % mode
    d.querySelector('[data-apc-root] [data-apc="record"]').click(); await tick();
    f = [...d.querySelectorAll('[data-apc-root]')].pop();
    const pct = f.querySelector('input[name="mode"][value="pct"]'); pct.checked = true; pct.dispatchEvent(new w.Event('change', { bubbles: true }));
    assert.equal(f.querySelector('[data-apc-pct]').hidden, false); assert.equal(f.querySelector('[data-apc-amount]').hidden, true);
    // ← رجوع closes (rule 10)
    f.querySelector('[data-apc-back]').click(); assert.equal(d.querySelectorAll('[data-apc-root]').length, 1, '«رجوع» closes the sub-window');
    // cancel needs a reason
    d.querySelector('[data-apc-root] [data-apc="cancel"]').click(); await tick();
    f = [...d.querySelectorAll('[data-apc-root]')].pop(); f.querySelector('[data-apc-ok]').click(); await tick();
    assert.equal(f.querySelector('[data-apc-err]').textContent, 'اكتب السبب');
    f.querySelector('textarea').value = 'الحجز اتلغى'; f.querySelector('[data-apc-ok]').click(); await tick();
    assert.deepEqual(calls.find((x) => x[1].p_action === 'cancel')[1].p_payload, { case_id: 'c1', reason: 'الحجز اتلغى' });
    // ✕ closes (rule 10)
    d.querySelector('[data-apc-root] [data-apc-close]').click(); assert.equal(d.querySelectorAll('[data-apc-root]').length, 0, '✕ closes');
  }
  // ---------------- C) recorder vs confirmer, and after day 15
  {
    const rec = Object.assign({}, base, { status: 'recorded', days_passed: 12, days_left: 3, recorded: { role_label: 'استقبال', name: 'منى سالم', me: true }, can_confirm: false,
      contract_amount: 1000, payer_share: 800, patient_share: 200, difference_for_patient: 1300, patient_owes: 0 });
    let { w, d } = page('reception', () => [rec]);
    w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    let m = d.querySelector('[data-apc-root]');
    assert.equal(m.querySelector('[data-apc="confirm"]'), null); assert.equal(m.querySelector('[data-apc="reject"]'), null, 'the recorder sees neither');
    assert.equal(m.querySelector('[data-apc-second]').textContent, 'لازم شخص تاني يراجع الموافقة دي');
    assert.equal(m.querySelector('[data-apc-cnt]').getAttribute('data-apc-cnt'), 'r', 'day 12 → red');
    assert(m.textContent.includes('سجّل: استقبال — منى سالم'), 'role + name');
    const acc = page('accountant', () => [Object.assign({}, rec, { can_confirm: true, recorded: { role_label: 'استقبال', name: 'منى سالم', me: false } })]);
    acc.w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    m = acc.d.querySelector('[data-apc-root]');
    assert(m.querySelector('[data-apc="reject"]'), 'confirmer can reject');
    m.querySelector('[data-apc="confirm"]').click(); await tick();
    assert.deepEqual(acc.calls.find((x) => x[1].p_action === 'confirm')[1].p_payload, { case_id: 'c1' });
    assert.equal(m.querySelector('[data-apc="record"]'), null, 'the accountant does not record');
    const late = page('reception', () => [Object.assign({}, base, { days_passed: 16, days_left: -1, deadline_passed: true, performed_on: '2026-11-27' })]);
    late.w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    m = late.d.querySelector('[data-apc-root]');
    assert.match(m.querySelector('[data-apc-expired]').textContent, /^المهلة خلصت — الموافقة مش هتتقبل/);
    assert.equal(m.querySelector('[data-apc="record"]'), null); assert.equal(m.querySelector('[data-apc="link"]'), null, 'no record / temporary cash after day 15');
    const lr = page('reception', () => [Object.assign({}, base, { status: 'late_rejected', late_auth_ref: 'LATE-1', closed_reason: 'x' })]);
    lr.w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    m = lr.d.querySelector('[data-apc-root]');
    assert(m.textContent.includes('موافقة متأخرة — مرفوضة')); assert(m.textContent.includes('رقم الموافقة المسجّل للمراجعة: LATE-1'));
    assert.equal(m.querySelectorAll('[data-apc]').length, 0, 'read only');
  }
  // ---------------- D) after approval: refund request / keep credit; patient owes → no refund
  {
    const ok = Object.assign({}, base, { status: 'approved', credit_remaining: 380, contract_amount: 600, payer_share: 480, patient_share: 120, difference_for_patient: 1380, patient_owes: 0 });
    const { w, d, calls } = page('reception', () => [ok]);
    w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    const m = d.querySelector('[data-apc-root]');
    m.querySelector('[data-apc="refund"]').click(); await tick();
    const f = [...d.querySelectorAll('[data-apc-root]')].pop();
    assert(f.textContent.includes('طريقة الرد: تحويل بنكي'), 'bank only, no choice');
    assert.equal(f.querySelector('input[name="amount"]').value, '380');
    f.querySelector('input[name="amount"]').value = '500'; f.querySelector('[data-apc-ok]').click(); await tick();
    assert.equal(f.querySelector('[data-apc-err]').textContent, 'المبلغ أكبر من الفرق المتاح');
    f.querySelector('input[name="amount"]').value = '200'; f.querySelector('[data-apc-ok]').click(); await tick();
    assert.deepEqual(calls.find((x) => x[1].p_action === 'request_refund')[1].p_payload, { case_id: 'c1', amount: 200 });
    m.querySelector('[data-apc="keep"]').click(); await tick();
    assert(calls.some((x) => x[1].p_action === 'keep_credit'));
    const owes = page('reception', () => [Object.assign({}, ok, { credit_remaining: 0, patient_share: 500, patient_owes: 400 })]);
    owes.w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    const m2 = owes.d.querySelector('[data-apc-root]');
    assert.equal(m2.querySelector('[data-apc="refund"]'), null); assert(m2.querySelector('[data-apc-owes]').textContent.includes('400'), 'المريض عليه زيادة');
  }
  // ---------------- E) customer service: no amounts, no buttons
  {
    const cs = Object.assign({}, base); delete cs.temp_paid;
    const { w, d } = page('customer_service', () => [cs]);
    w.SSMPDReceptionApproval.open('ap1', ctx); await tick();
    const m = d.querySelector('[data-apc-root]');
    assert(m.textContent.includes('دفع مؤقت — الموافقة مستنية')); assert(m.querySelector('[data-apc-cnt]'));
    assert.equal(m.querySelector('.apc-sum'), null); assert.equal(m.querySelectorAll('[data-apc]').length, 0);
  }
  // ---------------- F) the booking form checkbox
  {
    const dom = new JSDOM('<!doctype html><html dir="rtl"><body><form><label><select name="service_id"><option value="">-</option><option value="s1">أشعة</option><option value="s2">كشف باطنة</option></select></label></form></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
    const w = dom.window, d = w.document; Object.defineProperty(w, 'crypto', { value: webcrypto });
    w.SSMPDMoney = { format: (n) => String(n) + ' ج.م' };
    w.SSMPDDb = { client: { rpc: (n) => Promise.resolve({ data: n === 'clinic_reception_payer_options' ? { contracts: [{ contract_id: 'k1', entity_name: 'ميد نت', price: 1000 }], unions: [] } : [], error: null }) } };
    w.eval(read('assets/js/reception/reception-payer-kind.js'));
    const form = d.querySelector('form'); form.elements.service_id.value = 's1';
    w.SSMPDReceptionPayer.enhance(form, { data: { services: [{ id: 's1', name: 'أشعة', price: 1500 }, { id: 's2', name: 'كشف باطنة', price: 300 }] }, workspace: WS });
    const radio = form.querySelector('input[name="payer_kind"][value="contract"]'); radio.checked = true; radio.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    const pend = form.querySelector('[data-rpk-pend]'); assert(pend, 'the checkbox exists');
    assert.equal(form.querySelector('[data-rpk-pendrow]').hidden, false);
    assert.equal(form.elements.payer_coverage_percent.required, true, 'gate stays the default');
    pend.checked = true; pend.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    assert.equal(form.querySelector('[data-rpk-approws]').hidden, true); assert.equal(form.querySelector('[data-rpk-authrow]').hidden, true);
    assert.equal(form.elements.payer_coverage_percent.required, false);
    assert(form.querySelector('[data-rpk-csum]').textContent.includes('دفع مؤقت لحد وصول الموافقة'), 'temporary cash summary');
    const fd = new w.FormData(form); assert.equal(fd.get('payer_pending'), 'true', 'payer_pending goes to the server');
    assert.equal(w.SSMPDReceptionPayer.pick({ payer_kind: 'contract', payer_pending: 'true', x: 1 }).payer_pending, 'true', 'the ⋯ modal payload keeps it');
    form.elements.service_id.value = 's2'; form.elements.service_id.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    assert.equal(form.querySelector('[data-rpk-pendrow]').hidden, true, 'a consultation never needs an approval');
    assert.equal(pend.checked, false);
  }
  console.log('PASS approval cases DOM (RCM 1b): card item wiring (today board + reception ⋯), reception window (badge, 15-day counter grey/orange/red, temporary cash, link receipt, record with approved amount or %, validations, cancel reason, ✕ + رجوع), recorder never sees confirm/reject, accountant confirms, after day 15 red bar only, late_rejected read-only, refund request bank-only ≤ credit, keep credit, patient owes → no refund, customer service no amounts / no buttons, booking checkbox «الموافقة لسه ما وصلتش» (payer_pending, gate default, hidden for consultation), Latin digits.');
})().catch((e) => { console.error(e); process.exit(1); });
