// ci:fast
// «الوارد والمنصرف Excel» + «الطبيب» + «جهة التعاقد أو سونو» (Dr. Dina via the owner, 2026-12-04), REAL finance-shift-movements.js +
// swnw-print.js, the card «كل الحركات بالتفصيل» in الحسابات:
//  (1) «⬇ تصدير الوارد والمنصرف Excel» next to «⬇ طباعة الوارد والمنصرف»: one RTL sheet with the SAME «الوارد» / «المنصرف» columns,
//      rows and totals as the print, totals per method, «صافي النقدية»; English digits; respects the period, the employee and the chips;
//      CSV when SheetJS is missing; an error shows a message.
//  (2) every movement row shows «الطبيب» (screen, print, both Excel files).
//  (3) every patient row shows «جهة التعاقد»: the entity (payer_names from mig 20261205010000, else the insurance claim entity),
//      otherwise «سونو»; the chip «خاص — المريض بيدفع كامل» stays; blank for expenses / doctor payouts.
//  (4) rule 10: in a shift drill-down the card shows «رجوع لكل الحركات» and it goes back to the period view.
// Roles: financial_manager, general_manager, super_admin (manager card: period + employee) and the reception cashier (own shift).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = () => new Promise((r) => setTimeout(r, 10));
const base = { cashier_name: 'موظف 1', register_name: 'خزينة 1' };
const MV = [
  { ...base, at: '2026-12-03T07:10:00Z', direction: 'in', kind: 'self', title: 'مريض تجريبي 1', detail: 'كشف باطنة · ملف P-101', method: 'cash', receipt_no: 'RC-1001', amount: 2500, patient_name: 'مريض تجريبي 1', department_names: 'الباطنة', doctor_names: 'د. سامي', payer_names: null },
  { ...base, at: '2026-12-03T08:00:00Z', direction: 'in', kind: 'self', title: 'مريض تجريبي 2', detail: 'سونار · ملف P-102', method: 'pos', reference: 'POS-77', receipt_no: 'RC-1002', amount: 1000, patient_name: 'مريض تجريبي 2', department_names: 'الأشعة', doctor_names: 'د. هالة', payer_names: 'نقابة تجريبية' },
  { ...base, at: '2026-12-03T09:00:00Z', direction: 'in', kind: 'insurance', title: 'مريض تجريبي 3', detail: 'جلسة · ملف P-103', method: 'cash', receipt_no: 'RC-1003', amount: 600, patient_name: 'مريض تجريبي 3', doctor_names: 'د. منى', payer_names: 'شركة تأمين تجريبية', insurance: { payer: 'شركة تأمين تجريبية', claim: 400, total: 1000, cover: 40 } },
  { ...base, at: '2026-12-03T09:30:00Z', direction: 'in', kind: 'insurance', title: 'مريض تجريبي 4', detail: 'كشف · ملف P-104', method: 'cash', receipt_no: 'RC-1004', amount: 300, insurance: { payer: 'جهة قديمة', claim: 200, total: 500, cover: 40 } },
  { ...base, at: '2026-12-03T10:00:00Z', direction: 'out', kind: 'out', title: 'صرف أتعاب طبيب', detail: 'أتعاب كشوفات اليوم', method: 'cash', reference: 'DP-5', amount: -300, doctor_names: 'د. سامي', department_names: 'الباطنة' },
  { ...base, at: '2026-12-03T11:30:00Z', direction: 'out', kind: 'out', title: 'مصروف', detail: 'مياه', method: 'cash', reference: 'EX-1', amount: -50 },
  { ...base, at: '2026-12-03T12:00:00Z', direction: 'fix', kind: 'fix', title: 'مريض تجريبي 2', detail: 'تصحيح', method: 'cash>pos', amount: 100 }];
function page(admin) {
  const d = new JSDOM('<main id="h"></main>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window, errors = [];
  w.addEventListener('error', (e) => errors.push(e.message));
  w.SSMPD_CONFIG = { centerName: 'مركز عيادات سونو التخصصية — فرع حدائق الأهرام' }; w.SSMPDAuth = { currentAdmin: admin };
  w.eval(fs.readFileSync('assets/js/swnw-print.js', 'utf8')); w.eval(fs.readFileSync('assets/js/finance/finance-shift-movements.js', 'utf8'));
  const cap = { html: '' }; w.open = () => ({ document: { open() {}, write(x) { cap.html += x; }, close() {}, images: [] }, focus() {}, print() {} });
  const xl = { files: [] }; w.XLSX = { utils: { aoa_to_sheet: (a) => ({ a: JSON.parse(JSON.stringify(a)) }), book_new: () => ({}), book_append_sheet: (wb, ws, n) => { wb.ws = ws; wb.n = n; } }, writeFile: (wb, name) => { xl.files.push({ wb, name }); } };
  const toasts = []; w.SSMPDToast = { show: (m) => toasts.push(m) };
  return { w, doc: w.document, errors, cap, xl, toasts };
}
const cells = (tr) => [...tr.querySelectorAll('th,td')].map((c) => c.textContent.trim());
const noArabicDigits = (aoa) => aoa.every((r) => r.every((v) => !/[٠-٩]/.test(String(v))));
(async () => {
  for (const role of ['financial_manager', 'general_manager', 'super_admin']) {
    const { w, doc, errors, cap, xl, toasts } = page({ id: 'a-' + role, name: 'مستخدم ' + role, role });
    const calls = []; const rpc = (n, a) => { calls.push([n, a]); return Promise.resolve({ shifts: a.p_shift ? [{ id: 's1', register_name: 'خزينة 1', cashier_name: 'موظف 1' }] : [], movements: MV, manager: true }); };
    const host = doc.createElement('div'); doc.body.append(host);
    const view = w.SSMPDShiftMovements.mount(host, { rpc, manager: true, staff: [{ id: 'e1', name: 'موظف 1' }, { id: 'e2', name: 'موظف 2' }] }); await tick();
    assert.match(host.querySelector('h5').textContent, /كل الحركات بالتفصيل/, role + ': the card');
    // (2)(3) screen rows
    const rows = [...host.querySelectorAll('.mv-row')];
    assert.match(rows[0].querySelector('.mv-tag').textContent, /خاص — المريض بيدفع كامل/, 'the chip stays');
    assert.equal(rows[0].querySelector('.mv-payer').textContent, 'جهة التعاقد: سونو'); assert.equal(rows[0].querySelector('.mv-doc').textContent, 'الطبيب: د. سامي');
    assert.equal(rows[1].querySelector('.mv-payer').textContent, 'جهة التعاقد: نقابة تجريبية', 'union entity');
    assert.equal(rows[2].querySelector('.mv-payer').textContent, 'جهة التعاقد: شركة تأمين تجريبية', 'insurance entity');
    assert.equal(rows[3].querySelector('.mv-payer').textContent, 'جهة التعاقد: جهة قديمة', 'before the migration: the claim entity');
    assert.equal(rows[4].querySelector('.mv-payer'), null, 'doctor payout: no payer'); assert.equal(rows[5].querySelector('.mv-payer'), null, 'expense: no payer');
    // period + employee
    const from = host.querySelector('[data-mv-from]'); from.value = '2026-12-01'; from.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    const sel = host.querySelector('[data-mv-cashier]'); sel.value = 'e1'; sel.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    assert.equal(calls.at(-1)[1].p_cashier, 'e1'); assert.equal(calls.at(-1)[1].p_from, '2026-12-01');
    // (1) the new button, next to the print
    const tools = [...host.querySelectorAll('.mv-tools [data-mv-export]')].map((b) => b.dataset.mvExport);
    assert.deepEqual(tools, ['xlsx', 'pdf', 'io', 'ioxlsx', 'iopdf'], 'old buttons kept, the Excel right after «طباعة الوارد والمنصرف» (then the PDF)');
    const btn = host.querySelector('[data-mv-export="ioxlsx"]'); assert.equal(btn.textContent, '⬇ تصدير الوارد والمنصرف Excel'); assert.equal(btn.disabled, false);
    btn.click(); assert.equal(xl.files.length, 1, role + ': Excel written');
    const f = xl.files[0], aoa = f.wb.ws.a; assert.equal(f.wb.n, 'الوارد والمنصرف'); assert.equal(f.wb.Workbook.Views[0].RTL, true);
    assert.equal(f.name, 'الوارد والمنصرف — من 01-12-2026 إلى ' + calls.at(-1)[1].p_to.split('-').reverse().join('-') + '.xlsx');
    assert.deepEqual(aoa[0], ['الوارد والمنصرف']); assert.deepEqual(aoa[1].slice(0, 2), ['من', '01-12-2026']); assert.deepEqual(aoa[2], ['الموظف', 'موظف 1']);
    assert.ok(aoa.some((r) => r[0] === 'طُبع بواسطة' && r[1] === 'مستخدم ' + role && r[2] === 'وقت الطباعة' && /^\d{2}-\d{2}-\d{4} /.test(r[3])));
    // the same print, opened the same way, compared cell by cell
    host.querySelector('[data-mv-export="io"]').click(); const P = new JSDOM(cap.html).window.document;
    const pin = P.querySelector('.io-in'), pout = P.querySelector('.io-out');
    const ih = aoa.findIndex((r) => r[0] === 'الوارد'), oh = aoa.findIndex((r) => r[0] === 'المنصرف');
    assert.deepEqual(aoa[ih + 1], cells(pin.querySelector('thead tr')), 'الوارد: same columns as the print');
    assert.deepEqual(aoa[ih + 1], ['م', 'الفرع', 'رقم الإيصال', 'المريض', 'رقم الملف', 'التاريخ', 'الخدمة', 'الطبيب', 'جهة التعاقد', 'البيان', 'القيمة', 'الملاحظات']);
    assert.deepEqual(aoa[oh + 1], cells(pout.querySelector('thead tr')), 'المنصرف: same columns as the print');
    const pIn = [...pin.querySelectorAll('.io-t > tbody > tr:not(.gt)')].map(cells), xIn = aoa.slice(ih + 2, ih + 2 + pIn.length);
    assert.equal(pIn.length, 4);
    xIn.forEach((r, i) => { const p = pIn[i]; [0, 1, 2, 3, 4, 6, 7, 8, 9, 11].forEach((c) => assert.equal(String(r[c]), p[c], 'in row ' + i + ' col ' + c)); assert.equal(r[10].toLocaleString('en-US', { minimumFractionDigits: 2 }), p[10]); });
    assert.deepEqual(xIn.map((r) => [r[7], r[8]]), [['د. سامي', 'سونو'], ['د. هالة', 'نقابة تجريبية'], ['د. منى', 'شركة تأمين تجريبية'], ['—', 'جهة قديمة']], 'doctor + payer per row');
    assert.match(String(xIn[0][5]), /^03-12-2026 \d{1,2}:\d{2}/, 'date + time with English digits');
    assert.deepEqual(aoa[ih + 2 + 4].filter((v) => v !== ''), ['إجمالي الوارد', 4400]); assert.match(cells(pin.querySelector('tr.gt')).join('|'), /إجمالي الوارد\|4,400\.00/);
    const pOut = [...pout.querySelectorAll('.io-t > tbody > tr:not(.gt)')].map(cells), xOut = aoa.slice(oh + 2, oh + 2 + pOut.length);
    assert.equal(pOut.length, 2, 'the correction is not money out');
    xOut.forEach((r, i) => [0, 1, 3, 4, 6].forEach((c) => assert.equal(String(r[c]), pOut[i][c], 'out row ' + i + ' col ' + c)));
    assert.equal(xOut[0][4], 'أتعاب د / سامي — أتعاب كشوفات اليوم'); assert.deepEqual(aoa[oh + 2 + 2].filter((v) => v !== ''), ['إجمالي المنصرف', 350]);
    const mh = aoa.findIndex((r) => r[0] === 'الإجمالي حسب طريقة الدفع'), pm = [...P.querySelectorAll('.io-sum table > tbody > tr')].map(cells);
    const xm = aoa.slice(mh + 2, mh + 2 + pm.length); assert.deepEqual(xm.map((r) => r[0]), pm.map((r) => r[0]), 'same methods');
    xm.forEach((r, i) => r.slice(1).forEach((v, c) => assert.equal(v.toLocaleString('en-US', { minimumFractionDigits: 2 }), pm[i][c + 1])));
    assert.deepEqual(xm.at(-1), ['الإجمالي', 4400, 350, 4050]);
    const net = aoa.find((r) => /^صافي النقدية/.test(String(r[0]))); assert.equal(net[1], 3050); assert.match(P.querySelector('.io-net').textContent, /3,050\.00/);
    assert.ok(aoa.some((r) => /^تصحيحات طريقة دفع في الفترة: 1/.test(String(r[0]))));
    assert.ok(noArabicDigits(aoa), 'English digits (rule 8)');
    // print: doctor + payer columns
    assert.equal(pIn[0][7], 'د. سامي'); assert.equal(pIn[0][8], 'سونو'); assert.equal(pIn[1][8], 'نقابة تجريبية');
    // (2)(3) the movements Excel
    host.querySelector('[data-mv-export="xlsx"]').click(); const mx = xl.files[1].wb.ws.a;
    assert.deepEqual(mx[0].slice(4, 9), ['اسم المريض', 'القسم', 'الطبيب', 'جهة التعاقد', 'المريض / البيان']);
    assert.deepEqual(mx.slice(1).map((r) => [r[6], r[7]]), [['د. سامي', 'سونو'], ['د. هالة', 'نقابة تجريبية'], ['د. منى', 'شركة تأمين تجريبية'], ['', 'جهة قديمة'], ['د. سامي', ''], ['', ''], ['', '']]);
    // chip filter respected by the new Excel
    host.querySelector('[data-mv-filter="pos"]').click(); host.querySelector('[data-mv-export="ioxlsx"]').click();
    const fx = xl.files[2].wb.ws.a, fi = fx.findIndex((r) => r[0] === 'الوارد');
    assert.ok(fx.some((r) => r[0] === 'التصفية' && r[1] === 'فيزا')); assert.equal(fx[fi + 2][2], 'RC-1002'); assert.deepEqual(fx[fi + 3].filter((v) => v !== ''), ['إجمالي الوارد', 1000]);
    assert.ok(fx.some((r) => r[0] === 'لا يوجد منصرف في الفترة'));
    // CSV fallback + error message
    host.querySelector('[data-mv-filter="all"]').click();
    const saved = w.XLSX; delete w.XLSX; let csv = null; w.URL.createObjectURL = (b) => { csv = b; return 'blob:x'; }; w.URL.revokeObjectURL = () => {};
    host.querySelector('[data-mv-export="ioxlsx"]').click(); assert.ok(csv, 'CSV fallback'); const text = await csv.text();
    assert.match(text, /جهة التعاقد/); assert.match(text, /"نقابة تجريبية"/); assert.ok(!/[٠-٩]/.test(text));
    w.XLSX = { ...saved, writeFile: () => { throw new Error('boom'); } }; host.querySelector('[data-mv-export="ioxlsx"]').click(); assert.deepEqual(toasts, ['boom'], 'an error shows a message');
    // (4) rule 10: shift drill-down → «رجوع لكل الحركات»
    view.showShift('s1'); await tick(); assert.equal(calls.at(-1)[1].p_shift, 's1');
    const back = host.querySelector('[data-mv-all]'); assert.ok(back && back.textContent === 'رجوع لكل الحركات'); assert.ok(host.querySelector('[data-mv-export="ioxlsx"]'), 'the button in a shift too');
    back.click(); await tick(); assert.equal(calls.at(-1)[1].p_shift, undefined); assert.equal(host.querySelector('[data-mv-all]'), null); assert.ok(host.querySelector('[data-mv-from]'), 'back to the period view');
    assert.deepEqual(errors, []);
  }
  // reception cashier: own shift (no arguments), the same button and columns
  const { w, doc, errors, xl } = page({ id: 'r1', name: 'موظف 1', role: 'reception' });
  const calls = []; const rpc = (n, a) => { calls.push(a); return Promise.resolve({ shifts: [{ id: 's1', register_name: 'خزينة 1', cashier_name: 'موظف 1', opened_at: '2026-12-03T06:00:00Z' }], movements: MV, manager: false }); };
  const host = doc.createElement('div'); doc.body.append(host); w.SSMPDShiftMovements.mount(host, { rpc }); await tick();
  assert.equal(JSON.stringify(calls[0]), '{}', 'own shift only'); host.querySelector('[data-mv-export="ioxlsx"]').click();
  const a = xl.files[0].wb.ws.a; assert.ok(a.some((r) => r[0] === 'الوردية' && /خزينة 1/.test(r[1]))); assert.deepEqual(a[2], ['الموظف', 'موظف 1']);
  assert.ok(a.some((r) => r[7] === 'د. هالة' && r[8] === 'نقابة تجريبية'));
  assert.deepEqual(errors, []);
  console.log('movements-excel-payer-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
