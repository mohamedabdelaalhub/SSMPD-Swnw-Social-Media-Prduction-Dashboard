// ci:fast
// «＋ رصيد افتتاحي لمورد» in الحسابات ← الموردين (owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد), mig 20261216830000).
// REAL finance-suppliers.js + the REAL helpers/modal of finance-cash.js (its ✕, «حفظ» renamed «ابعت للمراجعة»).
// Every button of the change is clicked by the role that uses it:
//   - accountant (create, no review): sees the button and the real balances (not «للمراجع»), fills the form, «ابعت للمراجعة»
//     → financeSupplierCommand('request', {kind:'supplier_opening', …}); ✕ closes without sending; no «مراجعة» on his own request;
//   - financial manager (review): «مراجعة» on someone else's opening → its own review modal → financeSupplierCommand('review', …);
//   - no create (e.g. page manager): no button.
// The older «مرتجع أو تحصيل من مورد» modal no longer offers the opening kind; a supplier with an opening in progress is not offered again.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict'), { webcrypto } = require('crypto');
const tick = () => new Promise((r) => setTimeout(r, 10));
(async () => {
  const dom = new JSDOM('<main id="root"></main>', { url: 'https://x.test/', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  const errors = []; w.addEventListener('error', (e) => errors.push(e.message));
  Object.defineProperty(w, 'crypto', { value: webcrypto });
  const calls = []; let fail = null;
  w.SSMPDToast = { show: () => {} };
  w.SSMPDFinanceControls = { panel: (t) => 'prior:' + t, act: () => false, due: 1 };
  w.SSMPDDb = { financeSupplierCommand: async (...a) => { calls.push(JSON.parse(JSON.stringify(a))); if (fail) { const e = fail; fail = null; throw e; } return 'id-1'; },
    financeSnapshot: async () => ({}) };
  w.eval(fs.readFileSync('assets/js/finance/finance-suppliers.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/finance/finance-cash.js', 'utf8'));
  const h = w.SSMPDFinanceCash.helpers, C = w.SSMPDFinanceControls, q = (s) => d.querySelector(s);
  assert.equal(C.panel('reports', {}, h), 'prior:reports', 'other tabs untouched');
  const sup = [{ id: 's1', name: 'مورد تجربة 1', balance: 1250.5 }, { id: 's2', name: 'مورد تجربة <2>', balance: -400 }, { id: 's3', name: 'مورد تجربة 3', balance: 0 }];
  const acc = { me: 'u-acc', can_create: true, can_review: false, suppliers: sup,
    supplier_actions: [{ id: 'o1', kind: 'supplier_opening', supplier_id: 's3', amount: 900, reference: 'كشف-12', note: 'رصيد افتتاحي', status: 'pending', created_by: 'u-acc',
      payload: { direction: 'payable', as_of: '2026-11-30' } }] };
  const show = (data) => { const root = q('#root'); root.innerHTML = C.panel('suppliers', data, h); return root; };

  // ---- accountant: button, real balances, own request without «مراجعة» ----
  let root = show(acc);
  const btn = root.querySelector('[data-fin-action="supplier-opening"]');
  assert.ok(btn, 'button shows for can_create'); assert.equal(btn.textContent, '＋ رصيد افتتاحي لمورد');
  assert.equal(btn.parentElement, root.querySelector('[data-fin-action="supplier-action"]').parentElement, 'next to the existing supplier buttons');
  const balances = Array.from(root.querySelectorAll('table')[0].querySelectorAll('tbody tr')).map((tr) => tr.children[1].textContent);
  assert.deepEqual(balances, [h.money(1250.5), h.money(-400), h.money(0)], 'the accountant sees the numbers the server now sends');
  assert.ok(!root.textContent.includes('للمراجع'));
  assert.ok(root.innerHTML.includes('مورد تجربة &lt;2&gt;'), 'names escaped');
  const reqRow = Array.from(root.querySelectorAll('table')).at(-1).querySelector('tbody tr').children;
  assert.equal(reqRow[0].textContent, 'رصيد افتتاحي'); assert.equal(reqRow[3].textContent, 'كشف-12');
  assert.equal(reqRow[4].textContent, 'علينا للمورد — لحد 2026-11-30'); assert.equal(reqRow[5].textContent, 'قيد المراجعة');
  assert.equal(reqRow[6].textContent, '—', 'no «مراجعة» for the creator');
  // a balance the server withholds still reads «للمراجع» (no create, no review)
  root = show({ me: 'u-pm', can_create: false, can_review: false, suppliers: [{ id: 's1', name: 'مورد تجربة 1' }], supplier_actions: [] });
  assert.equal(root.querySelector('[data-fin-action="supplier-opening"]'), null, 'no button without create');
  assert.ok(root.textContent.includes('للمراجع'));

  // ---- the form: fields in order, hint, «ابعت للمراجعة», ✕ ----
  assert.equal(C.act('supplier-opening', '', acc, h), true); await tick();
  let m = q('.fc-modal'); assert.ok(m, 'modal open'); assert.equal(m.querySelector('h3').textContent, 'رصيد افتتاحي لمورد');
  const labels = Array.from(m.querySelectorAll('label.fc-field')).map((l) => l.firstChild.textContent);
  assert.deepEqual(labels, ['المورد', 'الرصيد ده', 'المبلغ بالجنيه', 'الرصيد لحد تاريخ', 'رقم المستند (كشف حساب المورد أو فاتورة)', 'ملاحظة']);
  let f = m.querySelector('form');
  assert.deepEqual(Array.from(f.elements.supplier_id.options).map((o) => o.value), ['', 's1', 's2'], 'the supplier with an opening in progress is not offered');
  assert.deepEqual(Array.from(f.elements.direction.options).slice(1).map((o) => [o.value, o.textContent]), [['payable', 'علينا للمورد'], ['receivable', 'لينا عند المورد']]);
  assert.ok(f.elements.reference.required, 'document number required'); assert.ok(!f.elements.note.required, 'note optional');
  assert.ok(f.elements.amount.required && f.elements.as_of.required);
  assert.equal(f.elements.as_of.getAttribute('max'), f.elements.as_of.value, 'today at most, today by default');
  assert.equal(m.querySelector('[data-opening-hint]').textContent, 'الرصيد مش بيتحسب غير بعد ما شخص تاني يعتمده.');
  const send = m.querySelector('.fc-actions [type=submit]'); assert.equal(send.textContent, 'ابعت للمراجعة');
  m.querySelector('.modal-close').click(); assert.equal(q('.fc-modal'), null, '✕ closes'); assert.equal(calls.length, 0, '✕ sends nothing');

  // ---- submit (an error first stays in the modal) ----
  C.act('supplier-opening', '', acc, h); await tick(); m = q('.fc-modal'); f = m.querySelector('form');
  f.elements.supplier_id.value = 's2'; f.elements.direction.value = 'receivable'; f.elements.amount.value = '400';
  f.elements.as_of.value = '2026-11-30'; f.elements.reference.value = '  فاتورة-77  ';
  fail = new Error('للمورد ده رصيد افتتاحي متسجل قبل كده — رصيد واحد بس لكل مورد');
  m.querySelector('.fc-actions [type=submit]').click(); await tick();
  assert.ok(q('.fc-modal'), 'stays open on a refusal'); assert.match(m.querySelector('[data-fc-status]').textContent, /رصيد واحد بس لكل مورد/);
  m.querySelector('.fc-actions [type=submit]').click(); await tick();
  assert.equal(calls.length, 2); const [act1, pay1, key1] = calls[1];
  assert.equal(act1, 'request');
  assert.deepEqual(pay1, { kind: 'supplier_opening', supplier_id: 's2', direction: 'receivable', amount: 400, as_of: '2026-11-30', reference: 'فاتورة-77', note: '' });
  assert.equal(key1, calls[0][2], 'the same token on retry'); assert.equal(q('.fc-modal'), null, 'closes after sending');

  // ---- the older supplier-action modal does not offer the opening kind ----
  C.act('supplier-action', '', acc, h); await tick();
  assert.equal(q('.fc-modal [name="kind"] option[value="supplier_opening"]'), null); q('.fc-modal .modal-close').click();

  // ---- financial manager: «مراجعة» → its modal → review ----
  const fm = Object.assign({}, acc, { me: 'u-fm', can_review: true });
  root = show(fm);
  const rev = root.querySelector('[data-fin-action="supplier-opening-review"]'); assert.ok(rev, '«مراجعة» for a reviewer'); assert.equal(rev.textContent, 'مراجعة'); assert.equal(rev.dataset.id, 'o1');
  assert.equal(root.querySelector('[data-fin-action="supplier-review"]'), null, 'not the generic supplier review');
  assert.equal(C.act('supplier-opening-review', 'o1', fm, h), true); await tick(); m = q('.fc-modal');
  assert.equal(m.querySelector('h3').textContent, 'مراجعة رصيد افتتاحي لمورد');
  const info = m.querySelector('[data-opening-info]').textContent;
  for (const s of ['مورد تجربة 3', 'علينا للمورد', h.money(900), '2026-11-30', 'كشف-12', 'مدين 3199 / دائن 2111', 'الرفض مالوش أي أثر']) assert.ok(info.includes(s), s);
  f = m.querySelector('form');
  assert.deepEqual(Array.from(f.elements.approval.options).slice(1).map((o) => o.textContent), ['اعتماد', 'رفض']);
  assert.equal(Array.from(m.querySelectorAll('label.fc-field')).map((l) => l.firstChild.textContent).join('|'), 'القرار|سبب القرار');
  f.elements.approval.value = 'yes'; f.elements.note.value = 'مطابق لكشف المورد';
  m.querySelector('.fc-actions [type=submit]').click(); await tick();
  assert.deepEqual(calls.at(-1).slice(0, 2), ['review', { id: 'o1', approve: true, note: 'مطابق لكشف المورد' }]);
  // receivable shows the reverse entry; reject sends approve:false
  const fm2 = Object.assign({}, fm, { supplier_actions: [Object.assign({}, acc.supplier_actions[0], { created_by: 'u-acc', payload: { direction: 'receivable', as_of: '2026-11-30', note: 'من كشف نوفمبر' } })] });
  C.act('supplier-opening-review', 'o1', fm2, h); await tick(); m = q('.fc-modal');
  assert.ok(m.textContent.includes('مدين 2111 / دائن 3199') && m.textContent.includes('من كشف نوفمبر'));
  f = m.querySelector('form'); f.elements.approval.value = 'no'; f.elements.note.value = 'المستند مش واضح';
  m.querySelector('.fc-actions [type=submit]').click(); await tick();
  assert.deepEqual(calls.at(-1).slice(0, 2), ['review', { id: 'o1', approve: false, note: 'المستند مش واضح' }]);
  // a reviewer who created it gets no button
  root = show(Object.assign({}, fm, { me: 'u-acc' }));
  assert.equal(root.querySelector('[data-fin-action="supplier-opening-review"]'), null, 'the creator never gets «مراجعة»');

  // ---- labels elsewhere ----
  const inbox = fs.readFileSync('assets/js/today/today-review-inbox.js', 'utf8'), details = fs.readFileSync('assets/js/today/today-review-details.js', 'utf8');
  assert.match(inbox, /supplier_opening: 'رصيد افتتاحي لمورد'/); assert.match(details, /supplier_opening/);
  assert.match(fs.readFileSync('assets/js/finance/finance-labels.js', 'utf8'), /supplier_opening:'رصيد افتتاحي لمورد'/);
  assert.deepEqual(errors, []);
  w.close(); console.log('PASS supplier opening balance DOM: button for create only, real balances for the accountant, form order + ✕ + «ابعت للمراجعة», request/review payloads, no review for the creator, labels.');
})().catch((e) => { console.error(e); process.exit(1); });
