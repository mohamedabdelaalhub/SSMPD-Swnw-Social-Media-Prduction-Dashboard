// ci:fast
// «تصدير Excel كامل» (owner / financial manager 2026-12-01): the REAL finance-account-statements.js, treasury statement and general
// ledger. The button builds a real workbook: one value per cell (no single column A), amounts are numbers with #,##0.00, dates as
// English text, the sheet right-to-left, the account / period / opening / totals rows above the header; text that could run as a
// formula keeps a leading '. «تصدير CSV» stays as a second button. The XLSX stand-in mirrors SheetJS: aoa_to_sheet types each cell
// (n for numbers, s for text) — the same calls the page makes against window.XLSX from cdnjs.
const fs = require('fs'), assert = require('assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const enc = (r, c) => { let s = '', n = c + 1; while (n) { const m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); } return s + (r + 1); };
const dec = (a) => { const m = /^([A-Z]+)(\d+)$/.exec(a); let c = 0; for (const ch of m[1]) c = c * 26 + ch.charCodeAt(0) - 64; return { r: Number(m[2]) - 1, c: c - 1 }; };
(async () => {
  for (const kind of ['treasury-statement', 'account-statement']) {
    const dom = new JSDOM('<form class="fc-filters"><input name="from" value="2026-11-01"><input name="to" value="2026-11-30"></form>', { runScripts: 'outside-only', url: 'https://fixture.invalid' }), w = dom.window, d = w.document;
    Object.defineProperty(w, 'crypto', { value: webcrypto });
    let written = null, blob = null, dl = null;
    w.XLSX = { utils: {
      aoa_to_sheet: (rows) => { const ws = {}; let maxC = 0; rows.forEach((row, r) => row.forEach((v, c) => { if (v == null || v === '') return; ws[enc(r, c)] = typeof v === 'number' ? { t: 'n', v } : { t: 's', v: String(v) }; maxC = Math.max(maxC, c); })); ws['!ref'] = 'A1:' + enc(rows.length - 1, maxC); return ws; },
      decode_cell: dec, book_new: () => ({ SheetNames: [], Sheets: {} }),
      book_append_sheet: (wb, ws, name) => { wb.SheetNames.push(name); wb.Sheets[name] = ws; } },
      writeFile: (wb, name) => { written = { wb, name }; } };
    w.URL.createObjectURL = (b) => { blob = b; return 'blob:x'; }; w.URL.revokeObjectURL = () => {};
    w.HTMLAnchorElement.prototype.click = function () { dl = this.download; };
    w.SSMPDToast = { show: () => {} }; w.SSMPDFinanceControls = { panel: () => '', act: () => false }; w.SSMPDLedgerEditor = { ledger: () => '' }; w.open = () => null;
    const data = { me: 'fm', can_create: true, can_review: true, finance_accounts: [{ code: '901', name: 'الخزينة الرئيسية', kind: 'asset' }], registers: [{ id: 'reg', account_code: '901', treasury_kind: 'main', name: 'الخزينة الرئيسية' }], active_shifts: [] };
    w.SSMPDDb = { financeAccountStatement: async (code, from, to, children, reg, offset, limit) => {
      const all = Array.from({ length: 3 }, (_, i) => ({ serial: i + 1, business_date: '2026-11-0' + (i + 1), event_no: 100 + i, entry_id: 'e' + i, reference: i === 1 ? '=HYPERLINK("x")' : 'REF-' + (i + 1), account: '901', account_name: 'الخزينة الرئيسية',
        description: i === 2 ? '-خصم' : 'تحصيل كشف', counterpart: 'إيرادات', source: i === 2 ? 'shift_expense' : 'reception_invoice_payment', created_at: '2026-11-0' + (i + 1) + 'T07:1' + i + ':00Z',
        recipient: i === 2 ? 'محل تجريبي' : undefined, payment_method: i === 2 ? undefined : 'cash', patient_name: i === 2 ? undefined : 'مريض تجريبي ' + (i + 1),
        doctor_names: i === 0 ? 'د. أ' : i === 1 ? 'د. أ، د. ب' : undefined, department_names: i === 1 ? 'الأشعة' : undefined, service_names: i === 0 ? 'كشف' : i === 1 ? 'سونار، كشف' : undefined, debit: i === 2 ? 0 : 1250.5, credit: i === 2 ? 300 : 0, balance: 10000 + 1250.5 * Math.min(i + 1, 2) - (i === 2 ? 300 : 0), actor_name: 'سارة', register_name: 'الخزينة الرئيسية', branch: 'حدائق الأهرام' }));
      const nc = reg ? { count: 2, total: 1050, totals: { instapay: 450, pos: 600 }, rows: [{ created_at: '2026-11-02T08:15:00Z', payment_method: 'instapay', patient_name: 'مريض تجريبي 4', doctor_names: 'د. ب', service_names: 'سونار', amount: 450, reference: 'IPN-1' }, { created_at: '2026-11-03T10:00:00Z', payment_method: 'pos', patient_name: 'مريض تجريبي 5', doctor_names: 'د. أ', service_names: 'كشف', amount: 600, reference: '=POS' }] } : undefined;
      return { code: '901', name: 'الخزينة الرئيسية', from, to, count: 3, opening: 10000, debit: 2501, credit: 300, closing: 12201, asof: 1, offset, rows: all.slice(offset, offset + limit), noncash: nc }; } };
    for (const p of ['finance/finance-treasury', 'finance/finance-account-statements', 'finance/finance-cash', 'swnw-print']) w.eval(fs.readFileSync('assets/js/' + p + '.js', 'utf8'));
    const h = w.SSMPDFinanceCash.helpers, tick = () => new Promise((r) => setImmediate(r)), q = (s) => d.querySelector(s);
    w.SSMPDFinanceControls.act(kind, kind === 'account-statement' ? '901' : '', data, h); await tick(); await tick();
    if (kind === 'account-statement') { q('form.fas-filters').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(); await tick(); }
    // screen: new columns + expense beneficiary + non-cash section (treasury only)
    const ths = [...d.querySelectorAll('[data-fas-output] table')[0].querySelectorAll('th')].map((t) => t.textContent);
    // compact view: entry no. + ref in one column; account / treasury / branch (same on every row) move to the head, «مين عمل الحركة»
    const T = kind === 'treasury-statement';   // treasury: «نقدي» on every row → the method moves to the head
    assert.deepEqual(ths, ['مسلسل', 'نوع الحركة', 'التاريخ والوقت', 'القيد / السند'].concat(T ? [] : ['طريقة الدفع'], ['المريض', 'القسم', 'الطبيب', 'الخدمة', 'البيان / الحساب المقابل', 'مدين / قبض', 'دائن / صرف', 'الرصيد مدين / (دائن)', 'عملها', 'اعتمدها', 'الإجراء']));
    if (T) assert.match(q('.fas-head').textContent, /طريقة الدفع\s*نقدي/);
    const head = q('.fas-head').textContent; assert.ok(head.includes('الحساب') && head.includes('901 — الخزينة الرئيسية') && head.includes('حدائق الأهرام'), 'repeated values in the head');
    const tr = [...d.querySelectorAll('[data-fas-output] table')[0].querySelectorAll('tbody tr')].map((r) => [...r.querySelectorAll('td')].map((c) => c.textContent));
    assert.deepEqual(tr[1].slice(1, T ? 8 : 9), ['تحصيل', '2026-11-02 09:11', '101=HYPERLINK("x")'].concat(T ? [] : ['نقدي'], ['مريض تجريبي 2', 'الأشعة', 'د. أ، د. ب', 'سونار، كشف']));
    assert.deepEqual(tr[2].slice(4, T ? 8 : 9), (T ? [] : ['—']).concat(['—', '—', '—', '—']), 'expense: no patient / department'); assert.equal(tr[2][1], 'صرف مصروف'); assert.ok(tr[2][T ? 8 : 9].includes('المستفيد: محل تجريبي'));
    const ncs = q('.fas-noncash');
    if (kind === 'treasury-statement') { assert.ok(ncs && ncs.textContent.includes('تحصيلات غير نقدية (لا تدخل رصيد الخزينة)')); assert.ok(ncs.textContent.includes('إنستاباي') && ncs.textContent.includes('1,050') && ncs.textContent.includes('مريض تجريبي 4')); }
    else assert.equal(ncs, null, 'general ledger: no non-cash section');
    const xbtn = q('[data-fas-export]'), cbtn = q('[data-fas-export-csv]');
    assert.equal(xbtn.textContent, 'تصدير Excel كامل', kind + ': button name'); assert.equal(xbtn.disabled, false); assert.ok(cbtn && cbtn.textContent === 'تصدير CSV', 'CSV kept as a second button');
    assert.ok(q('.modal-close'), 'the statement keeps its ✕');
    xbtn.click(); for (let i = 0; i < 6; i++) await tick();
    assert.ok(written, kind + ': workbook written'); assert.match(written.name, /\.xlsx$/); assert.match(written.name, /2026-11-01-2026-11-30/);
    const sheet = written.wb.Sheets[written.wb.SheetNames[0]];
    // treasury: the «ملخص الفترة» block sits between the balances (rows 1–4) and the table → table rows move down by `off`
    const hdr = Object.keys(sheet).find((k) => /^A\d+$/.test(k) && sheet[k].v === 'مسلسل'), off = Number(hdr.slice(1)) - 6;
    assert.equal(off > 0, kind === 'treasury-statement', 'summary block only on the treasury statement');
    const cell = (a) => { const m = /^([A-Z]+)(\d+)$/.exec(a), r = Number(m[2]); return sheet[r >= 5 ? m[1] + (r + off) : a]; };
    assert.equal(written.wb.SheetNames[0], kind === 'treasury-statement' ? 'كشف الخزينة' : 'كشف حساب');
    assert.deepEqual(JSON.parse(JSON.stringify(written.wb.Workbook)), { Views: [{ RTL: true }] }, 'right-to-left workbook'); assert.equal(sheet['!views'][0].RTL, true);
    // header rows above the table, each value in its own cell
    assert.equal(cell('A1').v, 'الحساب'); assert.equal(cell('B1').v, '901'); assert.equal(cell('C1').v, 'الخزينة الرئيسية');
    assert.deepEqual([cell('A2').v, cell('B2').v, cell('C2').v], ['الفترة', '2026-11-01', '2026-11-30']);
    assert.equal(cell('A3').v, 'رصيد أول الفترة'); assert.deepEqual([cell('B3').t, cell('B3').v, cell('B3').z], ['n', 10000, '#,##0.00']);
    assert.deepEqual([cell('B4').v, cell('D4').v, cell('F4').v], [2501, 300, 12201]); assert.ok(['B4', 'D4', 'F4'].every((a) => cell(a).t === 'n'));
    assert.equal(cell('A6').v, 'مسلسل'); assert.equal(cell('L6').v, 'مدين / قبض'); assert.deepEqual(['F6', 'G6', 'H6', 'I6'].map((a) => cell(a).v), ['طريقة الدفع', 'المريض', 'الطبيب', 'الخدمة']);
    // data rows: separate columns, amounts are numbers, dates English text, formula guard
    assert.deepEqual([cell('A7').t, cell('A7').v], ['n', 1]); assert.equal(cell('C7').v, '2026-11-01 09:10'); assert.match(cell('C7').v, /^[0-9: -]+$/);
    assert.deepEqual(['F7', 'G7', 'H7', 'I7'].map((a) => cell(a).v), ['نقدي', 'مريض تجريبي 1', 'د. أ', 'كشف']); assert.equal(cell('G9').v, '—');
    assert.deepEqual([cell('L7').t, cell('L7').v, cell('L7').z], ['n', 1250.5, '#,##0.00']); assert.deepEqual([cell('N9').t, cell('N9').v], ['n', 12201]);
    assert.deepEqual([cell('M9').t, cell('M9').v], ['n', 300]);
    assert.equal(cell('E8').v, "'=HYPERLINK(\"x\")", 'formula-looking text keeps a leading quote'); assert.equal(cell('K9').v, "'-خصم — المستفيد: محل تجريبي / إيرادات");
    assert.equal(cell('O7').v, 'سارة'); assert.equal(cell('P7') ? cell('P7').v : '', ''); assert.equal(cell('R7').v, 'حدائق الأهرام');
    // second sheet: non-cash (treasury only)
    if (kind === 'treasury-statement') {
      assert.deepEqual(written.wb.SheetNames, ['كشف الخزينة', 'غير نقدي']); const s2 = written.wb.Sheets['غير نقدي'];
      assert.equal(s2.A1.v, 'تحصيلات غير نقدية — لا تدخل رصيد الخزينة'); assert.deepEqual([s2.A6.v, s2.B6.t, s2.B6.v], ['إنستاباي', 'n', 450]); assert.deepEqual([s2.A8.v, s2.B8.v], ['الإجمالي', 1050]);
      assert.deepEqual(['B11', 'C11', 'D11', 'E11'].map((a) => s2[a].v), ['إنستاباي', 'مريض تجريبي 4', 'د. ب', 'سونار']); assert.deepEqual([s2.F11.t, s2.F11.v], ['n', 450]);
      assert.equal(s2.G12.v, "'=POS", 'formula guard on sheet 2'); assert.equal(s2['!views'][0].RTL, true);
    } else assert.deepEqual(written.wb.SheetNames, ['كشف حساب']);
    for (const [a, c] of Object.entries(sheet)) if (a[0] !== '!' && c.t === 's') assert.ok(!/[٠-٩]/.test(c.v), 'English digits only: ' + a);
    // print: the totals are in their own blocks (label above the number), the non-cash section is printed
    let printed = ''; w.open = () => ({ document: { write: (x) => { printed = x; }, close() {} }, print() {} });
    q('[data-fas-print]').click(); for (let i = 0; i < 6; i++) await tick();
    assert.match(printed, /\.fas-totals\{display:grid/); assert.match(printed, /\.fas-totals span\{display:block/);
    assert.ok(printed.includes('<span>رصيد أول الفترة</span><b dir="ltr">10,000</b>'));
    assert.equal(printed.includes('تحصيلات غير نقدية'), kind === 'treasury-statement');
    // CSV still works
    cbtn.click(); for (let i = 0; i < 6; i++) await tick();
    assert.match(dl, /\.csv$/); const csv = await blob.text(); assert.ok(csv.replace(/^﻿/, '').startsWith('"الحساب","901"'), 'CSV content: ' + csv.slice(0, 40));
    assert.ok(csv.includes('"\'=HYPERLINK(""x"")"'), 'CSV formula guard kept');
  }
  console.log('account-statements-xlsx-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
