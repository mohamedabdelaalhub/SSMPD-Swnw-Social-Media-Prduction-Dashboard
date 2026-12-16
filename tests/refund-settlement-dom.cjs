// ci:fast
// «تسوية استرداد اتدفع خلاص» (owner 2026-12-07 «نفّذ الاسترداد», mig 20261207850000) — jsdom on the REAL reception-refund-settlement.js
// (+ the real reception-doctor-payout.js for the debts card), server mocked as after the migration (tests/helpers/refund-settlement-mock.cjs).
// Clicks every new button with the real roles:
//   reception  — «إجراءات سريعة» row → the form: type-to-search the case, pick it, who paid (searchable select), the four channels (drawer list,
//                reference for InstaPay / bank, pocket custody note), the three timings from the server, the reason chips + text (required),
//                «الأتعاب على مين؟» (both), the summary, «ابعت للاعتماد» → 'file' with the right payload → «تسوية جديدة» / «شوف التسويات» /
//                «تمام»; «التسويات» (no approve buttons); no custody tab; ✕ / «رجوع» close; «حساب الطبيب» debts card (total toggles the list,
//                each amount opens its case, RX-189 «إلغاء بعد الصرف»).
//   accountant — «تسويات الاسترداد والعهد» on «بلاغات الغلطات» → «عهد للموظفين» → «رجّعها» (bank needs a reference) → «اطبع الإيصال»; no approve.
//   financial manager — «التسويات» → «اعتمد» needs a note → clinic_reception_command 'request_review' (approve / reject).
const assert = require('node:assert/strict'), fs = require('fs'), { JSDOM } = require('./helpers/page-jsdom.cjs'), { install } = require('./helpers/refund-settlement-mock.cjs');
const SRC = ['assets/js/select-search.js', 'assets/js/reception/reception-doctor-payout.js', 'assets/js/reception/reception-refund-settlement.js'].map(f => fs.readFileSync(f, 'utf8'));
const tick = (ms) => new Promise(r => setTimeout(r, ms || 0));
async function until(fn, msg) { for (let i = 0; i < 200; i++) { const v = fn(); if (v) return v; await tick(10); } throw new Error('timeout: ' + msg); }
function page(role) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://example.test/' });
  const w = dom.window; const S = install(w, { role }); SRC.forEach(s => w.eval(s));
  w.addEventListener('error', e => { console.error(e.error || e.message); process.exit(1); });
  return { w, d: w.document, S, $: s => w.document.querySelector(s), $$: s => [...w.document.querySelectorAll(s)] };
}
const click = (w, el) => el.dispatchEvent(new w.MouseEvent('click', { bubbles: true, cancelable: true }));
const type = (w, el, v) => { el.value = v; el.dispatchEvent(new w.Event('input', { bubbles: true })); };
const change = (w, el, v) => { if (v !== undefined) el.value = v; el.dispatchEvent(new w.Event('change', { bubbles: true })); };
(async () => {
  // ---------------- reception
  let P = page('reception'), { w, d, S, $, $$ } = P;
  const sheet = d.createElement('div'); sheet.setAttribute('data-rd-want', ''); sheet.innerHTML = '<div class="rd-sheet-list"></div>'; d.body.appendChild(sheet);
  const entry = await until(() => $('[data-rs-entry]'), 'quick-actions row'); assert.match(entry.textContent, /فلوس رجعت لمريض خلاص/);
  click(w, entry); await until(() => $('[data-rs] [data-rs-case]'), 'form + recent cases');
  assert.equal($('[data-rd-want]'), null, 'the sheet closes');
  assert.ok($('[data-rs] .dp-x'), '✕ visible');
  assert.deepEqual($$('[data-rs-tab]').map(b => b.textContent), ['تسوية جديدة', 'التسويات'], 'reception: no custody tab');
  // type-to-search the case
  type(w, $('[data-rs-q]'), 'RX-303'); await until(() => $$('[data-rs-case]').length === 1, 'search narrows');
  assert.deepEqual(S.calls.filter(c => c[1] === 'cases').pop()[2], { q: 'RX-303' });
  click(w, $('[data-rs-case="i303"]')); await until(() => $('[data-rs-picked]'), 'quote');
  assert.equal($('[data-rs-amount]').value, '600'); assert.match($('[data-rs-picked]').textContent, /RX-303 — كشف الاستشاري — 600 ج/);
  assert.match($('[data-rs-picked]').textContent, /حصّلتها وردية زينة/);
  // who paid: the searchable select
  const payBy = $('[data-rs-paid-by]'); assert.ok(payBy.parentNode.querySelector('[data-ss-q]'), 'type-to-search on «مين اللي دفع»');
  change(w, payBy, 'a-sho'); await tick(300);
  // channels
  const send = $('[data-rs-send]'); assert.equal(send.disabled, true, 'nothing chosen yet');
  const ch = v => $$('[data-rs-channel]').find(r => r.value === v);
  ch('shift').checked = true; change(w, ch('shift')); await tick(300);
  assert.equal($('[data-rs-shift-wrap]').hidden, false); assert.match($('[data-rs-shift]').textContent, /خزينة الاستقبال — شروق/);
  ch('instapay').checked = true; change(w, ch('instapay')); await tick(300);
  assert.equal($('[data-rs-ref-wrap]').hidden, false, 'InstaPay asks for the reference');
  ch('pocket').checked = true; change(w, ch('pocket')); await tick(300);
  assert.equal($('[data-rs-custody]').hidden, false); assert.match($('[data-rs-custody]').textContent, /هيتسجل لـشروق \(تجريبي\): 600 ج.م عهدة/);
  // the timings come from the server
  await until(() => $('[data-rs-timing="other_day"].on') || $('[data-rs-timing].on'), 'timing');
  change(w, $('[data-rs-date]'), '2026-12-05'); change(w, $('[data-rs-time]'), '21:00'); await until(() => $('[data-rs-timing="other_shift"].on'), 'other shift the same day');
  assert.match($('[data-rs-when]').textContent, /حصّلها: وردية زينة \(تجريبي\) — 5 ديسمبر/); assert.match($('[data-rs-when]').textContent, /الوردية الأصلية المقفولة ما بتتعدلش/);
  change(w, $('[data-rs-date]'), '2026-12-07'); change(w, $('[data-rs-time]'), '20:15'); await until(() => $('[data-rs-timing="other_day"].on'), 'another day');
  assert.match($('[data-rs-when]').textContent, /الإيراد بيتعكس في يوم الاسترداد — يوم الخدمة والشهر اللي اتقفل ما بيتغيّروش/);
  // reason + fee policy
  click(w, $('[data-rs-reason="service"]')); assert.equal($('[data-rs-reason="service"]').getAttribute('aria-pressed'), 'true');
  assert.equal(send.disabled, true, 'reason text still required');
  type(w, $('[data-rs-reason-text]'), 'المريض اشتكى إن الكشف كان سريع ومفيش شرح');
  assert.equal(send.disabled, true, 'fee policy still required');
  const pol = v => $$('[data-rs-policy]').find(r => r.value === v);
  pol('center').checked = true; change(w, pol('center')); await until(() => /بتفضل زي ما هي/.test($('[data-rs-sum]').textContent), 'center summary');
  pol('doctor').checked = true; change(w, pol('doctor')); await until(() => /مديونية/.test($('[data-rs-sum]').textContent) && pol('doctor').checked, 'doctor summary');
  assert.match($('[data-rs-who]').textContent, /مديونية على الطبيب200 ج/); assert.match($('[data-rs-who]').textContent, /خسارة المركز375 ج/);
  assert.match($('[data-rs-sum]').textContent, /200 ج.م اتصرفت بتبقى مديونية/);
  // every number opens its case
  const n0 = S.opened.length; click(w, $('[data-rs-who] [data-case-open]')); assert.equal(S.opened.length, n0 + 1); assert.equal(S.opened.pop().invoice, 'i303');
  await until(() => !send.disabled, 'send enabled');
  click(w, send); await until(() => $('[data-rs-done]'), 'filed');
  const filed = S.calls.find(c => c[1] === 'file')[2];
  assert.deepEqual([filed.invoice_id, filed.amount, filed.paid_by, filed.channel, filed.reason_kind, filed.fee_policy, filed.paid_at], ['i303', 600, 'a-sho', 'pocket', 'service', 'doctor', '2026-12-07T18:15:00.000Z']);
  assert.match($('[data-rs-done]').textContent, /رجعتله 600 ج.م يوم 7 ديسمبر/);
  click(w, $('[data-rs-to-list]')); await until(() => $('[data-rs-row]'), 'list');
  assert.equal($$('[data-rs-approve]').length, 0, 'reception never sees «اعتمد»'); assert.match($('[data-rs-row]').textContent, /إنت اللي سجّلتها فمينفعش تعتمدها/);
  click(w, $('[data-rs-tab="new"]')); await until(() => $('[data-rs-q]'), 'back to the form');
  click(w, $('[data-rs-back]')); assert.equal($('[data-rs]'), null, '«رجوع» closes');
  w.SSMPDRefundSettlement.open('ws1'); await until(() => $('[data-rs-q]'), 'open again'); click(w, $('[data-rs] .dp-x')); assert.equal($('[data-rs]'), null, '✕ closes');
  // «حساب الطبيب»: the debts card
  w.SSMPDDoctorPayout.open('ws1', 'd1', '2026-12-07');
  const card = await until(() => $('[data-dp-modal] [data-rs-debts]'), 'debts card');
  assert.deepEqual(S.calls.filter(c => c[0] === 'clinic_reception_doctor_debts').length, 1);
  assert.match(card.textContent, /مديونية: استرداد RX-303 — شكوى من الخدمة: المريض اشتكى/); assert.match(card.textContent, /اتخصم 140 ج.م من RX-350 \(كشف الاستشاري\) · فاضل 60 ج.م/);
  assert.match(card.textContent, /إلغاء بعد الصرف — RX-189 — السبب: الخدمة اتسجلت بالغلط/); assert.match(card.textContent, /الخدمة اتلغت بعد ما الطبيب أخد أتعابها/);
  assert.equal($$('[data-rs-debt]').length, 2, 'one line per debt, no second line');
  const tot = $('[data-rs-debt-total]'); assert.equal(tot.textContent, '60 ج.م'); click(w, tot); assert.equal($('[data-rs-debt-list]').hidden, true); click(w, tot); assert.equal($('[data-rs-debt-list]').hidden, false);
  const links = $$('[data-rs-debts] [data-case-open]').map(b => b.getAttribute('data-case-invoice')); assert.ok(['i303', 'i350', 'i189', 'i240'].every(x => links.includes(x)), 'every number opens its case');
  click(w, $('[data-rs-debts] [data-case-invoice="i350"]')); assert.equal(S.opened.pop().invoice, 'i350');
  assert.ok(!/[٠-٩]/.test(card.textContent), 'latin digits');
  click(w, $('[data-dp-modal] .dp-x'));
  // with #1266 («المخصوم» already lists RX-189 in [data-dp-why]) the card does not repeat it; the refund debt stays; the total follows
  const vd = w.SSMPDRefundSettlement.visibleDebts({ name: 'x', remaining: 60, debts: [{ kind: 'refund', source: 'doctor_receivable_refund', remaining: 60 },
    { kind: 'void_after_payout', source: 'service_void', remaining: 0 }, { kind: 'credit_after_payout', source: 'doctor_receivable_doctor_credit_note', remaining: 15 }] }, true);
  assert.deepEqual([vd.debts.map(x => x.kind), vd.remaining, vd.hidden], [['refund', 'credit_after_payout'], 75, 1], 'one line per debt across «المخصوم» and the debts card');
  assert.equal(w.SSMPDRefundSettlement.visibleDebts({ debts: [{ kind: 'void_after_payout', source: 'service_void' }], remaining: 5 }, false).debts.length, 1, 'without #1266 the card shows it');
  assert.match(w.SSMPDRefundSettlement.debtsHtml(vd), /ظاهرة فوق في «المخصوم»/);

  // ---------------- accountant
  P = page('accountant'); ({ w, d, S, $, $$ } = P);
  const cr = d.createElement('div'); cr.setAttribute('data-cr-ready', ''); cr.innerHTML = '<div class="cr-head"></div>'; d.body.appendChild(cr);
  const crBtn = await until(() => $('[data-rs-open-list]'), 'corrections button'); click(w, crBtn); await until(() => $('[data-rs-row]'), 'list');
  assert.equal($$('[data-rs-approve]').length, 0, 'the accountant does not approve');
  click(w, $('[data-rs-tab="custody"]')); const cu = await until(() => $('[data-rs-cu]'), 'custody');
  assert.match(cu.textContent, /شروق \(تجريبي\) دفع 300 ج.م من جيبه/);
  change(w, cu.querySelector('[data-rs-m]'), 'bank'); assert.equal(cu.querySelector('[data-rs-r]').hidden, false);
  click(w, cu.querySelector('[data-rs-repay]')); await until(() => S.calls.some(c => c[0] === 'toast' && /رقم العملية/.test(c[2])), 'bank needs a reference');
  change(w, cu.querySelector('[data-rs-m]'), 'cash'); click(w, cu.querySelector('[data-rs-repay]'));
  const pr = await until(() => $('[data-rs-print]'), 'repaid'); assert.deepEqual(S.calls.filter(c => c[1] === 'repay').pop()[2], { id: 'seed2', method: 'cash', treasury_shift_id: 'fs-main', reference: '' });
  click(w, pr); assert.match(S.printed, /إيصال صرف — رجوع عهدة/); assert.match(S.printed, /RSC-0A1B2C3D/);
  click(w, $('[data-rs] .dp-x')); assert.equal($('[data-rs]'), null);

  // ---------------- financial manager
  P = page('financial_manager'); ({ w, d, S, $, $$ } = P);
  w.SSMPDRefundSettlement.openList('ws1'); const row = await until(() => $('[data-rs-row="seed1"]'), 'list');
  click(w, row.querySelector('[data-rs-approve]')); await until(() => S.calls.some(c => c[0] === 'toast' && /سبب القرار/.test(c[2])), 'note required');
  assert.equal(S.calls.filter(c => c[0] === 'clinic_reception_command').length, 0);
  row.querySelector('[data-rs-note]').value = 'تمام اتراجعت'; click(w, row.querySelector('[data-rs-approve]'));
  await until(() => S.calls.some(c => c[0] === 'clinic_reception_command'), 'request_review');
  assert.deepEqual(S.calls.find(c => c[0] === 'clinic_reception_command').slice(1), ['request_review', { id: 'rseed1', approve: true, note: 'تمام اتراجعت' }]);
  await until(() => $('[data-rs-row="seed1"] .rs-st.is-ok'), 'approved shows');
  assert.equal($('[data-rs-row="seed1"] [data-rs-approve]'), null, 'no buttons after the decision');
  console.log('PASS refund settlement DOM (reception / accountant / financial manager): quick-actions row, case search + pick, searchable «مين اللي دفع», 4 channels (drawer list, reference, pocket custody), 3 timings from the server, reason + text required, «الأتعاب على مين؟» both, summary, numbers open the case, «ابعت للاعتماد» → file, done buttons, list (no approve for reception / accountant), «رجوع» + ✕, «حساب الطبيب» debts card (one line per debt, RX-303 refund + RX-189 void after payout, total toggles, links), custody repay + print, FM approve with a note.'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
