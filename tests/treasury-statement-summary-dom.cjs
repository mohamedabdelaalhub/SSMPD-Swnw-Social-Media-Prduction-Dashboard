// ci:fast
// «ملخص الفترة» in «كشف الخزينة» (owner 2026-12-04): REAL finance-account-statements.js as the financial manager (the statement RPC needs
// clinic_finance review — reception never gets the button). Screen + print + Excel show: all the income together (cash collections +
// Visa + InstaPay), a total per payment method and per movement type, and what was paid out of this treasury — or «الخزنة دي مش مسموح
// الصرف منها» for a collection-only register (operation_mode 'receive'). Handover / transfers are neither income nor spending. The cash
// cards / rows / «غير نقدي» sheet stay as they were. New «القسم» column. More than one page → the summary covers every page. ✕ closes.
const fs = require('fs'), assert = require('assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const enc = (r, c) => { let s = '', n = c + 1; while (n) { const m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); } return s + (r + 1); };
const dec = (a) => { const m = /^([A-Z]+)(\d+)$/.exec(a); let c = 0; for (const ch of m[1]) c = c * 26 + ch.charCodeAt(0) - 64; return { r: Number(m[2]) - 1, c: c - 1 }; };
const tick = () => new Promise((r) => setImmediate(r));
const row = (i, o) => Object.assign({ serial: i, business_date: '2026-12-03', event_no: 500 + i, entry_id: 'e' + i, reference: 'R-' + i, account: '0102010104', account_name: 'خزينة مازن', counterpart: 'إيرادات',
  created_at: '2026-12-03T08:' + String(10 + i).padStart(2, '0') + ':00Z', debit: 0, credit: 0, balance: 0, actor_name: 'مازن', register_name: 'خزينة مازن', branch: 'حدائق الأهرام' }, o);
// Mazen 0102010104 on 2026-12-03: cash 2,500 + 1,650 = 4,150, a shift expense 100 (the allowed exception), handover 3,850 to the main treasury
const MAZEN = [
  row(1, { source: 'reception_invoice_payment', description: 'تحصيل كشف', debit: 2500, payment_method: 'cash', patient_name: 'مريض تجريبي 1', department_names: 'الباطنة', doctor_names: 'د. سامي', service_names: 'كشف باطنة' }),
  row(2, { source: 'reception_invoice_payment', description: 'تحصيل سونار', debit: 1650, payment_method: 'cash', patient_name: 'مريض تجريبي 2', department_names: 'الأشعة', doctor_names: 'د. هالة', service_names: 'سونار' }),
  row(3, { source: 'shift_expense', description: 'مياه', credit: 100, recipient: 'محل تجريبي' }),
  row(4, { source: 'shift_handover', description: 'تسليم خزينة SHIFT-11111111-1111-1111-1111-111111111111-22222222-2222-2222-2222-222222222222', credit: 3850 })];
const MAIN = [
  row(1, { source: 'treasury_transfer_in', description: 'استلام من خزينة مازن', debit: 3850 }),
  row(2, { source: 'cash_voucher', description: 'سند قبض من صاحب المركز', debit: 1000 }),
  row(3, { source: 'cash_voucher', description: 'كهربا', credit: 700 }),
  row(4, { source: 'advance_paid', description: 'سلفة موظف', credit: 300 }),
  row(5, { source: 'shift_expense', description: 'أدوات نظافة', credit: 50 }),
  row(6, { source: 'deposit', description: 'إيداع بنك', credit: 2000 })];
async function open(regs, pick, rowsFor, ncFor) {
  const dom = new JSDOM('<form class="fc-filters"><input name="from" value="2026-12-03"><input name="to" value="2026-12-03"></form>', { runScripts: 'outside-only', url: 'https://fixture.invalid' }), w = dom.window, d = w.document;
  Object.defineProperty(w, 'crypto', { value: webcrypto });
  const out = { w, d, written: null, printed: '', calls: [] };
  w.XLSX = { utils: {
    aoa_to_sheet: (rows) => { const ws = {}; let maxC = 0; rows.forEach((r, i) => r.forEach((v, c) => { if (v == null || v === '') return; ws[enc(i, c)] = typeof v === 'number' ? { t: 'n', v } : { t: 's', v: String(v) }; maxC = Math.max(maxC, c); })); ws['!ref'] = 'A1:' + enc(rows.length - 1, maxC); return ws; },
    decode_cell: dec, encode_cell: (o) => enc(o.r, o.c), book_new: () => ({ SheetNames: [], Sheets: {} }), book_append_sheet: (wb, ws, name) => { wb.SheetNames.push(name); wb.Sheets[name] = ws; } },
    writeFile: (wb, name) => { out.written = { wb, name }; } };
  w.SSMPDToast = { show: () => {} }; w.SSMPDFinanceControls = { panel: () => '', act: () => false }; w.SSMPDLedgerEditor = { ledger: () => '' };
  w.open = () => ({ document: { write: (x) => { out.printed = x; }, close() {} }, print() {} });
  // the financial manager's finance snapshot (registers = to_jsonb(clinic_finance.registers): operation_mode / treasury_kind)
  const data = { me: 'fm', role: 'financial_manager', can_create: true, can_review: true, finance_accounts: [], registers: regs, active_shifts: [] };
  w.SSMPDDb = { financeAccountStatement: async (code, from, to, children, reg, offset, limit) => {
    out.calls.push([reg, offset, limit]); const all = rowsFor(reg);
    const debit = all.reduce((t, r) => t + r.debit, 0), credit = all.reduce((t, r) => t + r.credit, 0);
    return { code: '0102010104', name: 'خزينة', register_name: regs.find((r) => r.id === reg).name, from, to, count: all.length, opening: 0, debit, credit, closing: debit - credit, asof: 7, offset, rows: all.slice(offset, offset + limit), noncash: ncFor(reg) }; } };
  for (const p of ['finance/finance-treasury', 'finance/finance-account-statements', 'finance/finance-cash']) w.eval(fs.readFileSync('assets/js/' + p + '.js', 'utf8'));
  w.SSMPDFinanceControls.act('treasury-statement', '', data, w.SSMPDFinanceCash.helpers); for (let i = 0; i < 4; i++) await tick();
  if (pick) { const f = d.querySelector('form.fas-filters'); f.elements.register.value = pick; f.dispatchEvent(new w.Event('submit', { cancelable: true })); for (let i = 0; i < 8; i++) await tick(); }
  return out;
}
const lines = (el) => [...el.querySelectorAll('.fas-dl-row:not(.fas-dl-head)')].map((r) => [...r.children].map((c) => c.textContent));
const noArabicDigits = (s, what) => assert.ok(!/[٠-٩]/.test(s), 'English digits only: ' + what);
(async () => {
  const regs = [{ id: 'main', account_code: '0102010101', treasury_kind: 'main', operation_mode: 'both', name: 'الخزينة الرئيسية' },
    { id: 'mazen', account_code: '0102010104', treasury_kind: 'collection', operation_mode: 'receive', name: 'خزينة مازن' }];
  const NC = { count: 2, total: 2000, totals: { pos: 1000, instapay: 1000 }, rows: [{ created_at: '2026-12-03T09:00:00Z', payment_method: 'pos', patient_name: 'مريض تجريبي 3', doctor_names: 'د. سامي', service_names: 'كشف', amount: 1000, reference: 'POS-1' },
    { created_at: '2026-12-03T10:00:00Z', payment_method: 'instapay', patient_name: 'مريض تجريبي 4', doctor_names: 'د. هالة', service_names: 'سونار', amount: 1000, reference: 'IP-1' }] };
  // 1) Mazen's collection-only drawer: 4,150 cash + Visa 1,000 + InstaPay 1,000 = 6,150; «مش مسموح الصرف»
  let t = await open(regs, 'mazen', (reg) => reg === 'mazen' ? MAZEN : MAIN, (reg) => reg === 'mazen' ? NC : { count: 0, total: 0, totals: {}, rows: [] });
  let q = (s) => t.d.querySelector(s);
  const cards = [...q('.fas-totals').querySelectorAll('div')].map((x) => x.textContent);
  assert.ok(cards[1].includes('4,150.00'), 'cash cards unchanged: مدين الفترة = cash only');
  const dg = q('[data-fas-digest]'); assert.ok(dg, 'summary on screen');
  assert.equal(q('[data-fas-income]').textContent, '6,150.00', 'all the income together');
  assert.deepEqual(lines(q('[data-fas-methods]')), [['نقدي', '4,150.00'], ['فيزا / بطاقة', '1,000.00'], ['إنستاباي', '1,000.00'], ['إجمالي الدخل كله', '6,150.00']]);
  assert.deepEqual(lines(q('[data-fas-types]')), [['تحصيل', '2', '4,150.00', '0.00'], ['صرف مصروف', '1', '0.00', '100.00'], ['تسليم / استلام وردية', '1', '0.00', '3,850.00'], ['تحصيل غير نقدي (مش في رصيد الدرج)', '2', '2,000.00', '0.00']]);
  assert.equal(q('[data-fas-paid]').textContent, 'الخزنة دي مش مسموح الصرف منها', 'collection-only register');
  assert.ok(dg.textContent.includes('100.00') && dg.textContent.includes('الاستثناء المسموح'), 'the allowed shift expense still visible');
  noArabicDigits(dg.textContent, 'summary');
  // «القسم» column after «المريض»
  const ths = [...q('[data-fas-output] table').querySelectorAll('th')].map((x) => x.textContent);
  assert.equal(ths[ths.indexOf('المريض') + 1], 'القسم'); const tr = [...q('[data-fas-output] table').querySelectorAll('tbody tr')].map((r) => [...r.querySelectorAll('td')].map((c) => c.textContent));
  const di = ths.indexOf('القسم'); assert.deepEqual(tr.map((r) => r[di]), ['الباطنة', 'الأشعة', '—', '—']);
  assert.ok(q('.fas-noncash').textContent.includes('2,000.00'), 'non-cash section kept');
  // Excel: summary block between the balances and the table; rows + «غير نقدي» sheet unchanged
  q('[data-fas-export]').click(); for (let i = 0; i < 8; i++) await tick();
  assert.match(t.written.name, /^treasury-statement-0102010104-2026-12-03-2026-12-03\.xlsx$/);
  const ws = t.written.wb.Sheets['كشف الخزينة'], A = (r) => { const out = []; for (let c = 0; c < 6; c++) { const x = ws[enc(r, c)]; out.push(x ? x.v : ''); } return out; };
  const rowsAll = []; for (let r = 0; r < 40; r++) rowsAll.push(A(r));
  const at = (label) => rowsAll.findIndex((r) => r[0] === label);
  assert.equal(rowsAll[0][0], 'الحساب'); assert.equal(rowsAll[3][0], 'مدين الفترة / القبض'); assert.equal(at('ملخص الفترة'), 5, 'summary right under the balances');
  assert.deepEqual(rowsAll[at('إجمالي الدخل كله (نقدي + غير نقدي)')].slice(0, 4), ['إجمالي الدخل كله (نقدي + غير نقدي)', '', '', 6150]);
  const m0 = at('الدخل حسب طريقة الدفع'); assert.deepEqual(rowsAll.slice(m0 + 1, m0 + 5).map((r) => [r[0], r[3]]), [['نقدي', 4150], ['فيزا / بطاقة', 1000], ['إنستاباي', 1000], ['إجمالي الدخل كله', 6150]]);
  const t0 = at('الإجمالي حسب نوع الحركة'); assert.deepEqual(rowsAll[t0].slice(3, 6), ['عدد الحركات', 'داخل', 'خارج']);
  assert.deepEqual(rowsAll.slice(t0 + 1, t0 + 5).map((r) => [r[0], r[3], r[4], r[5]]), [['تحصيل', 2, 4150, 0], ['صرف مصروف', 1, 0, 100], ['تسليم / استلام وردية', 1, 0, 3850], ['تحصيل غير نقدي (مش في رصيد الدرج)', 2, 2000, 0]]);
  assert.equal(ws[enc(t0 + 1, 3)].z, '0', 'counts are whole numbers'); assert.equal(ws[enc(t0 + 1, 4)].z, '#,##0.00'); assert.equal(ws[enc(m0 + 1, 3)].t, 'n');
  assert.deepEqual(rowsAll[at('إجمالي المصروف من الخزنة دي')].slice(3, 5), ['الخزنة دي مش مسموح الصرف منها', 'اتصرف منها بالاستثناء المسموح']);
  assert.ok(ws['!merges'].some((m) => m.s.r === m0 + 1 && m.s.c === 0 && m.e.c === 2), 'labels span A–C');
  const h = at('مسلسل'); assert.ok(h > t0); assert.equal(rowsAll[h + 1][0], 1); assert.deepEqual([ws[enc(h + 1, 11)].v, ws[enc(h + 4, 12)].v], [2500, 3850], 'table rows unchanged');
  assert.deepEqual(t.written.wb.SheetNames, ['كشف الخزينة', 'غير نقدي']); assert.equal(t.written.wb.Sheets['غير نقدي'].A1.v, 'تحصيلات غير نقدية — لا تدخل رصيد الخزينة');
  for (const [k, c] of Object.entries(ws)) if (k[0] !== '!' && c.t === 's') noArabicDigits(c.v, k);
  // print carries the same summary
  q('[data-fas-print]').click(); for (let i = 0; i < 8; i++) await tick();
  assert.ok(t.printed.includes('data-fas-digest') && t.printed.includes('6,150.00') && t.printed.includes('الخزنة دي مش مسموح الصرف منها'));
  // ✕ closes the statement
  q('.fas-modal .modal-close').click(); assert.equal(t.d.querySelector('.fas-modal'), null, '✕ closes');

  // 2) the main treasury (pays out): paid out = voucher 700 + advance 300 + expense 50 = 1,050; transfer in 3,850 / bank deposit 2,000 are not income / spending
  t = await open(regs, null, () => MAIN, () => ({ count: 0, total: 0, totals: {}, rows: [] })); q = (s) => t.d.querySelector(s);
  assert.equal(q('[data-fas-income]').textContent, '1,000.00', 'income = the receipt voucher only (the transfer in is not income)');
  assert.equal(q('[data-fas-paid]').textContent, '1,050.00'); assert.equal(q('[data-fas-moved]').textContent, 'داخل 3,850.00 · خارج 2,000.00', 'transfers line: in 3,850 / out 2,000');
  assert.deepEqual(lines(q('[data-fas-methods]')), [['نقدي', '1,000.00'], ['إجمالي الدخل كله', '1,000.00']]);
  assert.deepEqual(lines(q('[data-fas-types]')).map((r) => r[0]), ['تحويل داخلي', 'سند قبض', 'سند صرف', 'سلفة', 'صرف مصروف', 'تحويل بنك / خزينة']);
  q('[data-fas-export]').click(); for (let i = 0; i < 8; i++) await tick();
  { const s = t.written.wb.Sheets['كشف الخزينة']; const k = Object.keys(s).find((x) => s[x].v === 'إجمالي المصروف من الخزنة دي'); const r = dec(k).r; assert.deepEqual([s[enc(r, 3)].t, s[enc(r, 3)].v], ['n', 1050]); }

  // 3) more than one page (450 rows): the summary waits for every page, then counts all of them
  const MANY = Array.from({ length: 450 }, (_, i) => row(i + 1, { source: 'reception_invoice_payment', description: 'تحصيل', debit: 10, payment_method: 'cash', patient_name: 'م' }));
  t = await open(regs, 'mazen', () => MANY, () => NC); q = (s) => t.d.querySelector(s); for (let i = 0; i < 10; i++) await tick();
  assert.equal(q('[data-fas-output] table').querySelectorAll('tbody tr').length, 200, 'the table keeps its 200-row pages');
  assert.equal(q('[data-fas-income]').textContent, '6,500.00', '450 × 10 + 2,000 non-cash'); assert.deepEqual(lines(q('[data-fas-types]'))[0], ['تحصيل', '450', '4,500.00', '0.00']);
  assert.ok(t.calls.some((c) => c[1] === 0 && c[2] === 500) && t.calls.some((c) => c[1] === 0 && c[2] === 200), 'background pages of 500, same asof');

  // (the general ledger gets no summary: tests/account-statements-xlsx-dom.cjs checks it)
  console.log('treasury-statement-summary-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
