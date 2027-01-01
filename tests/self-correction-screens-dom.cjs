// ci:fast
// «الموظف يصلّح غلطته بنفسه» screens (owner 2026-12-24): role RECEPTION on a live desk, then the financial manager. Server replies are samples of
// 20261224140000 (clinic_reception_self_fix) and 20261224170000 (source fix, direct). Every button is pressed; every sheet has ✕ (rules 9/10).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict'), { webcrypto } = require('node:crypto');
const tick = (n = 15) => new Promise(r => setTimeout(r, n)), js = f => fs.readFileSync('assets/js/' + f + '.js', 'utf8'), WS = 'ws-live-1', now = new Date().toISOString();
const RC = { id: 'pay1', receipt_no: 'RC-1042', method: 'cash', amount: 300, credit_amount: 0, created_at: now, package: false, shift_open: true, refunded: 0, pending: null, on_visit: 300 };
function boot(role, o = {}) {
  const dom = new JSDOM('<main><div id="money"></div><div id="host"><div class="rx-actions"></div></div></main>', { url: 'https://t.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, calls = [], ups = [], toasts = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.SSMPDToast = { show: m => toasts.push(m) };
  w.SSMPDMoney = { format: (n, x) => Number(n).toLocaleString('en-US') + (x && x.unit ? ' ' + x.unit : '') };
  w.SSMPDAuth = { currentAdmin: { id: 'u1', role } }; w.SSMPDRoles = { rolesOf: () => [role] };
  const reply = (n, a) => {
    if (o.fail && o.fail(n, a)) return { data: null, error: { message: o.fail(n, a) } };
    if (n === 'clinic_reception_receipt_fix_context') return { data: { appointment_id: 'a1', visit_id: 'v1', credit: 0, my_shift_id: 's1', my_shift_can_pay: true, invoices: [], receipts: o.receipts || [RC] } };
    if (n === 'clinic_reception_self_fix') {
      if (a.p_action === 'mine') return o.old ? { data: null, error: { message: 'function not found' } } : { data: { shift_id: 'f1', receipts: (o.mine || ['pay1']).map(id => ({ id })), expenses: [{ id: 'e1', item: 'نظافة', amount: 120, reason: 'مناديل', at: now }] } };
      return { data: { id: 'fix1', settled: 100, credit: 50 } };
    }
    if (n === 'clinic_finance_shift_expense') return { data: { open: true, shift_id: 'f1', register: 'درج', allowance: 1000, max: 1000, free_left: 760, approval_threshold: 1000, spent: 240, cash: 900, items: [],
      expenses: [{ id: 'e1', at: now, item: 'نظافة', amount: 120, status: 'approved', post_review: 'pending' }, { id: 'e2', at: now, item: 'نظافة', amount: 120, status: 'rejected', decision_note: 'اتلغى من اللي سجّله — اتسجل مرتين' }, { id: 'e3', at: now, item: 'مياه', amount: 50, status: 'approved', post_review: 'ok' }] } };
    if (n === 'clinic_reception_source_fix') return { data: a.p_action === 'direct_check' ? { direct: o.direct !== false } : o.fee ? { id: 'x', status: 'pending', direct: false, old_fee: 200, new_fee: 150 } : { id: 'x', status: 'approved', direct: true } };
    if (n === 'clinic_finance_self_fix_review') { o.inbox.requests = o.inbox.requests.filter(r => r.id !== a.p_id); return { data: { status: 'reviewed' } }; }
    if (n === 'clinic_review_inbox') return { data: o.inbox };
    return { data: { id: 'z', rows: [] } };
  };
  w.SSMPDDb = { client: { rpc: async (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]); return Object.assign({ error: null }, reply(n, a || {})); },
    storage: { from: b => ({ upload: async (p, f) => { ups.push([b, p, f.name]); return {}; } }) } } };
  w.SSMPDLazy = { css: async () => {}, script: async l => { for (const f of l) w.eval(fs.readFileSync(f.split('?')[0], 'utf8')); } };
  return { w, d: w.document, calls, ups, toasts };
}
const set = (t, el, v) => { el.value = v; el.dispatchEvent(new t.w.Event('input', { bubbles: true })); };
const fixes = t => t.calls.filter(c => c[0] === 'clinic_reception_self_fix' && c[1].p_action !== 'mine').map(c => c[1]);
const submit = async (t, f) => { f.dispatchEvent(new t.w.Event('submit', { bubbles: true, cancelable: true })); await tick(40); };
async function money(role, o) { const t = boot(role, o); for (const f of ['finance/payment-proof', 'reception/reception-error-report', 'source-fix', 'finance/fix-visit-money']) t.w.eval(js(f)); await t.w.SSMPDFixVisitMoney.mount(t.d.getElementById('money'), 'a1', WS); return t; }

(async () => {
  // ---- the four choices, in the picture's order
  let t = await money('reception'), d = t.d;
  assert.deepEqual([...d.querySelectorAll('[data-fvm-opt]')].map(b => b.dataset.fvmOpt), ['method', 'amount', 'price', 'refund']);
  assert.match(d.querySelector('[data-fvm-lower]').textContent, /لو المبلغ هيقل، بيتبعت للحسابات/);
  // ---- payment method: refusals first, nothing is sent
  d.querySelector('[data-fvm-opt="method"]').click(); await tick(30);
  let s = d.querySelector('[data-slf]'), f = s.querySelector('form'), err = () => s.querySelector('[data-slf-err]');
  assert.match(s.textContent, /RC-1042/); assert.match(s.textContent, /مسجّل كاش/); assert.ok(s.querySelector('[data-slf-m="cash"]').disabled, 'the recorded method cannot be chosen');
  await submit(t, f); assert.match(err().textContent, /اختار طريقة الدفع/);
  s.querySelector('[data-slf-m="instapay"]').click(); await tick();
  assert.equal(f.elements.method.value, 'instapay'); assert.equal(s.querySelector('[data-slf-ref]').hidden, false); assert.equal(s.querySelector('[data-pay-proof]').hidden, false);
  assert.match(s.querySelector('[data-slf-calc]').textContent, /الدرج هيقل 300 ج\.م، وإنستا باي هيزيد 300 ج\.م/);
  set(t, f.elements.reference, '123456789'); await submit(t, f); assert.match(err().textContent, /ارفع صورة/);
  Object.defineProperty(f.elements.proof_file, 'files', { configurable: true, value: [new t.w.File(['x'], 'p.jpg', { type: 'image/jpeg' })] });
  await submit(t, f); assert.match(err().textContent, /اكتب السبب/); assert.equal(fixes(t).length + t.ups.length, 0, 'nothing sent yet');
  set(t, f.elements.reason, 'المريض حوّل، وأنا كتبتها كاش'); await submit(t, f);
  assert.equal(t.ups[0][0], 'payment-proofs'); assert.ok(t.calls.some(c => c[0] === 'clinic_reception_payment_proof' && c[1].p_reference === '123456789'));
  let x = fixes(t)[0]; assert.deepEqual(x.p_payload, { id: 'pay1', method: 'instapay', reason: 'المريض حوّل، وأنا كتبتها كاش', reference: '123456789' }); assert.equal(x.p_workspace, WS); assert.match(x.p_token, /^[0-9a-f-]{36}$/);
  assert.match(s.querySelector('[data-slf-done]').textContent, /اتصلّح/); s.querySelector('[data-slf-ok]').click(); assert.ok(!d.querySelector('[data-slf]'));
  // ✕ and Esc; the way back to cash asks for no number and no photo
  await t.w.SSMPDFixVisitMoney.choose('method', { self: { p2: true }, receipts: [Object.assign({}, RC, { id: 'p2', method: 'pos' })] }, WS); await tick();
  s = d.querySelector('[data-slf]'); f = s.querySelector('form'); s.querySelector('[data-slf-m="cash"]').click(); assert.ok(s.querySelector('[data-slf-ref]').hidden && s.querySelector('[data-pay-proof]').hidden);
  set(t, f.elements.reason, 'المريض دفع كاش'); await submit(t, f); assert.deepEqual(fixes(t)[1].p_payload, { id: 'p2', method: 'cash', reason: 'المريض دفع كاش' });
  s.querySelector('[data-slf-x]').click(); assert.ok(!d.querySelector('[data-slf]'), '✕');
  // ---- a refused server call keeps the sheet, and the same answers keep the same key
  const bad = await money('reception', { fail: (n, a) => n === 'clinic_reception_self_fix' && a.p_action === 'method' && 'الوردية اتسلّمت — التصليح بعد التسليم من الحسابات' });
  await bad.w.SSMPDFixVisitMoney.choose('method', { self: { pay1: true }, receipts: [Object.assign({}, RC, { method: 'pos' })] }, WS); await tick();
  f = bad.d.querySelector('[data-slf] form'); bad.d.querySelector('[data-slf-m="cash"]').click(); set(bad, f.elements.reason, 'المريض دفع كاش'); await submit(bad, f); await submit(bad, f);
  assert.match(bad.d.querySelector('[data-slf-err]').textContent, /الوردية اتسلّمت/); assert.equal(fixes(bad)[0].p_token, fixes(bad)[1].p_token);
  bad.d.dispatchEvent(new bad.w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); assert.ok(!bad.d.querySelector('[data-slf]'), 'Esc');
  // ---- a higher amount: corrected now, with a reason
  t = await money('reception'); d = t.d; d.querySelector('[data-fvm-opt="amount"]').click();
  let W = d.querySelector('[data-fvm-win]'), send = W.querySelector('[data-fvm-send]'); set(t, W.querySelector('[data-fvm-amt]'), '450');
  assert.equal(send.textContent, 'صلّح دلوقتي'); send.click(); await tick(); assert.match(W.querySelector('[data-fvm-err]').textContent, /اكتب السبب/); assert.equal(fixes(t).length, 0);
  set(t, W.querySelector('[data-fvm-note]'), 'كتبت 300 بالغلط'); send.click(); await tick(30);
  assert.deepEqual([fixes(t)[0].p_action, fixes(t)[0].p_payload], ['amount', { id: 'pay1', amount: '450', reason: 'كتبت 300 بالغلط' }]); assert.match(W.querySelector('[data-fvm-now]').textContent, /100 ج\.م اتحسبوا.*50 ج\.م رصيد/);
  // ---- a lower amount: never corrected here. Reception → a report to the accounts, already written; the accountant → the request, as before
  t = await money('reception'); d = t.d; d.querySelector('[data-fvm-opt="amount"]').click(); W = d.querySelector('[data-fvm-win]'); set(t, W.querySelector('[data-fvm-amt]'), '200');
  assert.equal(W.querySelector('[data-fvm-send]').textContent, 'ابعت للحسابات'); W.querySelector('[data-fvm-send]').click(); await tick();
  const er = d.querySelector('[data-er]'); assert.match(er.querySelector('[data-er-desc]').value, /RC-1042 اتكتب غلط: المريض دفع 200 ج\.م مش 300 ج\.م/); assert.equal(er.querySelector('[data-er-send]').disabled, false);
  er.querySelector('[data-er-send]').click(); await tick(); assert.equal(t.calls.find(c => c[0] === 'clinic_finance_corrections' && c[1].p_action === 'report')[1].p_payload.kind, 'other'); assert.equal(fixes(t).length, 0);
  t = await money('accountant'); d = t.d; d.querySelector('[data-fvm-opt="amount"]').click(); W = d.querySelector('[data-fvm-win]'); set(t, W.querySelector('[data-fvm-amt]'), '200'); W.querySelector('[data-fvm-send]').click(); await tick();
  assert.equal(t.calls.find(c => c[0] === 'clinic_reception_command')[1].p_payload.kind, 'receipt_amount_fix');
  // ---- somebody else's receipt, or a server without the new function: exactly the old choices
  for (const o of [{ mine: ['other'] }, { old: true }]) { t = await money('reception', o); assert.deepEqual([...t.d.querySelectorAll('[data-fvm-opt]')].map(b => b.dataset.fvmOpt), ['price', 'refund']); }
  // ---- booking source: only when the server says the visit is mine
  for (const o of [{}, { fee: true }, { direct: false }]) {
    t = await money('reception', o); d = t.d; t.w.SSMPDErrorReport.open('a1', 'مريض تجربة'); const b = d.querySelector('[data-er-source]'); assert.ok(b.hidden);
    d.querySelector('[data-er-kind="source"]').click(); await tick(); if (o.direct === false) { assert.ok(b.hidden); continue; }
    assert.equal(b.hidden, false); d.querySelector('[data-er-kind="price"]').click(); await tick(); assert.ok(b.hidden, 'only under «مصدر غلط»'); d.querySelector('[data-er-kind="source"]').click(); await tick();
    b.click(); const q = d.querySelector('[data-sf-req]'); q.querySelector('[data-sf-src="vezeeta"]').click(); f = q.querySelector('form'); f.elements.reason.value = 'غلط'; await submit(t, f); assert.match(q.querySelector('[data-sf-req-err]').textContent, /5 حروف/);
    f.elements.reason.value = 'المريض حاجز من فيزيتا'; await submit(t, f); assert.ok(!d.querySelector('[data-sf-req]'));
    const c = t.calls.filter(z => z[0] === 'clinic_reception_source_fix').pop()[1]; assert.equal(c.p_action, 'request'); assert.equal(c.p_payload.appointment_id, 'a1'); assert.equal(c.p_payload.source, 'vezeeta');
    assert.match(t.toasts.pop(), o.fee ? /من 200 لـ 150 جنيه، فالتصليح اتبعت للمدير المالي/ : /المصدر اتصلّح/);
  }
  // ---- a shift expense entered by mistake
  t = boot('reception'); d = t.d; for (const n of ['finance/fix-visit-money', 'reception/reception-shift-expenses']) t.w.eval(js(n));
  t.w.SSMPDShiftExpenses.decorate({ host: d.getElementById('host'), workspace: WS, data: { workspace: { mode: 'live' } } }, 'operations'); await tick(40);
  const card = d.querySelector('[data-rse]'); assert.equal(card.querySelectorAll('[data-rse-undo]').length, 1, 'only mine and not reviewed'); assert.match(card.textContent, /اتلغى/); assert.match(card.textContent, /السبب: اتسجل مرتين\. المبلغ رجع لحساب الدرج/);
  card.querySelector('[data-rse-undo]').click(); await tick(); s = d.querySelector('[data-slf]'); f = s.querySelector('form'); assert.match(s.textContent, /مناديل/);
  await submit(t, f); assert.match(s.querySelector('[data-slf-err]').textContent, /اكتب السبب/); set(t, f.elements.reason, 'اتسجل مرتين'); await submit(t, f);
  assert.deepEqual([fixes(t)[0].p_action, fixes(t)[0].p_payload], ['expense', { id: 'e1', reason: 'اتسجل مرتين' }]); assert.match(s.textContent, /120 ج\.م رجعت لحساب الدرج/);
  assert.ok(!/[٠-٩]/.test(d.querySelector('[data-slf]').textContent + d.querySelector('[data-rse]').textContent), 'English digits');
  // ---- the financial manager: «راجعت» in one press, the photo, and the fee on a source request
  const row = o => Object.assign({ group: 'request', at: now, by: 'تجربة 1', mine: false, late: false, actions: ['reviewed'] }, o);
  const inbox = { visible: true, can_review: true, shifts: [], open_shifts: [], handovers: [], counts: { requests: 5, total: 5 }, requests: [
    row({ source: 'self_fix', fix: 'method', id: 's1', amount: 300, reason: 'المريض حوّل', detail: { receipt_no: 'RC-1042', method_from: 'cash', method_to: 'instapay', proof: 'ws/u/p.jpg' } }),
    row({ source: 'self_fix', fix: 'amount', id: 's2', amount: 150, reason: 'رقم غلط', detail: { receipt_no: 'RC-7', amount_from: 300, amount_to: 450 } }),
    row({ source: 'self_fix', fix: 'expense', id: 's3', amount: 120, reason: 'اتسجل مرتين', detail: { item: 'نظافة' } }),
    row({ source: 'self_fix', fix: 'expense', id: 's4', amount: 10, reason: 'اتسجل مرتين', detail: { item: 'مياه' }, mine: true }),
    row({ source: 'source_fix_direct', id: 's5', workspace_id: WS, amount: 0, visit_no: 9, from_label: 'واتساب', to_label: 'فيزيتا', reason: 'المريض قال' }),
    row({ source: 'source_fix', id: 's6', workspace_id: WS, amount: 0, from_label: 'واتساب', to_label: 'فيزيتا', reason: 'المريض قال', old_fee: 200, new_fee: 150, actions: ['approve', 'reject'] })] };
  t = boot('financial_manager', { inbox }); d = t.d; d.querySelector('main').innerHTML = '<div data-journey-root><div class="journey-top"></div></div>'; const opened = []; t.w.SSMPDPaymentProof = { open: p => opened.push(p) };
  t.w.eval(js('today/today-review-inbox')); await tick(60);
  const fold = d.querySelector('[data-tri-fold-toggle]'); if (fold && fold.getAttribute('aria-expanded') === 'false') fold.click(); const g = d.querySelector('[data-tri-grp="requests"]'); if (g && g.getAttribute('aria-expanded') === 'false') g.click();
  const item = k => d.querySelector('[data-tri-item="' + k + '"]');
  assert.match(item('self_fix:s1').textContent, /تصليح طريقة الدفع.*إيصال RC-1042: كاش ← إنستا باي/); assert.match(item('self_fix:s2').textContent, /تصليح مبلغ إيصال/); assert.match(item('self_fix:s3').textContent, /إلغاء مصروف.*نظافة/);
  assert.match(item('source_fix:s6').textContent, /أتعاب الدكتور من 200.* لـ 150/); assert.ok(!item('self_fix:s4').querySelector('[data-tri-sf-reviewed]') && /يراجعه غيرك/.test(item('self_fix:s4').textContent));
  assert.ok(!item('self_fix:s1').querySelector('[data-tri-do]'), 'no approve / reject: it already happened');
  item('self_fix:s1').querySelector('[data-tri-proof]').click(); assert.deepEqual(opened, ['ws/u/p.jpg']);
  item('self_fix:s1').querySelector('[data-tri-details]').click(); assert.match(item('self_fix:s1').textContent, /مش بيغيّر أي مبلغ/);
  item('self_fix:s1').querySelector('[data-tri-sf-reviewed]').click(); await tick(30); assert.ok(!d.querySelector('.tri-modal')); assert.equal(t.calls.find(c => c[0] === 'clinic_finance_self_fix_review')[1].p_id, 's1'); assert.ok(!item('self_fix:s1'), 'reviewed row leaves');
  item('source_fix_direct:s5').querySelector('[data-tri-sf-reviewed]').click(); await tick(30); assert.deepEqual(t.calls.filter(c => c[0] === 'clinic_reception_source_fix').pop()[1], { p_workspace: WS, p_action: 'direct_review', p_payload: { id: 's5', note: null } });
  console.log('PASS self-correction screens: method / amount / expense / source, refusals, old server unchanged, «راجعت»'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
