// ci:fast
// «طلب سداد مورد»: the employee sees that an invoice is already paid BEFORE he fills the form (owner 2026-12-24). Pressed as the accountant with the REAL
// RPC bodies (tests/fixtures/supplier-pay-stand.cjs + 20261224150000 + 20261224380000): the red alert with the old cash payment, «غالبًا اتسددت» on the line
// with the button to the existing link window, the earlier refusal and its reason, a waiting request, «ابعت للاعتماد» off with the reason exactly when the
// server refuses; and the same screen on a server without the new keys. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('jsdom'), { PGlite } = require('@electric-sql/pglite'), { STAND, U } = require('./fixtures/supplier-pay-stand.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), tick = (ms = 80) => new Promise(r => setTimeout(r, ms));
const DATA = `insert into public.inventory_suppliers(id, name) values ('${U(43)}','مورد مثال'),('${U(44)}','مورد مبلغين'),('${U(45)}','مورد عادي'),('${U(46)}','مورد من غير فواتير');
  insert into clinic_finance.supplier_receipts(id, supplier_id, reference, invoice_date, total, order_id, payload, created_by, token) values ('${U(55)}','${U(43)}','EX-101','2026-12-02',1200,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(56)}','${U(44)}','EX-201','2026-12-02',700,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(57)}','${U(44)}','EX-202','2026-12-03',700,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(58)}','${U(45)}','EX-301','2026-12-03',900,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid()),('${U(59)}','${U(45)}','EX-302','2026-12-04',100,gen_random_uuid(),'{}','${U(3)}',gen_random_uuid());
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values ('${U(43)}',1200,'فاتورة'),('${U(44)}',1400,'فواتير'),('${U(45)}',1000,'فواتير');
  -- paid in cash, never linked: 23:30 UTC is already the next day in Cairo
  insert into clinic_finance.supplier_actions(id, kind, supplier_id, amount, method, reference, note, payload, token, created_by, status, created_at, reviewed_at) values
    ('${U(61)}','supplier_payment','${U(43)}',1200,'cash','CASH-7','x','{"kind":"supplier_payment","invoices":[]}',gen_random_uuid(),'${U(3)}','approved','2026-12-04 23:30+00','2026-12-04 23:30+00'),
    ('${U(62)}','supplier_payment','${U(44)}',700,'bank','TRX-9','x','{"kind":"supplier_payment","invoices":[]}',gen_random_uuid(),'${U(3)}','approved','2026-12-05 10:00+00','2026-12-05 10:00+00'),
    ('${U(63)}','supplier_payment','${U(43)}',1200,'bank','TRX-R','x','{"kind":"supplier_payment","invoices":[]}',gen_random_uuid(),'${U(3)}','rejected','2026-12-21 10:00+00','2026-12-21 12:00+00');
  update clinic_finance.supplier_actions set review_note='<b>اتدفعت كاش</b>' where id='${U(63)}';
  insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, amount, created_by) values ('${U(63)}','${U(55)}',1200,'${U(3)}');`;
(async () => {
  const db = new PGlite(); for (const s of [STAND, R('supabase/migrations/20261224150000_supplier_pay_review_window.sql'), DATA]) await db.exec(s);
  let who = 3, calls = [];
  const rpc = async (fn, a) => { calls.push(a.p_action); await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [U(900 + who)]); try { return { data: (await db.query(`select public.${fn}($1,$2::jsonb) r`, [a.p_action, JSON.stringify(a.p || {})])).rows[0].r, error: null }; } catch (e) { return { data: null, error: { message: e.message } }; } };
  const w = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', url: 'https://example.test/' }).window, d = w.document, help = [];
  w.SSMPDDb = { client: { rpc } }; w.SSMPDDashboardHelp = { open: id => help.push(id) }; w.SSMPDFinanceControls = { panel: () => '', act: () => false };
  w.eval(R('assets/js/money-format.js')); w.eval(R('assets/js/finance/finance-supplier-pay.js'));
  const box = () => d.querySelector('.spay-back .sinv'), q = s => box().querySelector(s), txt = s => (q(s) ? q(s).textContent : '').replace(/\u00a0/g, ' ');
  const type = (s, v, ev = 'input') => { q(s).value = v; q(s).dispatchEvent(new w.Event(ev)); };
  const open = async n => { w.SSMPDSupplierPay.openPay(); await tick(); type('[data-sup]', U(n), 'change'); await tick(120); };
  const server = async (n, amount) => { const r = await rpc('clinic_finance_supplier_pay', { p_action: 'request', p: { supplier_id: U(n), mode: 'amount', amount, method: 'bank', reference: 'S-' + n + amount, note: 'تجربة', token: U(8000 + n) } }); return r.error && r.error.message; };

  // ---------- a server without 20261224380000: what the old keys tell is on the screen already ----------
  await open(43); assert.match(txt('[data-paid-alert]'), /المورد ده مالوش حاجة عندنا دلوقتي/); assert.match(txt('[data-flag]'), /غالبًا اتسددت يوم 05\/12\/2026/); assert.equal(q('[data-req]'), null); assert.equal(q('[data-send]').disabled, true);
  await db.exec(R('supabase/migrations/20261224380000_supplier_pay_earlier_requests.sql'));

  // ---------- the real case: paid in cash, not linked, refused once ----------
  await open(43);
  const al = txt('[data-paid-alert]'); assert.match(al, /رصيده عندنا 0\.00، والفواتير المفتوحة 1,200\.00/); assert.match(txt('[data-paid-old]'), /05\/12\/2026 · 1,200\.00 · نقدي · CASH-7/, 'when, how much, how');
  assert.ok(q('[data-paid-alert]').compareDocumentPosition(q('[data-mode]')) & 4, 'above the form'); q('[data-spay-how]').click(); assert.deepEqual(help, ['supplier-pay-by-invoice']);
  const line = txt('[data-flag="' + U(55) + '"]'); assert.match(line, /EX-101.*الباقي عليها 1,200\.00/); assert.match(line, /غالبًا اتسددت يوم 05\/12\/2026 — الدفعة مش مربوطة بالفاتورة/); assert.match(line, /اتطلب سدادها يوم 21\/12\/2026 واترفض: <b>اتدفعت كاش<\/b>/, 'the reason, as text');
  assert.equal(q('[data-flag] b b'), null, 'escaped');
  // off before anything is typed, whatever is typed, in both ways of asking; the server says the same
  assert.equal(q('[data-send]').disabled, true); assert.match(txt('[data-err]'), /مش هينفع يتبعت: المورد ده مالوش حاجة عندنا دلوقتي/); assert.equal(q('[data-send]').getAttribute('aria-describedby'), q('[data-err]').id);
  type('[data-pay-amt]', '500'); await tick(400); assert.equal(q('[data-send]').disabled, true); assert.match(await server(43, 500), /يتجاوز رصيد المورد/);
  // nothing is hidden: the tiles, the old warning, the old list, the invoice in the picker
  assert.equal(txt('[data-t-before]'), '1,200.00'); assert.ok(q('[data-unlinked-warn]')); assert.match(box().textContent, /سداد قديم غير مربوط/);
  q('[data-mode="pick"]').click(); assert.match(txt('[data-pick]'), /غالبًا اتسددت/); assert.match(txt('[data-pick]'), /واترفض/); assert.equal(q('[data-send]').disabled, true);
  // the button on the line → the existing link window, the invoice ticked; saving it closes the invoice
  q('[data-pick] [data-link]').click(); await tick(); assert.match(box().querySelector('h3').textContent, /ربط سداد قديم/); assert.equal(q('[data-chk]').checked, true); assert.equal(q('[data-amt]').value, '1200.00');
  q('[data-back]').click(); await tick(120); assert.match(box().querySelector('h3').textContent, /طلب سداد مورد/, 'رجوع'); q('[data-flag] [data-link]').click(); await tick(); q('[data-save]').click(); await tick(150);
  assert.equal(q('[data-paid-alert]'), null); assert.equal(q('[data-flags]'), null); assert.match(txt('[data-err]'), /مفيش فواتير مفتوحة للمورد ده/); assert.equal(q('[data-send]').disabled, true);

  // ---------- one payment, two invoices of the same amount: no «غالبًا»; the balance covers one ----------
  await open(44); assert.match(txt('[data-paid-alert]'), /المتاح من رصيد المورد 700\.00 بس/); assert.equal(box().querySelectorAll('[data-flags] [data-guess="many"]').length, 2); assert.ok(!/غالبًا اتسددت/.test(box().textContent));
  assert.equal(q('[data-send]').disabled, false); type('[data-pay-amt]', '700.01'); await tick(400); assert.equal(q('[data-send]').disabled, true); assert.match(txt('[data-err]'), /المتاح من رصيد المورد 700\.00 بس/); assert.match(await server(44, 700.01), /ناقص 0\.01/);
  type('[data-pay-amt]', '700'); await tick(400); assert.equal(q('[data-send]').disabled, false, 'exactly what is free'); assert.equal(txt('[data-err]'), '', 'the reason goes away');

  // ---------- an ordinary supplier: nothing new on the screen; then waiting requests ----------
  await open(45); assert.equal(q('[data-paid-alert]'), null); assert.equal(q('[data-flags]'), null); assert.equal(q('[data-send]').disabled, false);
  type('[data-pay-amt]', '950'); await tick(400); type('[data-ref]', 'TRX-11'); type('[data-note]', 'تجربة'); q('[data-send]').click(); await tick(200); assert.match(box().textContent, /اتبعت للاعتماد — 950\.00/);
  await open(45); assert.match(txt('[data-held="' + U(58) + '"]'), /EX-301.*فيه طلب مستني الاعتماد: 900\.00/, 'an invoice wholly held is named'); assert.match(txt('[data-flag="' + U(59) + '"]'), /الباقي عليها 50\.00.*فيه طلب مستني الاعتماد: 50\.00/);
  assert.equal(q('[data-paid-alert]'), null, 'what is open is covered'); assert.equal(q('[data-send]').disabled, false); q('[data-mode="pick"]').click(); assert.ok(q('[data-part-pick] [data-held]')); assert.equal(box().querySelectorAll('[data-pick]').length, 1, 'a held one cannot be picked');
  // a refusal of another kind from the server: the button comes back, the message stays
  await db.exec(`update public.inventory_suppliers set active=false where id='${U(45)}'`); q('[data-mode="amount"]').click(); type('[data-pay-amt]', '10'); await tick(400); type('[data-ref]', 'TRX-12'); type('[data-note]', 'تجربة'); q('[data-send]').click(); await tick(200);
  assert.match(txt('[data-err]'), /اختار المورد/); assert.equal(q('[data-send]').disabled, false);
  await open(46); assert.match(txt('[data-err]'), /مفيش فواتير مفتوحة/); assert.ok(!/[٠-٩]/.test(box().textContent)); q('[data-spay-close]').click(); assert.equal(box(), null, '✕');
  console.log('PASS supplier-pay-already-paid-dom'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
