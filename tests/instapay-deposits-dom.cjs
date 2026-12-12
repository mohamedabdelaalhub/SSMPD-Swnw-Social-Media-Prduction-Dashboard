// ci:fast
// «توريد كاش الوردية بانستاباي» (20261205470000) — assets/js/finance/finance-instapay-deposits.js + the «سلّم الوردية» button
// (assets/js/reception/peer-handover.js) + «للمراجعة النهاردة» (assets/js/today/today-review-inbox.js). Rules 9 / 10 / 12: every button is
// clicked as the real role (cashier / super admin / financial manager), every window has ✕, the report search is typed into.
// Sample data only — no real names or numbers.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs');
const read = f => fs.readFileSync(path.join(__dirname, '..', 'assets', 'js', f), 'utf8');
const tick = ms => new Promise(r => setTimeout(r, ms || 25));
const ME = '0c000000-0000-4000-8000-00000000000c', WS = '11111111-1111-4111-8111-111111111111', SH = 'e1000000-0000-4000-8000-0000000000e1';
const ACC = [
  { id: 'ac-1', kind: 'company', name: 'حساب الشركة', provider: 'بنك', last4: '••4821', pay_link: 'https://ipn.eg/S/test/instapay/abc', daily_limit: 5000, today: 4500 },
  { id: 'ac-2', kind: 'company', name: 'محفظة الشركة', provider: 'محفظة', last4: '••7730', pay_link: '', daily_limit: null, today: 0 },
  { id: 'ac-3', kind: 'owner', name: 'حساب المالك', provider: 'بنك', last4: '••1190', pay_link: 'https://ipn.eg/S/owner/x', owner: 'م. تجربة', daily_limit: null, today: 0 }];
function env(role) {
  const dom = new JSDOM('<!doctype html><html><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, calls = [], uploads = [], toasts = [], opened = [];
  w.SSMPDAuth = { currentAdmin: { id: ME, role } }; w.SSMPDRoles = { hasAnyRole: (a, l) => l.indexOf(a.role) >= 0, rolesOf: a => [a.role] };
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k]) };
  w.SSMPDPaymentProof = { open: p => opened.push(p) };
  // the QR library is the repo's cdnjs qrcodejs; here a stub that draws a canvas
  w.QRCode = function (el, o) { const c = w.document.createElement('canvas'); c.setAttribute('data-text', o.text); c.toDataURL = () => 'data:image/png;base64,AAAA'; el.appendChild(c); };
  w.QRCode.CorrectLevel = { M: 0 };
  let reply = {};
  w.SSMPDDb = { client: {
    rpc: (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]); const r = typeof reply[n] === 'function' ? reply[n](a) : reply[n]; return Promise.resolve(r instanceof Error ? { data: null, error: { message: r.message } } : { data: r === undefined ? {} : r, error: null }); },
    storage: { from: b => ({ upload: (p, f, o) => { uploads.push([b, p, f.name]); return Promise.resolve({ data: {}, error: null }); } }) } } };
  w.eval(read('finance/finance-instapay-deposits.js'));
  return { w, d: w.document, calls, uploads, toasts, opened, set: (k, v) => { reply[k] = v; } };
}
function file(w, name) { return new w.File(['x'], name || 'proof.jpg', { type: 'image/jpeg' }); }
function setFile(t, input, f) { Object.defineProperty(input, 'files', { value: [f], configurable: true }); }
function submit(t, form) { form.dispatchEvent(new t.w.Event('submit', { cancelable: true })); }
const pick = (t, sel) => { const el = t.d.querySelector(sel); el.checked = true; el.dispatchEvent(new t.w.Event('change', { bubbles: true })); };

(async () => {
  // ------------------------------------------------------------------ cashier (reception, own open shift)
  {
    const t = env('reception');
    t.set('clinic_finance_instapay', a => a.p_action === 'options' ? { shift_id: SH, cash: 3500, register: 'خزينة 1', me: ME, workspace_id: WS, accounts: ACC,
      mine: [{ id: 'old', amount: 1000, reference: '1111 2222', account: 'حساب الشركة', account_kind: 'company', status: 'confirmed', at: new Date().toISOString() }] }
      : a.p_action === 'create' ? { id: 'd-1', amount: a.p.amount, status: 'pending' } : {});
    const W = t.w.SSMPDInstapay; assert(W && W.cashier, 'module exported');
    await W.cashier({}); await tick();
    const m = t.d.querySelector('.ipd-cashier'); assert(m, 'transfer window open');
    assert(m.textContent.includes('3,500') && m.textContent.includes('خزينة 1'), 'shift cash shown');
    assert(m.querySelector('.ipd-st.ok') && m.textContent.includes('اتأكد'), 'this shift transfers listed with status');
    assert(!/[٠-٩]/.test(m.textContent), 'English digits');
    const f = m.querySelector('[data-ipd-form]');
    // company account → QR from its payment link + open link + PNG + share
    pick(t, 'input[name=account][value="ac-1"]'); await tick();
    const qr = m.querySelector('[data-ipd-qr] canvas'); assert(qr && qr.getAttribute('data-text') === ACC[0].pay_link, 'QR drawn from the payment link');
    const op = m.querySelector('[data-ipd-open]'); assert(!op.hidden && op.href === ACC[0].pay_link, '«افتح انستاباي» opens the payment link');
    let dl = null; const ce = t.d.createElement.bind(t.d); t.d.createElement = n => { const el = ce(n); if (n === 'a') el.click = () => { dl = el.download; }; return el; };
    m.querySelector('[data-ipd-dl]').click(); assert(dl && /^QR-.*\.png$/.test(dl), '⬇ downloads a PNG'); t.d.createElement = ce;
    let shared = null; t.w.navigator.clipboard = { writeText: s => { shared = s; return Promise.resolve(); } };
    m.querySelector('[data-ipd-share]').click(); await tick(); assert.equal(shared, ACC[0].pay_link, 'مشاركة (no share API) copies the link');
    // daily limit warning
    f.elements.amount.value = '600'; f.elements.amount.dispatchEvent(new t.w.Event('input', { bubbles: true }));
    assert(!m.querySelector('[data-ipd-limit]').hidden, 'warns when today + amount passes the daily limit');
    // wallet without link → no QR, no open link
    pick(t, 'input[name=account][value="ac-2"]'); await tick();
    assert(m.querySelector('[data-ipd-open]').hidden && m.querySelector('[data-ipd-qr]').textContent.includes('مفيش لينك'), 'no link → no QR');
    // owner fallback: reason mandatory
    pick(t, 'input[name=account][value="__owner"]'); await tick();
    assert(!m.querySelector('[data-ipd-owner]').hidden && m.textContent.includes('جاري الشريك'), 'owner fallback explains the partner account');
    f.elements.amount.value = '500'; f.elements.reference.value = '9001 2234'; setFile(t, f.elements.proof, file(t.w));
    submit(t, f); await tick(); assert(m.querySelector('[data-ipd-status]').textContent.includes('ليه'), 'reason required for an owner account');
    assert(!t.calls.some(c => c[1].p_action === 'create'), 'nothing sent without the reason');
    pick(t, 'input[name=why][value="other"]'); assert(!m.querySelector('[data-ipd-other]').hidden, 'سبب تاني opens a text box');
    pick(t, 'input[name=why][value="تخطّى الحد اليومي"]');
    // no proof → refused client-side
    Object.defineProperty(f.elements.proof, 'files', { value: [], configurable: true }); submit(t, f); await tick();
    assert(m.querySelector('[data-ipd-status]').textContent.includes('صورة التحويل إجباري'), 'proof mandatory');
    setFile(t, f.elements.proof, file(t.w, 'shot.png'));
    f.elements.amount.value = '9000'; submit(t, f); await tick(); assert(m.querySelector('[data-ipd-status]').textContent.includes('أكبر من الكاش'), 'not above the drawer cash');
    f.elements.amount.value = '500'; submit(t, f); await tick(60);
    assert.equal(t.uploads.length, 1); assert.equal(t.uploads[0][0], 'payment-proofs'); assert(t.uploads[0][1].startsWith(WS + '/' + ME + '/instapay-') && t.uploads[0][1].endsWith('.png'), 'proof in my folder of payment-proofs');
    const cr = t.calls.find(c => c[1].p_action === 'create'); assert(cr, 'create sent');
    assert.deepEqual({ ...cr[1].p, proof_path: undefined }, { shift_id: SH, account_id: 'ac-3', amount: 500, reference: '9001 2234', proof_path: undefined, reason: 'تخطّى الحد اليومي', method: 'instapay' });
    assert(cr[1].p_token, 'idempotency token');
    assert(t.toasts.some(x => /اتسجّل التحويل/.test(x[0])), 'success toast'); await tick();
    // ✕ closes (rule 10)
    const again = t.d.querySelector('.ipd-cashier'); assert(again, 'window re-opens with the updated list'); again.querySelector('[data-ipd-x]').click(); assert(!t.d.querySelector('.ipd-cashier'), '✕ closes');
    // no open shift
    t.set('clinic_finance_instapay', { shift_id: null }); await t.w.SSMPDInstapay.cashier({}); await tick();
    assert(t.d.querySelector('.ipd-cashier').textContent.includes('لازم تكون فاتح وردية')); t.d.querySelector('[data-ipd-x]').click();
    // server refusal shows its message
    t.set('clinic_finance_instapay', a => a.p_action === 'options' ? { shift_id: SH, cash: 3500, me: ME, workspace_id: WS, accounts: ACC, mine: [] } : new Error('رقم العملية ده متسجّل قبل كده (تحصيل أو توريد)'));
    await t.w.SSMPDInstapay.cashier({}); await tick(); const f2 = t.d.querySelector('[data-ipd-form]');
    pick(t, 'input[name=account][value="ac-1"]'); f2.elements.amount.value = '100'; f2.elements.reference.value = '1111 2222'; setFile(t, f2.elements.proof, file(t.w)); submit(t, f2); await tick(60);
    assert(t.d.querySelector('.ipd-cashier [data-ipd-status]').textContent.includes('متسجّل قبل كده'), 'duplicate reference message');
    assert.equal(t.w.SSMPDInstapay.canAccounts(), false, 'cashier: no accounts tab'); assert.equal(t.w.SSMPDInstapay.canReport(), false, 'cashier: no report tab');
  }
  // ------------------------------------------------------------------ «حسابات التحويل» (super admin)
  {
    const t = env('super_admin'); assert(t.w.SSMPDInstapay.canAccounts() && t.w.SSMPDInstapay.canReport());
    const list = { accounts: [{ id: 'ac-1', kind: 'company', name: 'حساب الشركة', provider: 'بنك', ipa: 'co@instapay', number: '1234564821', pay_link: 'https://ipn.eg/S/test/instapay/abc', ledger_code: '1112', daily_limit: 70000, active: true }],
      partners: [{ id: 'p1', name: 'م. تجربة', account: '3312' }], admins: [{ id: 'o1', name: 'المالك' }] };
    t.set('clinic_finance_instapay', a => a.p_action === 'accounts' ? list : { id: 'new' });
    const host = t.d.createElement('div'); t.d.body.appendChild(host); await t.w.SSMPDInstapay.accountsPanel(host); await tick();
    assert(host.querySelector('.ipd-table') && host.textContent.includes('حساب الشركة') && host.textContent.includes('مفعّل'), 'accounts table');
    host.querySelector('[data-ipd-new]').click(); await tick();
    let m = t.d.querySelector('.ipd-modal'); let f = m.querySelector('form'); assert(m.querySelector('[data-ipd-x]'), '✕ in the form');
    pick(t, '.ipd-modal input[name=kind][value="owner"]'); assert(!m.querySelector('[data-ipd-k="owner"]').hidden && m.querySelector('[data-ipd-k="company"]').hidden, 'owner fields');
    f.elements.name.value = 'حساب المالك'; f.elements.pay_link.value = 'javascript:alert(1)'; f.elements.pay_link.dispatchEvent(new t.w.Event('input', { bubbles: true }));
    assert(!m.querySelector('[data-ipd-qr] canvas'), 'no QR for a non-https link');
    submit(t, f); await tick(); assert(m.querySelector('[data-ipd-status]').textContent.includes('اختار المالك'));
    f.elements.partner_id.value = 'p1'; submit(t, f); await tick(); assert(m.querySelector('[data-ipd-status]').textContent.includes('https'), 'link must be https');
    f.elements.pay_link.value = 'https://ipn.eg/S/owner/x'; f.elements.pay_link.dispatchEvent(new t.w.Event('input', { bubbles: true })); await tick();
    assert.equal(m.querySelector('[data-ipd-qr] canvas').getAttribute('data-text'), 'https://ipn.eg/S/owner/x', 'QR preview from the link');
    f.elements.notify_admin.value = 'o1'; f.elements.daily_limit.value = '20000'; submit(t, f); await tick(40);
    const sv = t.calls.find(c => c[1].p_action === 'account_save'); assert(sv, 'save sent');
    assert.equal(sv[1].p.kind, 'owner'); assert.equal(sv[1].p.partner_id, 'p1'); assert.equal(sv[1].p.notify_admin, 'o1'); assert.equal(sv[1].p.pay_link, 'https://ipn.eg/S/owner/x');
    assert(!t.d.querySelector('.ipd-modal'), 'form closes after save');
    host.querySelector('[data-ipd-edit="ac-1"]').click(); await tick(); m = t.d.querySelector('.ipd-modal'); f = m.querySelector('form');
    assert.equal(f.elements.name.value, 'حساب الشركة'); assert(f.querySelector('input[name=kind][value=company]').disabled, 'kind fixed on edit');
    f.elements.active.checked = false; submit(t, f); await tick(40);
    const ed = t.calls.filter(c => c[1].p_action === 'account_save').pop(); assert.equal(ed[1].p.id, 'ac-1'); assert.equal(ed[1].p.active, false, 'stop an account');
  }
  // ------------------------------------------------------------------ «تقرير التوريدات» (financial manager)
  {
    const t = env('financial_manager'); assert(!t.w.SSMPDInstapay.canAccounts() && t.w.SSMPDInstapay.canReport(), 'FM: report only');
    const rows = [
      { id: 'r1', at: '2026-12-05T20:52:00Z', by: 'موظفة أ', register: 'خزينة 1', amount: 2000, account: 'حساب الشركة', account_kind: 'company', reference: '4471 9820', status: 'pending', proof_path: WS + '/a/1.png' },
      { id: 'r2', at: '2026-12-05T20:55:00Z', by: 'موظفة أ', register: 'خزينة 1', amount: 1000, account: 'حساب الشركة', account_kind: 'company', reference: '4472 0177', status: 'confirmed', reviewed_by: 'مراجع', proof_path: WS + '/a/2.png' },
      { id: 'r3', at: '2026-12-04T21:40:00Z', by: 'موظف ب', register: 'خزينة 2', amount: 6000, account: 'حساب المالك', owner: 'م. تجربة', account_kind: 'owner', reason: 'تخطّى الحد اليومي', reference: '9001 2234', status: 'confirmed', reviewed_by: 'مراجع', proof_path: WS + '/b/3.png' }];
    t.set('clinic_finance_instapay', { from: '2026-11-29', to: '2026-12-05', rows, owners: [{ name: 'م. تجربة', balance: -6000, transferred: 6000 }] });
    const host = t.d.createElement('div'); t.d.body.appendChild(host); await t.w.SSMPDInstapay.reportPanel(host); await tick();
    const kp = host.querySelectorAll('.ipd-kpi b'); assert.deepEqual([...kp].map(b => b.textContent), ['3,000', '6,000', '2,000', '0'], 'KPIs: company / owners / pending / not received');
    assert(host.textContent.includes('رصيد عند المالك') && host.textContent.includes('6,000'), 'owner balance');
    assert.equal(host.querySelectorAll('[data-ipd-table] tbody tr').length, 3);
    const q = host.querySelector('[data-ipd-q]'); q.value = '9001'; q.dispatchEvent(new t.w.Event('input', { bubbles: true }));
    assert.equal(host.querySelectorAll('[data-ipd-table] tbody tr').length, 1, 'search by reference (typed)');
    q.value = 'موظفة'; host.querySelector('[data-ipd-q]').value = 'موظفة'; host.querySelector('[data-ipd-q]').dispatchEvent(new t.w.Event('input', { bubbles: true }));
    assert.equal(host.querySelectorAll('[data-ipd-table] tbody tr').length, 2, 'search by employee');
    host.querySelector('[data-ipd-proof]').click(); assert.equal(t.opened.length, 1, 'صورة opens the proof');
    let dl = null; const ce = t.d.createElement.bind(t.d); t.d.createElement = n => { const el = ce(n); if (n === 'a') el.click = () => { dl = el.download; }; return el; };
    t.w.URL.createObjectURL = () => 'blob:x'; host.querySelector('[data-ipd-xls]').click(); assert(dl && /تقرير التوريدات.*\.csv$/.test(dl), 'Excel (CSV fallback without SheetJS)'); t.d.createElement = ce;
    let printed = null; t.w.SSMPDPrint = { esc: s => String(s), money: v => String(v), blank: () => ({}), open: (h) => { printed = h; }, documentHtml: (a, b) => a + b, flow: s => s, title: s => '<h1>' + s + '</h1>' };
    host.querySelector('[data-ipd-pdf]').click(); assert(printed && printed.includes('تقرير التوريدات') && printed.includes('4471 9820'), 'PDF on the official letterhead (swnw-print)');
    const form = host.querySelector('[data-ipd-period]'); form.elements.from.value = '2026-12-01'; form.elements.to.value = '2026-12-05'; submit(t, form); await tick();
    const lastRep = t.calls.filter(c => c[1].p_action === 'report').pop(); assert.deepEqual(lastRep[1].p, { from: '2026-12-01', to: '2026-12-05' }, 'period filter');
  }
  // ------------------------------------------------------------------ «للمراجعة النهاردة»: اتأكد / ما وصلش go to clinic_finance_instapay
  {
    const dom = new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
    const w = dom.window, d = w.document, calls = [], opened = [];
    const item = { source: 'instapay_deposit', kind: 'instapay_deposit', id: 'dep-1', amount: 2000, reference: '4471 9820', account: 'حساب الشركة', account_kind: 'company', by: 'موظفة أ', at: new Date().toISOString(), mine: false, proof_path: WS + '/a/1.png', rpc: 'clinic_finance_instapay' };
    const data = { visible: true, can_review: true, treasury: null, shifts: [], open_shifts: [], handovers: [], requests: [item], counts: { total: 1, requests: 1 } };
    w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'financial_manager' } }; w.SSMPDRoles = { rolesOf: a => [a.role] }; w.SSMPDToast = { show: () => { }, error: () => { } };
    w.SSMPDPaymentProof = { open: p => opened.push(p) };
    w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]); return Promise.resolve({ data: n === 'clinic_review_inbox' ? data : {}, error: null }); } } };
    w.eval(read('today/today-review-inbox.js')); await tick(60);
    const fold = d.querySelector('[data-tri-fold-toggle]'); if (fold && fold.getAttribute('aria-expanded') === 'false') fold.click();
    const g = d.querySelector('[data-tri-grp="requests"]'); if (g && g.getAttribute('aria-expanded') === 'false') g.click();
    const row = d.querySelector('[data-tri-item="instapay_deposit:dep-1"]'); assert(row, 'deposit listed in the inbox');
    assert(row.textContent.includes('توريد بانستاباي') && row.textContent.includes('4471 9820'), 'title with account + reference');
    row.querySelector('[data-tri-details]').click(); await tick();
    const pb = d.querySelector('[data-tri-proof]'); assert(pb, 'details show «شوف صورة التحويل»'); pb.click(); assert.equal(opened[0], WS + '/a/1.png');
    d.querySelector('[data-tri-item="instapay_deposit:dep-1"] [data-tri-do="approve"]').click(); await tick();
    const dlg = d.querySelector('.tri-modal'); assert(dlg.textContent.includes('كشف الحساب'), 'dialog explains what «اتأكد» does');
    assert(dlg.querySelector('button[type=submit]').textContent.includes('اتأكد'), 'verb «اتأكد»');
    const f = dlg.querySelector('form'); f.elements.note.value = 'نزل في كشف البنك'; f.dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(60);
    const c = calls.find(x => x[0] === 'clinic_finance_instapay'); assert(c, 'decision sent'); assert.deepEqual(c[1], { p_action: 'confirm', p: { id: 'dep-1', note: 'نزل في كشف البنك' } });
  }
  // ------------------------------------------------------------------ static wiring
  {
    const ph = read('reception/peer-handover.js'); assert(/data-peer-instapay/.test(ph) && /SSMPDInstapay\.cashier\(/.test(ph), '«+ توريد بانستاباي» in «سلّم الوردية»');
    const sh = read('finance/accounting-shell.js'); assert(sh.includes("['instapay-accounts','حسابات التحويل']") && sh.includes("['instapay-report','تقرير التوريدات']"), 'two accounting tabs');
    const fc = read('finance/finance-cash.js'); assert(/SSMPDInstapay\.canAccounts\(\)/.test(fc) && /SSMPDInstapay\.canReport\(\)/.test(fc), 'tabs shown by role');
    const lb = read('finance/finance-labels.js'); assert(lb.includes("shift_instapay_deposit:'توريد بانستاباي'"), 'statement label');
    const idx = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8'); assert(idx.indexOf('finance/partner-accounts.js') < idx.indexOf('finance/finance-instapay-deposits.js') && idx.indexOf('finance/finance-instapay-deposits.js') < idx.indexOf('finance/finance-cash.js'), 'loads after partner-accounts and before finance-cash');
  }
  console.log('PASS instapay deposits DOM: cashier transfer (QR from payment link, PNG, share, daily limit, owner fallback + reason, proof upload, refusals, ✕), accounts screen (super admin, owner/company, https link, QR preview, stop), report (FM: KPIs, owner balance, typed search, proof, Excel, PDF, period), inbox «اتأكد» → clinic_finance_instapay, wiring');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
