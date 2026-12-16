// ci:fast
// «استثمار ألاميدا» (owner 2026-12-12, then 2026-12-15 «طبّقها»): sono-dashboard tab — rules 9/10/11, DOM with the real roles.
//  * the math: per payout (every 4 months) partner share, owner margin, FX gain, the 4 cases, the payout dates.
//  * super admin (amidaCtx: canWrite + isSuper): every button — sub tabs, add/delete partner, partner popup (✕, Esc, click outside),
//    the 4 cases, record / undo a payout (saveSettings), archive (addArchive), PDF, Excel, refresh, archive popup (✕) with edit/save/
//    cancel/delete (updateArchive / deleteArchive) for new and old archive rows.
//  * Alameda investor role (amidaCtx: canWrite, not super): same tab, archive popup has ✕ but no edit/delete.
//  * old saved settings (pct of the whole principal): shown as is + «أرشفة الشروط القديمة وبدء شروط 2027» archives them and starts 2027.
//  * 2026-12-15: contract card (terms typed by hand), expandable totals, add/settle partner, close contract → old contracts, transfers → «إضافة لمبلغ الاستثمار» once + undo, receipts log, save failure keeps the screen, view only, DB column not added yet, amida-store ledger column.
//  * English digits only.
const { JSDOM } = require(require.resolve('jsdom', { paths: [process.env.SSMPD_TEST_MODULES || process.cwd()] }));
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const root = path.join(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8');
const tick = (ms = 20) => new Promise(r => setTimeout(r, ms));
const near = (a, b) => assert(Math.abs(a - b) < 0.01, a + ' ≈ ' + b);

function boot(settings, archive, ctxExtra) {
  const dom = new JSDOM('<!doctype html><body dir="rtl"><div id="pane-amida"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, calls = [];
  w.confirm = () => true; w.alert = m => calls.push(['alert', m]);
  w.eval(R('sono-dashboard/assets/js/charts.js'));
  let saved = JSON.parse(JSON.stringify(settings));
  let rows = JSON.parse(JSON.stringify(archive || []));
  w.SonoAmidaStore = {
    loadSettings: async () => JSON.parse(JSON.stringify(saved)),
    saveSettings: async (sb, s) => { saved = JSON.parse(JSON.stringify(s)); calls.push(['saveSettings', saved]); },
    addArchive: async (sb, e) => { calls.push(['addArchive', e]); rows.unshift({ id: 'n' + rows.length, created_at: '2027-05-01T10:00:00Z', principal: e.principal, annual_rate: e.annualRate, exchange_rate: e.exchangeRate, deduction: e.deduction, partners: e.partners, period_total: e.periodTotal, annual_total: e.annualTotal, note: e.note, created_by: e.createdBy }); },
    listArchive: async () => { calls.push(['listArchive']); return JSON.parse(JSON.stringify(rows)); },
    updateArchive: async (sb, id, e) => { calls.push(['updateArchive', id, e]); },
    deleteArchive: async (sb, id) => { calls.push(['deleteArchive', id]); rows = rows.filter(r => r.id !== id); }
  };
  w.SonoAuth = { user: () => ({ name: 'محمد عبدالعال' }) };
  w.SonoExport = { toPdfFromNodes: async (nodes, o) => { calls.push(['pdf', nodes.length, o.fileName, [...nodes].map(n => !!(n && n.textContent.length > 0))]); } };
  w.XLSX = { utils: { book_new: () => ({}), aoa_to_sheet: a => { calls.push(['xlsxRows', a]); return {}; }, book_append_sheet: () => {} }, writeFile: (wb, f) => calls.push(['xlsx', f]) };
  w.eval(R('sono-dashboard/assets/js/render-amida.js'));
  const el = w.document.getElementById('pane-amida');
  return { w, el, calls, saved: () => saved, ctx: Object.assign({ sb: {}, canWrite: true }, ctxExtra) };
}
const $ = (w, s) => w.document.querySelector(s);
const click = (w, s) => { const b = typeof s === 'string' ? $(w, s) : s; assert(b, 'button ' + s); b.click(); };
const typeIn = (w, node, v) => { node.value = v; node.dispatchEvent(new w.Event('input', { bubbles: true })); };
const noArabicDigits = (w, where) => assert(!/[٠-٩]/.test(w.document.body.textContent), 'English digits only: ' + where);

(async () => {
  /* ---------- 1) الحساب ---------- */
  {
    const { w } = boot({ principal: 0, annualRate: 38, exchangeRate: 86, deduction: 0, partners: [] });
    const Cx = w.SonoRenderAmida._calc;
    const P = Cx.payout({ amount: 10000, rate: 25, fx: 75 }, { R: 38, X: 86 });
    near(P.mine, 833.333); near(P.partnerEgp, 62500); near(P.spread, 433.333); near(P.spreadEgp, 37266.667); near(P.fxGain, 9166.667);
    near(P.cases.uu.partnerUsd, 833.333); near(P.cases.uu.himUsd, 433.333);
    near(P.cases.ee.partnerEgp, 62500); near(P.cases.ee.himEgp, 46433.333);
    near(P.cases.eu.partnerEgp, 62500); near(P.cases.eu.himUsd, 433.333); near(P.cases.eu.himEgp, 9166.667);
    near(P.cases.ue.partnerUsd, 833.333); near(P.cases.ue.himEgp, 37266.667);
    // Alameda pays alam*86 in EGP = partner + owner in the «both EGP» case
    near(P.alam * 86, P.cases.ee.partnerEgp + P.cases.ee.himEgp);
    assert.deepEqual([...Cx.schedule({ start: '2027-01-01', end: '2027-12-31' })], ['2027-05-01', '2027-09-01', '2028-01-01']);
    assert.deepEqual([...Cx.schedule({ start: '2027-03-01', end: '2028-02-29' })], ['2027-07-01', '2027-11-01', '2028-03-01']);
    assert.deepEqual([...Cx.schedule({ start: '', end: '' })], []);
    assert.deepEqual([...Cx.CASES.map(c => c.k)], ['uu', 'ee', 'eu', 'ue']);
  }

  /* ---------- 2) سوبر أدمن: كل الزراير ---------- */
  const newSettings = { principal: 50000, annualRate: 38, exchangeRate: 86, deduction: 5, partners: [
    { id: 'a', name: 'شريك أ', amount: 10000, rate: 25, fx: 75, start: '2027-01-01', end: '2027-12-31', payouts: [] }] };
  const oldArchive = [{ id: 'o1', created_at: '2026-08-01T10:00:00Z', principal: 100000, annual_rate: 35, exchange_rate: 75, deduction: 5,
    partners: [{ name: 'قديم', pct: 20, currency: 'egp' }], period_total: 11666.67, annual_total: 35000, note: 'قديم', created_by: 'x' }];
  {
    const T = boot(newSettings, oldArchive, { isSuper: true });
    const { w, el, calls } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    assert(!$(w, '#amLegacy') && $(w, '#amidaBox'), 'new terms view');
    assert.equal($(w, '#amRate').value, '38'); assert.equal($(w, '#amExRate').value, '86');
    // «الإجماليات» first: contract card + expandable totals
    assert(!$(w, '#amTotalsPane').hidden && $(w, '#amPartnersPane').hidden && $(w, '#amTabTotals').getAttribute('aria-selected') === 'true');
    assert.equal($(w, '#amCName').textContent, 'عقد رقم 1');
    assert.equal($(w, '#amGt').textContent, '60,000.00$', 'grand total = his money + partners');
    assert.equal($(w, '#amNx').textContent, '591,100 ج', 'next payout: 50000×38%÷3×86 + partner rate and FX difference');
    assert(/رأس مالك/.test($(w, '#amOwners').textContent) && /رصيد شريك أ/.test($(w, '#amOwners').textContent));
    const tt = $(w, '#amYear').textContent;
    assert(/60,000/.test(tt) && /19,000/.test(tt) && /1,300/.test(tt) && /20,300/.test(tt) && /27,500 ج/.test(tt), 'year: in, own, margin, his total, FX ' + tt);
    // sub tabs
    click(w, '#amTabPartners');
    assert(!$(w, '#amPartnersPane').hidden && $(w, '#amTotalsPane').hidden && $(w, '#amTransfersPane').hidden && $(w, '#amReceiptsPane').hidden);
    assert(/\$833/.test($(w, '#amidaResults').textContent) && /62,500 ج/.test($(w, '#amidaResults').textContent), 'payout $ + grey EGP');
    assert(/\$433/.test($(w, '#amidaResults').textContent) && /9,167 ج/.test($(w, '#amidaResults').textContent), 'owner margin + FX');
    assert(/01\/05\/2027/.test($(w, '#amidaResults').textContent), 'next payout date');
    // balance comes from the partner's money (read only); typing a rate keeps the same input and updates the results
    assert.equal($(w, '.prow .pAmt').value, '10,000.00$'); assert($(w, '.prow .pAmt').readOnly);
    const rt = $(w, '.prow .pRate'); typeIn(w, rt, '30');
    assert.equal($(w, '.prow .pRate'), rt, 'input not rebuilt while typing');
    assert(/\$1,000/.test($(w, '#amidaResults').textContent));
    typeIn(w, rt, '25');
    assert(!$(w, '#btnAddAmPartner') && !$(w, '.btnDelP'), 'a partner with money leaves only by settling');
    click(w, '#amTabTransfers'); assert(!$(w, '#amTransfersPane').hidden && $(w, '#amPartnersPane').hidden);
    click(w, '#amTabReceipts'); assert(!$(w, '#amReceiptsPane').hidden);
    click(w, '#amTabPartners');
    // partner popup
    click(w, '.amPOpen'); let m = $(w, '#amPartnerModal');
    assert(m && $(w, '#amPModalClose') && /×/.test($(w, '#amPModalClose').textContent), 'popup with ✕ (rule 10)');
    assert(/01\/01\/2027/.test(m.textContent) && /31\/12\/2027/.test(m.textContent), 'start + contract end');
    const expect = { uu: [/\$833/, /\$433/], ee: [/62,500 ج/, /46,433 ج/], eu: [/62,500 ج/, /\$433 \+ 9,167 ج/], ue: [/\$833/, /37,267 ج/] };
    for (const k of ['ee', 'eu', 'ue', 'uu']) {
      click(w, `#amPartnerModal .amCase[data-case="${k}"]`);
      const b = $(w, `#amPartnerModal .amCase[data-case="${k}"]`);
      assert.equal(b.getAttribute('aria-pressed'), 'true', k);
      const res = $(w, '#amCaseResult').textContent;
      assert(expect[k][0].test(res) && expect[k][1].test(res), k + ': ' + res);
    }
    click(w, '#amPartnerModal .amCase[data-case="ee"]');
    assert(/سجّل دفعة 01\/05\/2027/.test($(w, '#amRecordPayout').textContent));
    click(w, '#amRecordPayout'); await tick();
    let sv = calls.filter(c => c[0] === 'saveSettings').pop()[1];
    const pay = sv.partners[0].payouts[0];
    assert.equal(pay.due, '2027-05-01'); assert.equal(pay.case, 'ee'); near(pay.partnerEgp, 62500); near(pay.himEgp, 46433.33);
    assert(/اتصرفت/.test($(w, '#amPartnerModal').textContent) && /سجّل دفعة 01\/09\/2027/.test($(w, '#amRecordPayout').textContent), 'paid row + next due');
    click(w, '#amPartnerModal .amUndoPay'); await tick();
    sv = calls.filter(c => c[0] === 'saveSettings').pop()[1];
    assert.equal(sv.partners[0].payouts.length, 0, 'undo payout');
    click(w, '#amPModalClose'); assert(!$(w, '#amPartnerModal'), '✕ closes');
    click(w, '.amPOpen'); w.document.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert(!$(w, '#amPartnerModal'), 'Esc closes');
    click(w, '.amPOpen'); $(w, '#amPartnerModal').dispatchEvent(new w.MouseEvent('click', { bubbles: true })); assert(!$(w, '#amPartnerModal'), 'outside click closes');
    // archive / pdf / excel / refresh
    $(w, '#amNote').value = 'دفعة مايو';
    click(w, '#btnAmArchive'); await tick();
    const ar = calls.find(c => c[0] === 'addArchive')[1];
    assert.equal(ar.principal, 50000); assert.equal(ar.annualRate, 38); assert.equal(ar.exchangeRate, 86); assert.equal(ar.note, 'دفعة مايو');
    assert.equal(ar.partners[0].amount, 10000); near(ar.partners[0].spreadUsd, 433.33); near(ar.annualTotal, 22800);
    click(w, '#btnAmPdf'); await tick();
    const pdf = calls.find(c => c[0] === 'pdf'); assert.equal(pdf[1], 2); assert(/ألاميدا/.test(pdf[2])); assert.deepEqual(pdf[3], [true, true]);
    assert($(w, '#amTotalsPane').hidden, 'pane visibility restored after PDF');
    click(w, '#btnAmXlsx');
    assert(calls.find(c => c[0] === 'xlsx'));
    const xr = calls.find(c => c[0] === 'xlsxRows')[1]; assert(!/[٠-٩]/.test(JSON.stringify(xr)), 'Excel English digits');
    const before = calls.filter(c => c[0] === 'listArchive').length;
    click(w, '#btnAmRefresh'); await tick(); assert(calls.filter(c => c[0] === 'listArchive').length > before);
    // archive popup — new entry: view, ✕, edit, cancel, save, delete
    const rowsTr = w.document.querySelectorAll('#amArchiveList .arow'); assert.equal(rowsTr.length, 2);
    click(w, rowsTr[0]); assert($(w, '#amArchiveModal #amModalClose'), 'archive popup ✕');
    assert(/دفعة مايو/.test($(w, '#amArchiveModal').textContent) && /\$433/.test($(w, '#amArchiveModal').textContent));
    click(w, '#amModalClose'); assert(!$(w, '#amArchiveModal'));
    click(w, w.document.querySelectorAll('#amArchiveList .arow')[0]); click(w, '#amModalEdit');
    assert($(w, '#amArchiveModal .eAmt') && !$(w, '#amEDed'), 'new-format edit form');
    click(w, '#btnEAddPartner'); assert.equal(w.document.querySelectorAll('#amArchiveModal .erow').length, 2);
    click(w, w.document.querySelectorAll('#amArchiveModal .btnEDelP')[1]); assert.equal(w.document.querySelectorAll('#amArchiveModal .erow').length, 1);
    click(w, '#amModalCancel'); assert($(w, '#amModalEdit'), 'cancel → view');
    click(w, '#amModalEdit'); $(w, '#amArchiveModal .eRate').value = '30';
    click(w, '#amModalSave'); await tick();
    const up = calls.find(c => c[0] === 'updateArchive'); assert.equal(up[2].partners[0].rate, 30); near(up[2].partners[0].spreadUsd, 266.67);
    assert(!$(w, '#amArchiveModal'));
    // old archive entry still opens with its own table
    click(w, [...w.document.querySelectorAll('#amArchiveList .arow')].find(r => r.dataset.id === 'o1'));
    assert(/جنيه مصري/.test($(w, '#amArchiveModal').textContent) && /الاستقطاع/.test($(w, '#amArchiveModal').textContent), 'old entry view');
    click(w, '#amModalEdit'); assert($(w, '#amArchiveModal .ePct') && $(w, '#amEDed'), 'old-format edit form');
    click(w, '#amModalSave'); await tick();
    assert.equal(calls.filter(c => c[0] === 'updateArchive').pop()[2].partners[0].pct, 20);
    click(w, [...w.document.querySelectorAll('#amArchiveList .arow')].find(r => r.dataset.id === 'o1'));
    click(w, '#amModalDelete'); await tick();
    assert.deepEqual(calls.find(c => c[0] === 'deleteArchive'), ['deleteArchive', 'o1']);
    noArabicDigits(w, 'super');
  }

  /* ---------- 3) دور «مستثمر الأميدا»: مفيش تعديل/حذف في الأرشيف ---------- */
  {
    const T = boot(newSettings, oldArchive, { isSuper: false });
    const { w, el } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    click(w, '.amPOpen'); assert($(w, '#amPModalClose')); click(w, '#amPModalClose');
    click(w, '#amArchiveList .arow');
    assert($(w, '#amModalClose') && !$(w, '#amModalEdit') && !$(w, '#amModalDelete'), 'investor: view only');
    click(w, '#amModalClose'); assert(!$(w, '#amArchiveModal'));
    noArabicDigits(w, 'investor');
  }

  /* ---------- 4) الإعداد القديم → أرشفة وبدء 2027 ---------- */
  {
    const T = boot({ principal: 100000, annualRate: 35, exchangeRate: 75, deduction: 5, partners: [
      { id: 'x1', name: 'شريك قديم', pct: 20, currency: 'egp' }, { id: 'x2', name: '', pct: '', currency: 'usd' }] }, [], { isSuper: true });
    const { w, el, calls } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    assert($(w, '#amLegacy') && !$(w, '#amidaBox'), 'old settings shown as is');
    assert(/شريك قديم/.test($(w, '#amLegacy').textContent) && /\$6,667/.test($(w, '#amLegacy').textContent));
    click(w, '#btnAmStartNew'); await tick(40);
    const ar = calls.find(c => c[0] === 'addArchive')[1];
    assert(/35%/.test(ar.note) && /75/.test(ar.note)); assert.equal(ar.partners[0].pct, 20); assert.equal(ar.annualRate, 35);
    const s = T.saved();
    assert.equal(s.annualRate, 40); assert.equal(s.exchangeRate, 86); assert.equal(s.deduction, 5);
    assert.deepEqual(s.partners.map(p => [p.name, p.amount, p.start, p.end]), [['شريك قديم', 0, '2027-01-01', '2027-12-31']]);
    assert.equal(s.ledger.no, 1); assert.equal(s.principal, 100000, 'his money carried into the new terms');
    assert(!$(w, '#amLegacy') && $(w, '#amidaBox'), 'switched to the 2027 view');
    assert.equal(w.document.querySelectorAll('.prow').length, 1);
    noArabicDigits(w, 'legacy');
  }

  /* ---------- 5) مفيش إعداد محفوظ → شروط 2027 جاهزة ---------- */
  {
    const T = boot({ principal: 0, annualRate: 0, exchangeRate: 75, deduction: 5, partners: [] }, []);
    const { w, el } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    assert.equal($(w, '#amRate').value, '40'); assert.equal($(w, '#amExRate').value, '86');
    assert(/لا توجد توزيعات مؤرشفة/.test($(w, '#amArchiveList').textContent));
  }

  /* ---------- 6) العقود والشركاء والتحويلات والاستلامات (محمد 2026-12-15) ---------- */
  const ledgerSettings = () => ({ principal: 0, annualRate: 40, exchangeRate: 86, deduction: 0,
    partners: [{ id: 'h', name: 'شريكة', amount: 1000, rate: 25, fx: 70, start: '2027-01-01', end: '2027-12-31', payouts: [],
      parts: [{ id: 'a', l: 'رصيد قديم', usd: 1000 }] }],
    ledger: { no: 1, start: '2027-01-01',
      mine: [{ id: 'm1', l: 'رصيدك القديم', usd: 10000, s: 'قبل يناير', kids: [{ l: 'جزء', usd: 10000 }] }],
      ret: { title: 'عائدك في الـ3 شهور اللي فاتوا', egp: 1000, usd: 18.45, fx: 54.2, parts: [{ l: 'عائد مبلغك', egp: 1000, s: 'تجربة' }] },
      transfers: [{ id: 't0', label: 'قبل يناير', m: 'رصيد', usd: 10000, st: 'base' },
        { id: 't1', date: '2027-02-01', m: 'موني جرام', usd: 500, to: 'مستلم', ref: '11', col: '2027-02-02', st: 'new' }],
      receipts: [{ id: 'r0', label: 'آخر 3 شهور', pay: 'عائد', egp: 1000, note: 'تجربة', no: 1 }] } });
  const lastSave = calls => calls.filter(c => c[0] === 'saveSettings').pop()[1];
  const submit = (w, s) => $(w, s).dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true }));
  {
    const T = boot(ledgerSettings(), [], { isSuper: true });
    const { w, el, calls } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    assert.equal($(w, '#amCName').textContent, 'عقد رقم 1');
    assert.equal($(w, '#amGt').textContent, '11,000.00$');
    assert.equal($(w, '#amNx').textContent, '120,300 ج', '10000×40%÷3×86 + (rate 40 vs 25 + FX 86 vs 70 on 1000)');
    assert(/عائدك في الـ3 شهور اللي فاتوا/.test($(w, '#amRetBox').textContent) && /1,000 ج/.test($(w, '#amRetBox').textContent));
    assert(/جزء/.test($(w, '#amOwners').textContent), 'his capital opens to its parts');
    assert.equal($(w, '#amOc').textContent, 'لسه مفيش');
    // transfers: old balance is tagged, the new one gets the button → pick who → add once → undo
    assert(/رصيد قديم/.test($(w, '#amTb').textContent));
    assert.equal(w.document.querySelectorAll('#amTb [data-add]').length, 1);
    click(w, '#amTb [data-add="1"]'); assert($(w, '#amW1') && $(w, '#amTb [data-ok="1"]'));
    click(w, '#amTb [data-cx="1"]'); assert(!$(w, '#amW1'));
    click(w, '#amTb [data-add="1"]'); $(w, '#amW1').value = 'mine'; click(w, '#amTb [data-ok="1"]'); await tick();
    let sv = lastSave(calls);
    assert.equal(sv.principal, 10500); assert.equal(sv.ledger.transfers[1].st, 'added'); assert.equal(sv.ledger.mine.length, 2);
    assert.equal($(w, '#amGt').textContent, '11,500.00$');
    assert(!$(w, '#amTb [data-add]') && $(w, '#amTb [data-un="1"]'), 'added once, undo shown');
    click(w, '#amTb [data-un="1"]'); await tick();
    sv = lastSave(calls); assert.equal(sv.principal, 10000); assert.equal(sv.ledger.transfers[1].st, 'new');
    click(w, '#amTb [data-add="1"]'); $(w, '#amW1').value = 'h'; click(w, '#amTb [data-ok="1"]'); await tick();
    sv = lastSave(calls); assert.equal(sv.partners[0].amount, 1500, 'transfer added to the partner'); assert.equal(sv.principal, 10000);
    click(w, '#amTb [data-un="1"]'); await tick();
    // new transfer
    click(w, '#amNewT'); assert(!$(w, '#amFormT').hidden);
    $(w, '#amTU').value = '300'; $(w, '#amTP').value = 'مستلم'; submit(w, '#amFormT'); await tick();
    sv = lastSave(calls); assert.equal(sv.ledger.transfers.length, 3); assert.equal(sv.ledger.transfers[2].usd, 300); assert.equal(sv.ledger.transfers[2].st, 'new');
    assert($(w, '#amFormT').hidden && $(w, '#amTb [data-add="2"]'));
    // receipts
    click(w, '#amNewR'); $(w, '#amRS').value = 'دفعة مايو'; $(w, '#amRE').value = '5000'; submit(w, '#amFormR'); await tick();
    sv = lastSave(calls); assert.equal(sv.ledger.receipts.length, 2); assert.equal(sv.ledger.receipts[1].no, 1);
    assert(/دفعة مايو/.test($(w, '#amRb').textContent) && /5,000 ج/.test($(w, '#amRb').textContent));
    // add partner (name, amount, rate, FX); difference vs Alameda goes to him
    click(w, '#amAddP'); assert.equal($(w, '#amPR').value, '25');
    $(w, '#amPN').value = 'شريك ب'; $(w, '#amPA').value = '2000'; $(w, '#amPR').value = '30'; $(w, '#amPF').value = '80';
    submit(w, '#amFormP'); await tick();
    sv = lastSave(calls);
    const pb = sv.partners.find(p => p.name === 'شريك ب');
    assert.equal(pb.amount, 2000); assert.equal(pb.rate, 30); assert.equal(pb.fx, 80); assert.equal(pb.start, '2027-01-01'); assert.equal(pb.end, '2027-12-31');
    assert.equal($(w, '#amGt').textContent, '13,000.00$');
    assert.equal($(w, '#amNx').textContent, '127,233 ج', '+ (2000×(40−30)%÷3)×86 + (2000×30%÷3)×(86−80)');
    // partner card: rate edit keeps the input and updates the numbers
    const pr = $(w, `#amOwners input[data-p="${pb.id}"][data-k="rate"]`); typeIn(w, pr, '40');
    assert.equal($(w, `#amOwners input[data-p="${pb.id}"][data-k="rate"]`), pr);
    assert.equal($(w, '#amNx').textContent, '121,900 ج'); typeIn(w, pr, '30');
    // settle partner → leaves the total, shows in «شركاء خرجوا»
    click(w, `#amOwners [data-settle="${pb.id}"]`);
    assert($(w, '#amLgModal') && $(w, '#amLgClose')); assert.equal($(w, '#amXA').value, '2000');
    $(w, '#amXN').value = 'تجربة'; submit(w, '#amSettleForm'); await tick();
    assert(!$(w, '#amLgModal'));
    sv = lastSave(calls);
    assert(!sv.partners.find(p => p.name === 'شريك ب')); assert.equal(sv.ledger.exited.length, 1); assert.equal(sv.ledger.exited[0].balance, 2000);
    assert.equal($(w, '#amGt').textContent, '11,000.00$');
    assert(/شريك ب · خرج/.test($(w, '#amExBox').textContent) && /اتصفّى/.test($(w, '#amFlash').textContent));
    // contract terms typed by hand: same input, numbers update
    const rate = $(w, '#amRate'); typeIn(w, rate, '45');
    assert.equal($(w, '#amRate'), rate); assert.notEqual($(w, '#amNx').textContent, '120,300 ج'); typeIn(w, rate, '40');
    assert.equal($(w, '#amNx').textContent, '120,300 ج');
    click(w, '#amTb [data-add="2"]'); click(w, '#amTb [data-ok="2"]'); await tick();   /* 300$ for him, before closing */
    // close the contract and open a new one: balances carry over, the old one goes to «التعاقدات القديمة»
    click(w, '#amCloseBtn'); assert($(w, '#amLgModal #amNStart'));
    $(w, '#amNEnd').value = '2027-12-31'; $(w, '#amNStart').value = '2028-01-01'; $(w, '#amNRate').value = '42'; $(w, '#amNFx').value = '90';
    $(w, '#amLgModal [data-np="h"][data-k="rate"]').value = '27';
    submit(w, '#amCloseForm'); await tick();
    sv = lastSave(calls);
    assert.equal(sv.ledger.no, 2); assert.equal(sv.annualRate, 42); assert.equal(sv.exchangeRate, 90); assert.equal(sv.ledger.start, '2028-01-01');
    assert.equal(sv.ledger.old.length, 1); assert.equal(sv.ledger.old[0].no, 1); assert.equal(sv.ledger.old[0].total, 11300);
    assert.equal(sv.ledger.old[0].receipts, 2); assert.equal(sv.ledger.old[0].exited.length, 1); assert.equal(sv.ledger.exited.length, 0);
    assert.deepEqual(sv.ledger.mine.map(m => [m.l, m.usd]), [['منقول من عقد رقم 1', 10300]]);
    const h = sv.partners.find(p => p.id === 'h');
    assert.equal(h.rate, 27); assert.equal(h.fx, 70); assert.equal(h.start, '2028-01-01'); assert.equal(h.end, '2028-12-31'); assert.equal(h.amount, 1000);
    assert.equal($(w, '#amCName').textContent, 'عقد رقم 2'); assert.equal($(w, '#amRate').value, '42');
    assert.equal($(w, '#amOc').textContent, '1 عقد');
    assert(/عقد رقم 1 · 01\/01\/2027 لـ 31\/12\/2027/.test($(w, '#amOl').textContent) && /ألاميدا 40% بسعر 86/.test($(w, '#amOl').textContent));
    assert(/اتقفل عقد رقم 1/.test($(w, '#amFlash').textContent));
    // a transfer counted in the closed contract can't be undone, nothing changes
    click(w, '#amTb [data-un="2"]'); await tick();
    assert(/مش هينفع التراجع/.test($(w, '#amFlash').textContent)); assert.equal(lastSave(calls).ledger.no, 2);
    assert.equal($(w, '#amGt').textContent, '11,300.00$');
    noArabicDigits(w, 'ledger');
  }
  /* save fails → nothing changes on screen */
  {
    const T = boot(ledgerSettings(), [], { isSuper: true });
    const { w, el } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    w.SonoAmidaStore.saveSettings = async () => { throw new Error('انقطع الاتصال'); };
    click(w, '#amTb [data-add="1"]'); click(w, '#amTb [data-ok="1"]'); await tick();
    assert.equal($(w, '#amGt').textContent, '11,000.00$'); assert($(w, '#amTb [data-add="1"]'));
    assert(/انقطع الاتصال/.test($(w, '#amFlash').textContent) && $(w, '#amFlash .bad'));
  }
  /* view only, and DB column not added yet */
  {
    const T = boot(ledgerSettings(), [], { isSuper: false, canWrite: false });
    const { w, el } = T;
    await w.SonoRenderAmida.render(el, T.ctx); await tick();
    assert(!$(w, '#amAddP') && !$(w, '#amCloseBtn') && !$(w, '#amTb [data-add]') && !$(w, '#amNewT') && !$(w, '#amNewR') && !$(w, '[data-settle]'));
    assert($(w, '#amRate').disabled); assert.equal($(w, '#amGt').textContent, '11,000.00$');
    const s2 = ledgerSettings(); s2.ledger = null; s2.principal = 7000;
    const U = boot(s2, [], { isSuper: true });
    await U.w.SonoRenderAmida.render(U.el, U.ctx); await tick();
    assert($(U.w, '#amNoLedger') && !$(U.w, '#amCloseBtn') && !$(U.w, '#amAddP'));
    assert.equal($(U.w, '#amGt').textContent, '8,000.00$', 'his money from principal until the column exists');
  }

  /* ---------- 7) amida-store: عمود ledger (ولو لسه ما اتضافش في القاعدة) ---------- */
  for (const hasCol of [true, false]) {
    const dom = new JSDOM('<!doctype html><body></body>', { runScripts: 'outside-only' });
    const w = dom.window, log = [];
    const row = { principal: 5, annual_rate: 40, exchange_rate: 86, deduction: 0, partners: [], ledger: { no: 3 } };
    w.sbFake = { from: () => ({
      select: cols => ({ eq: () => ({ maybeSingle: async () => {
        log.push(['select', cols]);
        if (/ledger/.test(cols) && !hasCol) return { data: null, error: { message: 'column amida_settings.ledger does not exist' } };
        const d = Object.assign({}, row); if (!hasCol) delete d.ledger; return { data: d, error: null };
      } }) }),
      upsert: async r => { log.push(['upsert', r]); return { error: null }; }
    }) };
    w.eval(R('sono-dashboard/assets/js/amida-store.js'));
    const s = await w.SonoAmidaStore.loadSettings(w.sbFake);
    assert.equal(s.principal, 5);
    if (hasCol) assert.equal(s.ledger.no, 3); else assert.equal(s.ledger, null);
    await w.SonoAmidaStore.saveSettings(w.sbFake, Object.assign(s, { ledger: { no: 4 } }));
    const up = log.find(l => l[0] === 'upsert')[1];
    assert.equal('ledger' in up, hasCol, 'ledger saved only when the column exists');
    if (hasCol) assert.equal(up.ledger.no, 4);
  }

  const src = R('sono-dashboard/assets/js/render-amida.js');
  assert(!/toLocale\w*\(\s*['"]ar(-EG)?['"]/.test(src), 'no Arabic-digit locale in the tab');
  console.log('PASS sono amida alameda: math, 4 cases, payout dates, every button for super + investor, ✕ on both popups, old settings → 2027, contracts/partners/transfers/receipts, English digits.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
