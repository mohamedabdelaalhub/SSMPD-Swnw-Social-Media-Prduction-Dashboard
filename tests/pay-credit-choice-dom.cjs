// ci:fast
// 20261224470000 in «طلب سداد مورد», with the REAL functions (PGlite) and the real roles: a maintenance invoice recorded «آجل على المورد» is in the list by its
// name, a part of it is sent, the financial manager approves, what is left goes down everywhere and the printed voucher names it. Invented data.
const { JSDOM } = require('jsdom'), fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { stand, U } = require('./fixtures/pay-credit-choice-stand.cjs');
const tick = (ms = 150) => new Promise(r => setTimeout(r, ms)), rd = f => fs.readFileSync('assets/js/' + f, 'utf8');
(async () => {
  const db = await stand(new PGlite()); await db.exec(fs.readFileSync('supabase/migrations/20261224470000_pay_credit_choice.sql', 'utf8')); await db.exec('update public.admins set user_id = id');
  const ACC = U(1), FM = U(2), SUP = U(12); let me = ACC;
  const as = async (who, fn, a, p) => { await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [who]); return (await db.query(`select public.${fn}($1, $2::jsonb) r`, [a, JSON.stringify(p || {})])).rows[0].r; };
  const c = await as(ACC, 'clinic_finance_asset_choice', 'request', { choice: 'expense', funding: 'supplier', supplier_id: SUP, supplier_ref: 'T-310', name: 'صيانة <i>تجربة</i>', cost: 900, expense_account: '5123', token: U(800) });
  await as(FM, 'clinic_finance_asset_choice', 'review', { id: c.id, approve: true, note: 'معتمد' });
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', url: 'https://example.test/' }), w = dom.window, d = w.document, printed = [];
  w.SSMPDDb = { client: { rpc: async (fn, a) => { try { return { data: await as(me, fn, a.p_action, a.p), error: null }; } catch (e) { return { data: null, error: { message: e.message } }; } } } };
  w.eval(rd('money-format.js')); w.eval(rd('swnw-print.js')); w.SSMPDPrint.blank = () => ({ document: { body: {} } }); w.SSMPDPrint.open = h => printed.push(h);
  w.SSMPDFinanceControls = { panel: () => '', act: () => false, due: () => 0 }; for (const f of ['finance-supplier-invoices', 'finance-supplier-pay', 'finance-supplier-return']) w.eval(rd('finance/' + f + '.js'));
  const h = { btn: (a, id, t) => '<button data-fin-action="' + a + '">' + t + '</button>' }, box = () => d.querySelector('.spay-back .sinv'), $ = s => box().querySelector(s), ev = (el, t) => el.dispatchEvent(new w.Event(t));
  const open = async () => { w.SSMPDFinanceControls.act('supplier-pay', '', { can_create: true }, h); await tick(); const s = $('[data-sup]'); s.value = SUP; ev(s, 'change'); await tick(); $('[data-mode="pick"]').click(); };
  await open(); let line = $('[data-pick="' + c.id + '"]'); assert.ok(line, 'it is in the list'); assert.match(line.textContent, /صيانة <i>تجربة<\/i> — فاتورة T-310/, 'by its name, escaped'); assert.match(line.textContent, /900\.00/); assert.equal(line.querySelector('i'), null);
  line.querySelector('[data-chk]').checked = true; ev(line.querySelector('[data-chk]'), 'change'); line.querySelector('[data-amt]').value = '350'; ev(line.querySelector('[data-amt]'), 'input');
  $('[data-ref]').value = 'TRX-1'; $('[data-note]').value = 'دفعة من الصيانة'; $('[data-send]').click(); await tick(300); assert.match(box().textContent, /اتبعت للاعتماد — 350\.00/); $('[data-spay-done]').click();
  await open(); assert.match($('[data-pick="' + c.id + '"]').textContent, /550\.00/, 'the waiting part is held'); assert.match($('[data-flag="' + c.id + '"]').textContent, /طلب مستني الاعتماد/); $('[data-spay-close]').click();
  const act = (await db.query('select action_id id from clinic_finance.supplier_payment_invoices where choice_id = $1', [c.id])).rows[0].id;
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [FM]); await db.query('select public.clinic_finance_supplier_command($1, $2::jsonb, gen_random_uuid())', ['review', JSON.stringify({ id: act, approve: true, note: 'معتمد' })]);
  await open(); assert.match($('[data-pick="' + c.id + '"]').textContent, /550\.00/); $('[data-spay-close]').click();
  w.SSMPDSupplierInvoices.open(); await tick(); const s = d.querySelector('.sinv [data-sinv-supplier]'); s.value = SUP; ev(s, 'change'); d.querySelector('.sinv [data-sinv-statement]').click(); await tick(250);
  assert.match(d.querySelector('.sinv').textContent, /سداد على فواتير صيانة <i>تجربة<\/i> — فاتورة T-310/); d.querySelector('.sinv [data-print-sp]').click(); await tick(250);
  assert.ok(printed.some(p => p.includes('صيانة &lt;i&gt;تجربة&lt;/i&gt; — فاتورة T-310') && p.includes('350.00')), 'the voucher names it'); assert.ok(!printed.some(p => p.includes('غير مربوطة بفاتورة')));
  console.log('PASS pay-credit-choice-dom: listed by name, part of it sent, held, approved, statement and voucher'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
