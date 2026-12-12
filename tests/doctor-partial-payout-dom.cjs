// ci:fast
// «صرف جزء من مستحقات الطبيب» (owner «نفّذ الصرف الجزئي للدكاترة», mockup docs/ui-references/mockups/doctor-partial-payout.html), REAL
// finance-controls.js + finance-doctors.js + finance-doctor-dues.js + swnw-print.js and the REAL accounting modal of finance-cash.js (its ✕).
// Every button of the change is clicked: «اصرف» (opens), the amount field, «كل المحدد», «كل النقدية الموجودة», «اطلب صرف …» (partial →
// financePayoutPartial; the full amount → the unchanged financePayoutInvoices), ✕, and «🖨 إيصال الصرف» (approved payouts only).
//   - the amount starts at the ticked total and follows it until typed; the side shows selected / cash of the chosen shift / max / the rest;
//   - refused in the screen (button disabled + red message): above the ticked invoices, above «المتاح حسب الرصيد», cash NET above the
//     drawer (withholding counted), no shift; the server still decides (it re-checks everything);
//   - the receipt is on the official paper (rule 7): no centre name in the title, lines with fee and part paid, amount in words, the rest due.
// Roles: the accountant / financial manager / GM / SA see «اصرف» when d.can_create (unchanged); reception has no «create» (no button).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 20) => new Promise((r) => setTimeout(r, ms));
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://x.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, d = w.document;
  const errors = []; w.addEventListener('error', (e) => errors.push(e.message));
  const inv = (id, ref, fee, status) => ({ invoice_id: id, reference: ref, date: '2026-12-0' + ref.slice(-1), fee, net: fee, collected: fee, dues_status: status, selectable: status === 'payable', source: 'reception', lines: [{ service_name: 'كشف باطنة' }] });
  const DUES = { invoices: [inv('a', 'RX-1201', 1000, 'payable'), inv('b', 'RX-1215', 1500, 'payable'), inv('c', 'RX-1230', 1500, 'payable'), inv('x', 'RX-1236', 600, 'waiting_patient')],
    uncovered: [], dues: { payable_total: 4000, waiting_total: 600, payable_now: 4000, pending_payouts: 0, available_now: 4000 } };
  const calls = { partial: [], full: [], cash: [], receipt: [] };
  let cashReply = { shift_id: 'sh1', register_name: 'خزينة الاستقبال الرئيسية', open: true, cash: 2450, reserved: 0, available: 2450 };
  w.SSMPDDb = { financeDoctorCommand: async () => ({}), financeDoctorDues: async () => JSON.parse(JSON.stringify(DUES)),
    financePayoutInvoices: async (...a) => { calls.full.push(a); return 'p-full'; },
    financePayoutPartial: async (...a) => { calls.partial.push(a); return 'p-part'; },
    financePayoutCash: async (s) => { calls.cash.push(s); return cashReply; },
    financePayoutReceipt: async (id) => { calls.receipt.push(id); if (id === 'bad') throw new Error('مش موجود'); return RECEIPT; } };
  const RECEIPT = { id: 'p1', reference: 'نقدي-04-12-2026', status: 'approved', method: 'cash', doctor_name: 'د. تجربة', department: 'الباطنة', gross: 2450, withheld: 0, net: 2450,
    created_at: '2026-12-04T13:00:00Z', reviewed_at: '2026-12-04T13:30:00Z', created_by_name: 'محاسب تجربة', reviewed_by_name: 'مدير مالي تجربة', register_name: 'خزينة الاستقبال الرئيسية',
    partial: { selected_total: 4000, amount: 2450, remaining: 1550 }, lines: [{ reference: 'RX-1201', service: 'كشف باطنة', fee: 1000, paid: 1000 }, { reference: 'RX-1215', service: 'كشف ومتابعة', fee: 1500, paid: 1450 }] };
  w.crypto.randomUUID = () => 'tok-' + Math.random().toString(16).slice(2);
  w.SSMPD_CONFIG = {}; const toasts = []; w.SSMPDToast = { show: (m) => toasts.push(m) };
  for (const f of ['assets/js/swnw-print.js', 'assets/js/finance/finance-controls.js', 'assets/js/finance/finance-doctors.js', 'assets/js/finance/finance-doctor-dues.js']) w.eval(fs.readFileSync(f, 'utf8'));
  // the REAL accounting modal (with its ✕) from finance-cash.js
  const FC = fs.readFileSync('assets/js/finance/finance-cash.js', 'utf8'), a0 = FC.indexOf('function modal(title,body,save,onSaved){'), a1 = FC.indexOf('\n}\n', a0) + 3;
  let reloads = 0;
  w.eval('(function(){var receptionInvoice=null,offset=0,tab=null,pages={};function token(){return crypto.randomUUID();}' + FC.slice(FC.indexOf('function note(e)'), FC.indexOf('\n', FC.indexOf('function note(e)'))) +
    'function esc(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});}function load(){window.__reloads=(window.__reloads||0)+1;return Promise.resolve();}' +
    FC.slice(a0, a1) + 'window.__modal=modal;})();');
  const esc = (v) => String(v == null ? '' : v).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = (v) => Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const field = (n, l, type, val, attrs) => '<label class="fc-field">' + l + '<input name="' + n + '" type="' + (type || 'text') + '" value="' + (val || '') + '" ' + (attrs || '') + '></label>';
  const select = (n, l, o) => '<label class="fc-field">' + l + '<select name="' + n + '">' + (o || []).map((x) => '<option value="' + x[0] + '">' + x[1] + '</option>').join('') + '</select></label>';
  const table = (hd, rows) => '<table><thead><tr>' + hd.map((x) => '<th>' + x + '</th>').join('') + '</tr></thead><tbody>' + rows.map((r) => '<tr>' + r.map((c) => '<td>' + c + '</td>').join('') + '</tr>').join('') + '</tbody></table>';
  const btn = (a, id, label) => '<button type="button" data-action="' + a + '" data-id="' + esc(id) + '">' + label + '</button>';
  const h = { esc, money, field, select, table, btn, stamp: (x) => x, modal: (t, b, s) => w.__modal(t, b, s) };
  const data = { today: '2026-12-04', can_create: true, me: 'u-acc', active_shifts: [{ id: 'sh1', register_name: 'خزينة الاستقبال الرئيسية' }], doctor_contracts: [{ doctor_key: 'D1', doctor_name: 'د. تجربة' }] };
  const ev = (el, type) => el.dispatchEvent(new w.Event(type, { bubbles: true }));
  async function openDues() {
    assert.equal(w.SSMPDFinanceControls.act('doctor-dues', 'D1', data, h), true, '«اصرف» opens'); await tick();
    const m = d.querySelector('.fc-modal'); assert.ok(m, 'modal open');
    const f = m.querySelector('form'), all = m.querySelector('[data-dues-all]'); all.checked = true; ev(all, 'change');
    return { m, f, q: (k) => m.querySelector('[data-pay-' + k + ']'), sub: m.querySelector('.fc-actions [type=submit]') };
  }
  // ---- 1) bank: starts at the ticked total, type less, the rest shows ----
  let { m, f, q, sub } = await openDues();
  assert.match(m.querySelector('.dd-pay h4').textContent, /المبلغ اللي هيتصرف دلوقتي/); assert.ok(m.querySelector('.modal-close'), '✕ present');
  assert.equal(q('amount').value, '4000.00', 'starts at the ticked total'); assert.equal(q('sel').textContent, '4,000.00'); assert.equal(q('max').textContent, '4,000.00'); assert.equal(q('left').textContent, '0.00');
  assert.equal(sub.textContent, 'اطلب صرف 4,000.00'); assert.equal(sub.disabled, false); assert.equal(q('cash-row').hidden, true, 'no cash row for bank');
  const one = m.querySelectorAll('[data-dues-row]')[2]; one.checked = false; ev(one, 'change'); assert.equal(q('amount').value, '2500.00', 'follows the ticks until typed');
  one.checked = true; ev(one, 'change');
  q('amount').value = '2450'; ev(q('amount'), 'input');
  assert.equal(q('left').textContent, '1,550.00'); assert.equal(sub.textContent, 'اطلب صرف 2,450.00'); assert.equal(q('err').hidden, true);
  assert.match(m.querySelector('[data-dues-sum]').textContent, /المصروف دلوقتي 2,450\.00 — ضريبة 0\.00 — استقطاع 0\.00 — الصافي للدكتور 2,450\.00 — الباقي مستحق 1,550\.00/);
  one.checked = false; ev(one, 'change'); assert.equal(q('amount').value, '2450', 'a typed amount stays'); one.checked = true; ev(one, 'change');
  // above the ticked invoices → red message + disabled
  q('amount').value = '4000.01'; ev(q('amount'), 'input');
  assert.equal(q('err').textContent, 'المبلغ أكبر من مجموع الفواتير المحددة (4,000.00)'); assert.equal(q('err').hidden, false); assert.equal(sub.disabled, true); assert.ok(q('amount').classList.contains('bad'));
  q('amount').value = ''; ev(q('amount'), 'input'); assert.equal(q('err').textContent, 'اكتب المبلغ اللي هيتصرف دلوقتي');
  // «كل المحدد» resets to the ticked total
  q('all').click(); assert.equal(q('amount').value, '4000.00'); assert.equal(q('err').hidden, true);
  q('amount').value = '2450'; ev(q('amount'), 'input');
  f.elements.reference.value = 'TRX-1';
  f.querySelector('[type=submit]').click(); await tick();
  assert.equal(calls.partial.length, 1, 'partial RPC'); assert.equal(calls.full.length, 0);
  const pa = calls.partial[0]; assert.deepEqual([pa[0], JSON.stringify(pa[1]), pa[2], pa[3], pa[4], pa[5], pa[6], pa[7]], ['D1', '["a","b","c"]', 2450, 0, 0, 'bank', null, 'TRX-1']);
  assert.equal(d.querySelector('.fc-modal'), null, 'closed after the request'); assert.equal(w.__reloads, 1, 'screen reloads');
  // ---- 2) the full amount keeps the old path exactly ----
  ({ m, f, q, sub } = await openDues()); f.elements.reference.value = 'TRX-2'; sub.click(); await tick();
  assert.equal(calls.full.length, 1, 'full amount → financePayoutInvoices'); assert.equal(calls.partial.length, 1); assert.equal(JSON.stringify(calls.full[0][1]), '["a","b","c"]');
  // ---- 3) cash: the drawer of the chosen shift; «كل النقدية الموجودة»; withholding counted ----
  ({ m, f, q, sub } = await openDues());
  f.elements.method.value = 'cash'; ev(f.elements.method, 'change'); await tick();
  assert.deepEqual(calls.cash, ['sh1'], 'cash of the chosen shift read'); assert.equal(q('cash-row').hidden, false);
  assert.equal(m.querySelector('[data-pay-cash-label]').textContent, 'النقدية الموجودة في خزينة الاستقبال الرئيسية'); assert.equal(q('cash-amt').textContent, '2,450.00');
  assert.equal(q('max').textContent, '2,450.00'); assert.equal(q('err').textContent, 'المبلغ أكبر من النقدية الموجودة في خزينة الاستقبال الرئيسية (2,450.00)'); assert.equal(sub.disabled, true);
  const cashChip = q('cash'); assert.equal(cashChip.hidden, false); assert.match(cashChip.textContent, /كل النقدية الموجودة 2,450\.00/);
  cashChip.click(); assert.equal(q('amount').value, '2450.00'); assert.equal(q('err').hidden, true); assert.equal(sub.disabled, false); assert.equal(q('left').textContent, '1,550.00');
  // 10% withheld: the NET leaves the drawer → up to 2,722.22 gross (net 2,450.00)
  f.elements.tax_pct.value = '10'; ev(f.elements.tax_pct, 'input'); assert.equal(q('max').textContent, '2,722.22');
  cashChip.click(); assert.equal(q('amount').value, '2722.22'); assert.equal(q('err').hidden, true);
  q('amount').value = '2722.23'; ev(q('amount'), 'input'); assert.match(q('err').textContent, /النقدية الموجودة/);
  f.elements.tax_pct.value = '0'; ev(f.elements.tax_pct, 'input'); cashChip.click();
  f.querySelector('[type=submit]').click(); await tick();
  const pc = calls.partial[1]; assert.deepEqual([pc[2], pc[5], pc[6]], [2450, 'cash', 'sh1']); assert.match(pc[7], /^نقدي-/);
  // ---- 4) above «المتاح حسب الرصيد»; a cash read error is shown ----
  DUES.dues.available_now = 3000; ({ m, f, q, sub } = await openDues());
  assert.equal(q('max').textContent, '3,000.00'); assert.equal(q('err').textContent, 'المبلغ أكبر من المتاح للصرف حسب رصيد الدكتور (3,000.00)'); assert.equal(sub.disabled, true);
  w.SSMPDDb.financePayoutCash = async () => { throw new Error('رفض'); };
  q('amount').value = '100'; ev(q('amount'), 'input'); f.elements.method.value = 'cash'; ev(f.elements.method, 'change'); await tick();
  assert.equal(q('err').textContent, 'تعذر قراءة النقدية الموجودة في الخزنة — رفض'); assert.equal(sub.disabled, true);
  // ✕ closes (rule 10)
  m.querySelector('.modal-close').click(); assert.equal(d.querySelector('.fc-modal'), null, '✕ closes');
  // ---- 5) receipt «🖨 إيصال الصرف» on the official paper ----
  const html = w.SSMPDDoctorDues.receiptHtml(RECEIPT);
  const cap = { html: '' }; w.open = () => ({ document: { open() {}, write(x) { cap.html += x; }, close() {}, images: [] }, focus() {}, print() {}, close() {} });
  assert.equal(w.SSMPDFinanceControls.act('doctor-payout-receipt', 'p1', data, h), true); await tick();
  assert.deepEqual(calls.receipt, ['p1']); const R = new JSDOM(cap.html).window.document;
  assert.match(cap.html, /swnw-official-letterhead/); assert.equal(R.querySelector('h2').textContent, 'إيصال صرف أتعاب طبيب'); assert.doesNotMatch(R.querySelector('h2').textContent, /سونو|Swnw/);
  const txt = R.body.textContent;
  for (const s of ['د. تجربة', 'الباطنة', 'محاسب تجربة', 'مدير مالي تجربة', 'خزينة الاستقبال الرئيسية', 'RX-1201', 'RX-1215', '1,450.00', 'إجمالي الفواتير المحددة 4,000.00', 'الباقي للدكتور (مستحق)', '1,550.00', 'صرف جزئي']) assert.ok(txt.includes(s), 'receipt shows ' + s);
  assert.ok(/ألفان وأربعمائة وخمسون/.test(txt), 'amount in words'); assert.ok(!/[٠-٩]/.test(txt), 'English digits'); assert.equal(html.length > 0, true);
  w.SSMPDFinanceControls.act('doctor-payout-receipt', 'bad', data, h); await tick(); assert.deepEqual(toasts, ['تعذر تجهيز الإيصال — مش موجود']);
  // the button in «تسويات الأتعاب»: approved payouts only
  const P = w.SSMPDFinanceControls.panel('doctors', Object.assign({}, data, { can_review: true, doctor_allocations: [], doctor_balances: [], doctor_payouts: [
    { id: 'p1', doctor_key: 'D1', gross: 2450, withheld: 0, reference: 'R', status: 'approved', created_by: 'u-acc' }, { id: 'p2', doctor_key: 'D1', gross: 50, withheld: 0, reference: 'R2', status: 'pending', created_by: 'u-acc' }] }), h);
  const PD = new JSDOM('<div>' + P + '</div>').window.document;
  assert.deepEqual([...PD.querySelectorAll('[data-action="doctor-payout-receipt"]')].map((b) => [b.dataset.id, b.textContent]), [['p1', '🖨 إيصال الصرف']], 'receipt only for the approved payout');
  // ---- 6) no partial RPC (older build) → the popup is exactly the old one ----
  delete w.SSMPDDb.financePayoutPartial; DUES.dues.available_now = 4000; ({ m, f, q, sub } = await openDues());
  assert.equal(m.querySelector('[data-pay]'), null, 'no amount field without the RPC'); assert.equal(sub.textContent, 'حفظ'); m.querySelector('.modal-close').click();
  assert.deepEqual(errors, []);
  console.log('doctor-partial-payout-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
