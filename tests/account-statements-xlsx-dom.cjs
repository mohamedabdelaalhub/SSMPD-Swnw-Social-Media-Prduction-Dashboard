// «تصدير Excel كامل» (owner / financial manager 2026-12-01): the REAL finance-account-statements.js, treasury statement and general
// ledger. The button builds a real workbook: one value per cell (no single column A), amounts are numbers with #,##0.00, dates as
// English text, the sheet right-to-left, the account / period / opening / totals rows above the header; text that could run as a
// formula keeps a leading '. «تصدير CSV» stays as a second button. The XLSX stand-in mirrors SheetJS: aoa_to_sheet types each cell
// (n for numbers, s for text) — the same calls the page makes against window.XLSX from cdnjs.
const fs = require('fs'), assert = require('assert/strict'), { JSDOM } = require('jsdom'), { webcrypto } = require('crypto');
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
        description: i === 2 ? '-خصم' : 'تحصيل كشف', counterpart: 'إيرادات', debit: i === 2 ? 0 : 1250.5, credit: i === 2 ? 300 : 0, balance: 10000 + 1250.5 * Math.min(i + 1, 2) - (i === 2 ? 300 : 0), actor_name: 'سارة', register_name: 'الخزينة الرئيسية', branch: 'حدائق الأهرام' }));
      return { code: '901', name: 'الخزينة الرئيسية', from, to, count: 3, opening: 10000, debit: 2501, credit: 300, closing: 12201, asof: 1, offset, rows: all.slice(offset, offset + limit) }; } };
    for (const p of ['finance-treasury', 'finance-account-statements', 'finance-cash']) w.eval(fs.readFileSync('assets/js/' + p + '.js', 'utf8'));
    const h = w.SSMPDFinanceCash.helpers, tick = () => new Promise((r) => setImmediate(r)), q = (s) => d.querySelector(s);
    w.SSMPDFinanceControls.act(kind, kind === 'account-statement' ? '901' : '', data, h); await tick(); await tick();
    if (kind === 'account-statement') { q('form.fas-filters').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(); await tick(); }
    const xbtn = q('[data-fas-export]'), cbtn = q('[data-fas-export-csv]');
    assert.equal(xbtn.textContent, 'تصدير Excel كامل', kind + ': button name'); assert.equal(xbtn.disabled, false); assert.ok(cbtn && cbtn.textContent === 'تصدير CSV', 'CSV kept as a second button');
    assert.ok(q('.modal-close'), 'the statement keeps its ✕');
    xbtn.click(); for (let i = 0; i < 6; i++) await tick();
    assert.ok(written, kind + ': workbook written'); assert.match(written.name, /\.xlsx$/); assert.match(written.name, /2026-11-01-2026-11-30/);
    const sheet = written.wb.Sheets[written.wb.SheetNames[0]], cell = (a) => sheet[a];
    assert.equal(written.wb.SheetNames[0], kind === 'treasury-statement' ? 'كشف الخزينة' : 'كشف حساب');
    assert.deepEqual(JSON.parse(JSON.stringify(written.wb.Workbook)), { Views: [{ RTL: true }] }, 'right-to-left workbook'); assert.equal(sheet['!views'][0].RTL, true);
    // header rows above the table, each value in its own cell
    assert.equal(cell('A1').v, 'الحساب'); assert.equal(cell('B1').v, '901'); assert.equal(cell('C1').v, 'الخزينة الرئيسية');
    assert.deepEqual([cell('A2').v, cell('B2').v, cell('C2').v], ['الفترة', '2026-11-01', '2026-11-30']);
    assert.equal(cell('A3').v, 'رصيد أول الفترة'); assert.deepEqual([cell('B3').t, cell('B3').v, cell('B3').z], ['n', 10000, '#,##0.00']);
    assert.deepEqual([cell('B4').v, cell('D4').v, cell('F4').v], [2501, 300, 12201]); assert.ok(['B4', 'D4', 'F4'].every((a) => cell(a).t === 'n'));
    assert.equal(cell('A6').v, 'مسلسل'); assert.equal(cell('H6').v, 'مدين / قبض');
    // data rows: separate columns, amounts are numbers, dates English text, formula guard
    assert.deepEqual([cell('A7').t, cell('A7').v], ['n', 1]); assert.equal(cell('C7').v, '2026-11-01'); assert.match(cell('C7').v, /^[0-9-]+$/);
    assert.deepEqual([cell('H7').t, cell('H7').v, cell('H7').z], ['n', 1250.5, '#,##0.00']); assert.deepEqual([cell('J9').t, cell('J9').v], ['n', 12201]);
    assert.deepEqual([cell('I9').t, cell('I9').v], ['n', 300]);
    assert.equal(cell('E8').v, "'=HYPERLINK(\"x\")", 'formula-looking text keeps a leading quote'); assert.equal(cell('G9').v, "'-خصم / إيرادات");
    assert.equal(cell('K7').v, 'سارة'); assert.equal(cell('M7').v, 'حدائق الأهرام');
    for (const [a, c] of Object.entries(sheet)) if (a[0] !== '!' && c.t === 's') assert.ok(!/[٠-٩]/.test(c.v), 'English digits only: ' + a);
    // CSV still works
    cbtn.click(); for (let i = 0; i < 6; i++) await tick();
    assert.match(dl, /\.csv$/); const csv = await blob.text(); assert.ok(csv.replace(/^﻿/, '').startsWith('"الحساب","901"'), 'CSV content: ' + csv.slice(0, 40));
    assert.ok(csv.includes('"\'=HYPERLINK(""x"")"'), 'CSV formula guard kept');
  }
  console.log('account-statements-xlsx-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
