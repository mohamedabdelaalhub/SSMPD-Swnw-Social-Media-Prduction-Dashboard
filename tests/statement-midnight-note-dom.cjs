// ci:fast
// «كشف الخزينة»: a shift that stayed open past midnight (owner 2026-12-07) — its after-midnight movements are on the NEXT business day, so a
// one-day statement warns: «في الفترة دي ورديات فضلت مفتوحة بعد 12 بالليل…» with the drawer, cashier and times, and «زوّد يوم» extends «إلى»
// by one day and reloads. Shifts that closed the same day, or of another drawer, are not listed. No server change.
const fs = require('fs'), assert = require('assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const enc = (r, c) => { let s = '', n = c + 1; while (n) { const m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); } return s + (r + 1); };
const dec = (a) => { const m = /^([A-Z]+)(\d+)$/.exec(a); let c = 0; for (const ch of m[1]) c = c * 26 + ch.charCodeAt(0) - 64; return { r: Number(m[2]) - 1, c: c - 1 }; };
(async () => {
  for (const kind of ['treasury-statement']) {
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
    const data = { me: 'fm', can_create: true, can_review: true, finance_accounts: [{ code: '901', name: 'الخزينة الرئيسية', kind: 'asset' }], registers: [{ id: 'reg', account_code: '901', treasury_kind: 'main', name: 'الخزينة الرئيسية' }], active_shifts: [],
      shifts: [{ id: 'sh1', register_id: 'reg', register_name: 'الخزينة الرئيسية', cashier_name: 'زينة', opened_at: '2026-11-30T18:00:00Z', closed_at: '2026-11-30T23:40:00Z' },
               { id: 'sh2', register_id: 'reg', register_name: 'الخزينة الرئيسية', cashier_name: 'منار', opened_at: '2026-11-30T08:00:00Z', closed_at: '2026-11-30T16:00:00Z' },
               { id: 'sh3', register_id: 'other', register_name: 'خزينة تانية', opened_at: '2026-11-30T18:00:00Z', closed_at: '2026-11-30T23:30:00Z' }] };
    const loads = []; w.SSMPDDb = { financeAccountStatement: async (code, from, to, children, reg, offset, limit) => { loads.push([from, to]);
      const all = Array.from({ length: 3 }, (_, i) => ({ serial: i + 1, business_date: '2026-11-0' + (i + 1), event_no: 100 + i, entry_id: 'e' + i, reference: i === 1 ? '=HYPERLINK("x")' : 'REF-' + (i + 1), account: '901', account_name: 'الخزينة الرئيسية',
        description: i === 2 ? '-خصم' : 'تحصيل كشف', counterpart: 'إيرادات', source: i === 2 ? 'shift_expense' : 'reception_invoice_payment', created_at: '2026-11-0' + (i + 1) + 'T07:1' + i + ':00Z',
        recipient: i === 2 ? 'محل تجريبي' : undefined, payment_method: i === 2 ? undefined : 'cash', patient_name: i === 2 ? undefined : 'مريض تجريبي ' + (i + 1),
        doctor_names: i === 0 ? 'د. أ' : i === 1 ? 'د. أ، د. ب' : undefined, department_names: i === 1 ? 'الأشعة' : undefined, service_names: i === 0 ? 'كشف' : i === 1 ? 'سونار، كشف' : undefined, debit: i === 2 ? 0 : 1250.5, credit: i === 2 ? 300 : 0, balance: 10000 + 1250.5 * Math.min(i + 1, 2) - (i === 2 ? 300 : 0), actor_name: 'سارة', register_name: 'الخزينة الرئيسية', branch: 'حدائق الأهرام' }));
      const nc = reg ? { count: 2, total: 1050, totals: { instapay: 450, pos: 600 }, rows: [{ created_at: '2026-11-02T08:15:00Z', payment_method: 'instapay', patient_name: 'مريض تجريبي 4', doctor_names: 'د. ب', service_names: 'سونار', amount: 450, reference: 'IPN-1' }, { created_at: '2026-11-03T10:00:00Z', payment_method: 'pos', patient_name: 'مريض تجريبي 5', doctor_names: 'د. أ', service_names: 'كشف', amount: 600, reference: '=POS' }] } : undefined;
      return { code: '901', name: 'الخزينة الرئيسية', from, to, count: 3, opening: 10000, debit: 2501, credit: 300, closing: 12201, asof: 1, offset, rows: all.slice(offset, offset + limit), noncash: nc }; } };
    for (const p of ['finance/finance-treasury', 'finance/finance-account-statements', 'finance/finance-cash']) w.eval(fs.readFileSync('assets/js/' + p + '.js', 'utf8'));
    const h = w.SSMPDFinanceCash.helpers, tick = () => new Promise((r) => setImmediate(r)), q = (s) => d.querySelector(s);
    w.SSMPDFinanceControls.act(kind, kind === 'account-statement' ? '901' : '', data, h); await tick(); await tick();
    if (kind === 'account-statement') { q('form.fas-filters').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(); await tick(); }
    const f = q('form.fas-filters'); f.elements.from.value = '2026-11-30'; f.elements.to.value = '2026-11-30'; f.dispatchEvent(new w.Event('submit', { cancelable: true })); for (let i = 0; i < 6; i++) await tick();
    const note = q('[data-fas-midnight]'); assert.ok(note, 'warning shown');
    assert.match(note.textContent, /فضلت مفتوحة بعد 12 بالليل/); assert.match(note.textContent, /زينة/); assert.ok(!/منار/.test(note.textContent), 'same-day shift not listed'); assert.ok(!/خزينة تانية/.test(note.textContent), 'other drawer not listed');
    q('[data-fas-plusday]').click(); for (let i = 0; i < 6; i++) await tick();
    assert.equal(f.elements.to.value, '2026-12-01', '«إلى» + 1 day'); assert.deepEqual(loads[loads.length - 1].slice(0, 2), ['2026-11-30', '2026-12-01'], 'reloaded with the new period');
    assert.equal(q('[data-fas-midnight]'), null, 'no warning once the next day is included');
  }
  console.log('statement midnight note: ok');
})().catch((e) => { console.error(e); process.exit(1); });
