// ci:fast
// «حركات الخزن» (owner 2026-12-04), REAL finance-shift-movements.js + swnw-print.js:
//  (B) the Excel «الحركات» has «اسم المريض» / «القسم» / «الطبيب» in their own columns (blank for an expense), old columns kept;
//  (C) «⬇ طباعة الوارد والمنصرف»: official paper, «من / إلى», RIGHT «الوارد» / LEFT «المنصرف» blocks with their columns and totals,
//      totals per payment method, «صافي النقدية», «صفحة x من y» + printed-by + print time on every page, Latin digits, no centre name.
// Roles: the reception cashier (own shift: the RPC is called with no arguments) and the financial manager (period + employee filter).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = () => new Promise((r) => setTimeout(r, 10));
const MV = [
  { at: '2026-12-03T07:10:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'in', kind: 'self', title: 'مريض تجريبي 1', detail: 'كشف باطنة · ملف P-101', method: 'cash', reference: '', receipt_no: 'RC-1001', amount: 2500, patient_name: 'مريض تجريبي 1', department_names: 'الباطنة', doctor_names: 'د. سامي', branch: 'حدائق الأهرام' },
  { at: '2026-12-03T08:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'in', kind: 'self', title: 'مريض تجريبي 2', detail: 'سونار · ملف P-102', method: 'pos', reference: 'POS-77', receipt_no: 'RC-1002', amount: 1000, patient_name: 'مريض تجريبي 2', department_names: 'الأشعة', doctor_names: 'د. هالة' },
  { at: '2026-12-03T09:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'in', kind: 'insurance', title: 'مريض تجريبي 3', detail: 'جلسة · ملف P-103', method: 'instapay', reference: 'IP-9', receipt_no: 'RC-1003', amount: 1000, patient_name: 'مريض تجريبي 3', department_names: 'العلاج الطبيعي', doctor_names: 'د. منى', insurance: { payer: 'جهة تجريبية', claim: 400, total: 1400, cover: 29 } },
  { at: '2026-12-03T10:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'out', kind: 'out', title: 'صرف أتعاب طبيب', detail: 'أتعاب كشوفات اليوم', method: 'cash', reference: 'DP-5', amount: -300, doctor_names: 'د. سامي', department_names: 'الباطنة' },
  { at: '2026-12-03T10:30:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'out', kind: 'out', title: 'سلف – عمومية', detail: '', method: 'cash', reference: 'ADV-2', amount: -200 },
  { at: '2026-12-03T11:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'out', kind: 'out', title: 'صرف', detail: 'حساب فيزيتا', method: 'cash', reference: 'VZ-1', amount: -150 },
  { at: '2026-12-03T11:30:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'out', kind: 'out', title: 'مصروف', detail: 'مياه', method: 'cash', reference: '', amount: -50 },
  { at: '2026-12-03T12:00:00Z', cashier_name: 'مازن', register_name: 'خزينة مازن', direction: 'fix', kind: 'fix', title: 'مريض تجريبي 2', detail: 'تصحيح', method: 'cash>pos', reference: '', amount: 100 }];
function page() {
  const d = new JSDOM('<main id="h"></main>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window, errors = []; w.addEventListener('error', (e) => errors.push(e.message));
  w.SSMPD_CONFIG = { centerName: 'مركز عيادات سونو التخصصية — فرع حدائق الأهرام' };
  w.eval(fs.readFileSync('assets/js/swnw-print.js', 'utf8')); w.eval(fs.readFileSync('assets/js/finance/finance-shift-movements.js', 'utf8'));
  const cap = { html: '' }; w.open = () => ({ document: { open() {}, write(x) { cap.html += x; }, close() {}, images: [] }, focus() {}, print() {} });
  return { w, doc: w.document, errors, cap };
}
const cells = (tr) => [...tr.querySelectorAll('th,td')].map((c) => c.textContent.trim());
(async () => {
  // ---- reception cashier Mazen: own shift ----
  let { w, doc, errors, cap } = page(); w.SSMPDAuth = { currentAdmin: { id: 'f0891d2c', name: 'مازن', role: 'reception' } };
  const calls = []; const rpc = (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a))]); return Promise.resolve({ shifts: [{ id: 's1', register_name: 'خزينة مازن', cashier_name: 'مازن', opened_at: '2026-12-03T06:00:00Z' }], movements: MV, manager: false }); };
  let host = doc.createElement('div'); doc.body.append(host); w.SSMPDShiftMovements.mount(host, { rpc }); await tick();
  assert.equal(JSON.stringify(calls[0]), JSON.stringify(['clinic_finance_shift_movements', {}]), 'cashier: own shift only (no arguments)');
  // (B) Excel
  let written = null; w.XLSX = { utils: { aoa_to_sheet: (a) => ({ a }), book_new: () => ({}), book_append_sheet: (wb, ws, n) => { wb.ws = ws; wb.n = n; } }, writeFile: (wb, name) => { written = { wb, name }; } };
  host.querySelector('[data-mv-export="xlsx"]').click(); const aoa = JSON.parse(JSON.stringify(written.wb.ws.a));
  assert.deepEqual(aoa[0], ['اليوم', 'الوقت', 'الموظف', 'الخزينة', 'اسم المريض', 'القسم', 'الطبيب', 'جهة التعاقد', 'المريض / البيان', 'الخدمة والملف', 'النوع', 'جهة التأمين', 'نسبة الجهة', 'مطالبة على الجهة', 'طريقة التحصيل', 'رقم الإيصال', 'المرجع', 'داخل / خارج', 'المبلغ', 'ملاحظة الدفعة', 'عدد الزيارات'], 'old columns all kept, three new ones');
  assert.deepEqual(aoa[1].slice(4, 7), ['مريض تجريبي 1', 'الباطنة', 'د. سامي']); assert.deepEqual(aoa[3].slice(4, 7), ['مريض تجريبي 3', 'العلاج الطبيعي', 'د. منى']);
  assert.deepEqual(aoa[7].slice(4, 7), ['', '', ''], 'expense: blank patient / department / doctor'); assert.equal(aoa[7][8], 'مصروف', '«المريض / البيان» keeps the statement text');
  assert.deepEqual(aoa[4].slice(4, 7), ['', 'الباطنة', 'د. سامي'], 'doctor payout: doctor, no patient'); assert.equal(aoa[1][18], 2500);
  assert.ok(aoa.every((r) => r.every((v) => !/[٠-٩]/.test(String(v)))), 'English digits in the export');
  // (C) «الوارد والمنصرف»
  const io = host.querySelector('[data-mv-export="io"]'); assert.ok(io && io.textContent.includes('طباعة الوارد والمنصرف') && !io.disabled, 'button shown');
  assert.ok(host.querySelector('[data-mv-export="pdf"]'), 'the old PDF export is kept');
  io.click(); const html = cap.html; assert.ok(html, 'print window written');
  assert.match(html, /swnw-official-letterhead/, 'official paper'); assert.match(html, /<h2>الوارد والمنصرف<\/h2>/); assert.doesNotMatch(html, /<h2>[^<]*(سونو|Swnw)/, 'no centre name in the title');
  assert.match(html, /counter\(page\) " من " counter\(pages\)/, 'page x of y on every page'); assert.match(html, /طُبع بواسطة: مازن — \d{2}-\d{2}-\d{4} /, 'printed-by + time in the page footer');
  const P = new JSDOM(html).window.document;
  const meta = P.querySelector('.meta').textContent; assert.match(meta, /من:\s*03-12-2026/); assert.match(meta, /إلى:\s*03-12-2026/); assert.match(meta, /طُبع بواسطة:\s*مازن/);
  const blocks = [...P.querySelectorAll('.iop > section.io-blk')]; assert.deepEqual(blocks.map((b) => b.className), ['io-blk io-in', 'io-blk io-out'], 'الوارد full width first, المنصرف full width under it (owner 2026-12-04)');
  assert.equal(P.querySelectorAll('table.io').length, 0, 'no side-by-side wrapper any more');
  const [bin, bout] = blocks; assert.equal(bin.querySelector('h3').textContent, 'الوارد'); assert.equal(bout.querySelector('h3').textContent, 'المنصرف');
  assert.deepEqual(cells(bin.querySelector('thead tr')), ['م', 'الفرع', 'رقم الإيصال', 'المريض', 'رقم الملف', 'التاريخ', 'الخدمة', 'الطبيب', 'جهة التعاقد', 'البيان', 'القيمة', 'الملاحظات']);
  assert.deepEqual(cells(bout.querySelector('thead tr')), ['م', 'الفرع', 'التاريخ', 'رقم الإيصال / السند', 'البيان', 'القيمة', 'الملاحظات']);
  const inRows = [...bin.querySelectorAll('.io-t > tbody > tr:not(.gt)')].map(cells), outRows = [...bout.querySelectorAll('.io-t > tbody > tr:not(.gt)')].map(cells);
  assert.equal(inRows.length, 3); assert.deepEqual(inRows[0].slice(0, 5), ['1', 'حدائق الأهرام', 'RC-1001', 'مريض تجريبي 1', 'P-101']); assert.equal(inRows[0][6], 'كشف باطنة'); assert.equal(inRows[0][7], 'د. سامي'); assert.equal(inRows[0][8], 'سونو', 'no contracting entity → سونو');
  assert.equal(inRows[0][9], 'تحصيل — نقدي'); assert.equal(inRows[1][9], 'تحصيل — فيزا'); assert.equal(inRows[2][9], 'تحصيل — إنستا باي'); assert.match(inRows[2][11], /تأمين: جهة تجريبية/); assert.equal(inRows[2][8], 'جهة تجريبية', 'insurance claim entity');
  assert.equal(inRows[1][1], 'حدائق الأهرام', 'branch falls back to the centre branch');
  assert.equal(outRows.length, 4, 'the method correction is not money out');
  assert.equal(outRows[0][4], 'أتعاب د / سامي — أتعاب كشوفات اليوم'); assert.equal(outRows[1][4], 'سلف – عمومية'); assert.equal(outRows[2][4], 'صرف — حساب فيزيتا'); assert.equal(outRows[0][3], 'DP-5');
  assert.deepEqual(cells(bin.querySelector('tr.gt')).slice(0, 2), ['إجمالي الوارد', '4,500.00']); assert.deepEqual(cells(bout.querySelector('tr.gt')).slice(0, 2), ['إجمالي المنصرف', '700.00']);
  const meth = [...P.querySelectorAll('.io-sum table > tbody > tr')].map(cells);
  assert.deepEqual(meth, [['نقدي', '2,500.00', '700.00', '1,800.00'], ['فيزا', '1,000.00', '0.00', '1,000.00'], ['إنستا باي', '1,000.00', '0.00', '1,000.00'], ['الإجمالي', '4,500.00', '700.00', '3,800.00']]);
  assert.match(P.querySelector('.io-net').textContent, /صافي النقدية.*1,800\.00/); assert.match(P.querySelector('.io-fix').textContent, /تصحيحات طريقة دفع في الفترة: 1/);
  assert.ok(!/[٠-٩]/.test(P.body.textContent), 'Latin digits only (rule 8)');
  assert.deepEqual(errors, []);

  // ---- financial manager: period + employee filter, the header shows the chosen dates and employee ----
  ({ w, doc, errors, cap } = page()); w.SSMPDAuth = { currentAdmin: { id: 'fm', name: 'المدير المالي', role: 'financial_manager' } };
  const mcalls = []; const mrpc = (n, a) => { mcalls.push(a); return Promise.resolve({ shifts: [], movements: a.p_cashier === 'e2' ? [] : MV, manager: true }); };
  host = doc.createElement('div'); doc.body.append(host);
  w.SSMPDShiftMovements.mount(host, { rpc: mrpc, manager: true, staff: [{ id: 'e1', name: 'مازن' }, { id: 'e2', name: 'سارة' }] }); await tick();
  const from = host.querySelector('[data-mv-from]'); from.value = '2026-12-01'; from.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
  const sel = host.querySelector('[data-mv-cashier]'); sel.value = 'e1'; sel.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
  assert.equal(mcalls.at(-1).p_cashier, 'e1'); assert.equal(mcalls.at(-1).p_from, '2026-12-01');
  host.querySelector('[data-mv-filter="cash"]').click(); host.querySelector('[data-mv-export="io"]').click();
  const M = new JSDOM(cap.html).window.document, mm = M.querySelector('.meta').textContent;
  assert.match(mm, /من:\s*01-12-2026/); assert.match(mm, /الموظف:\s*مازن/); assert.match(mm, /التصفية:\s*نقدي/); assert.match(mm, /طُبع بواسطة:\s*المدير المالي/);
  assert.equal(M.querySelectorAll('.io-in .io-t > tbody > tr:not(.gt)').length, 1, 'chip filter respected: cash only'); assert.equal(M.querySelectorAll('.io-out .io-t > tbody > tr:not(.gt)').length, 4);
  assert.match(M.querySelector('.io-net').textContent, /1,800\.00/);
  assert.deepEqual(errors, []);
  console.log('movements-io-print-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
