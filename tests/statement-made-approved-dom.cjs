// ci:fast
// «كشف الخزينة»: «عملها» و«اعتمدها» بدل «المستخدم» (owner 2026-12-07 «دا محتاج يبقي اوضح», mig 20261206710000). The statement rows ask
// public.clinic_finance_entry_people for their entries; the screen shows two columns (who filed it / who approved it, «—» when nobody),
// print keeps one «عملها / اعتمدها» column (A4 width), Excel has two columns. Without the server answer: the poster, as before.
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
    const data = { me: 'fm', can_create: true, can_review: true, finance_accounts: [{ code: '901', name: 'الخزينة الرئيسية', kind: 'asset' }], registers: [{ id: 'reg', account_code: '901', treasury_kind: 'main', name: 'الخزينة الرئيسية' }], active_shifts: [] };
    const peopleCalls = []; w.SSMPDDb = { client: { rpc: async (n, a) => { peopleCalls.push([n, a]); return { data: n === 'clinic_finance_entry_people' ? { e0: { made_by: 'زينة', approved_by: 'محمد عبدالعال' }, e1: { made_by: 'سارة', approved_by: null } } : null }; } }, financeAccountStatement: async (code, from, to, children, reg, offset, limit) => {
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
    assert.equal(peopleCalls[0][0], 'clinic_finance_entry_people'); assert.deepEqual([...peopleCalls[0][1].p_entries], ['e0', 'e1', 'e2']);
    const t = d.querySelectorAll('[data-fas-output] table')[0], ths = [...t.querySelectorAll('th')].map((x) => x.textContent);
    assert.ok(ths.includes('عملها') && ths.includes('اعتمدها') && !ths.includes('المستخدم') && !ths.includes('مين عمل الحركة'), 'two columns: ' + ths.join('|'));
    const iM = ths.indexOf('عملها'), iA = ths.indexOf('اعتمدها'), rows = [...t.querySelectorAll('tbody tr')].map((tr) => [...tr.children].map((c) => c.textContent));
    assert.deepEqual(rows.map((r) => [r[iM], r[iA]]), [['زينة', 'محمد عبدالعال'], ['سارة', '—'], ['سارة', '—']], 'made / approved per row (fallback to the poster)');
    // Excel: two columns with the same values
    q('[data-fas-export]').click(); for (let i = 0; i < 8; i++) await tick();
    const ws = written.wb.Sheets[written.wb.SheetNames[0]], all = []; Object.keys(ws).filter((k) => k[0] !== '!').forEach((k) => { const p = dec(k); (all[p.r] = all[p.r] || [])[p.c] = ws[k].v; });
    const hr = all.findIndex((r) => r && r.includes('عملها')); assert.ok(hr > 0, 'Excel header'); const cM = all[hr].indexOf('عملها'), cA = all[hr].indexOf('اعتمدها');
    assert.equal(cA, cM + 1); assert.equal(all[hr + 1][cM], 'زينة'); assert.equal(all[hr + 1][cA], 'محمد عبدالعال'); assert.ok(!all[hr + 2][cA], 'empty when nobody approved');
  }
  console.log('statement made / approved: ok');
})().catch((e) => { console.error(e); process.exit(1); });
