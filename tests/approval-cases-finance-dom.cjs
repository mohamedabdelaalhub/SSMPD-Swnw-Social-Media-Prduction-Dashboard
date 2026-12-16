// ci:fast
// RCM phase 1c + 1d — «موافقات التأمين والأعمار» (assets/js/finance/finance-approval-cases.js; server 20261213100000 + 20261213300000).
// Fake data only (tests/helpers/approval-finance-mock.cjs), live mode, every button clicked as the REAL role:
//  A) wiring: the accounting rail item + finance-cash panel list + the SSMPDFinanceControls layer.
//  B) ACCOUNTANT: tiles, search (typed, ignores hamza), day chips, 🔔 from day 7, role + name, «تأكيد الموافقة» → confirm,
//     «رفض» needs a reason, no «اعتماد» anywhere, «سجّل التحويل البنكي» → saved account masked (bank + ****last4 + relationship, the
//     pending one disabled), beneficiary line, reference + date checks → pay_refund {refund_id, bank_account_id, reference, transferred_on};
//     «+ حساب جديد للمريض»: relationship mandatory, IBAN mod-97 checked in the browser, propose; «حسابات المرضى البنكية»: no «إظهار»,
//     «اعتماد الحساب» on another person's pending account; ✕ / «← رجوع».
//  C) FINANCIAL MANAGER: «مستنية اعتمادك» chip, «تفاصيل» (calculation + posting + doctor note + masked account) → «اعتماد» → decide;
//     «رفض» needs a reason; the case he confirmed shows read-only «محوّل للسوبر أدمن لأنك أنت اللي أكّدت» with NO details button; no
//     «سجّل التحويل البنكي» on a refund he approved; «إظهار» asks a reason and shows the full number.
//  D) SUPER ADMIN: approves the FM-confirmed case; reveals.
//  E) the IBAN check matches the server rule; Latin digits only; print notice shows ****last4 only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const root = path.join(__dirname, '..'), read = (f) => fs.readFileSync(path.join(root, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 40));
function page(role) {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="host"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window; Object.defineProperty(w, 'crypto', { value: webcrypto });
  w.SSMPDMoney = { format: (n) => Number(n).toLocaleString('en-US') + ' ج.م' };
  w.SSMPDFinanceControls = { panel: () => 'PRIOR', act: () => {}, due: () => {}, ledger: () => {} };
  w.eval(read('tests/helpers/approval-finance-mock.cjs')); const env = w.__facInstall(w, { role });
  w.eval(read('assets/js/finance/finance-approval-cases.js'));
  return { w, d: w.document, calls: env.calls };
}
const rpcs = (calls, n, a) => JSON.parse(JSON.stringify(calls.filter((c) => c[0] === n && (!a || c[1].p_action === a))));
async function open(p) { const host = p.d.getElementById('host'); host.innerHTML = p.w.SSMPDFinanceControls.panel('approval-cases'); await tick(60); return p.d.querySelector('[data-fac]'); }
const rowOf = (box, id) => box.querySelector('[data-fac-row="' + id + '"]');
(async () => {
  // ---------------- A) wiring
  assert.match(read('assets/js/finance/accounting-shell.js'), /\['insurance','التأمين'\],\['approval-cases','موافقات التأمين والأعمار'\]/);
  assert.match(read('assets/js/finance/finance-cash.js'), /SSMPDFinanceApprovalCases\.allowed\(\)\)panels\.push\(\['approval-cases','موافقات التأمين والأعمار'\]\)/);
  assert.match(read('assets/js/finance/finance-cash.js'), /items:\['bank','insurance','approval-cases',/);
  { const p = page('reception'); assert.equal(p.w.SSMPDFinanceApprovalCases.allowed(), false, 'reception: tab hidden'); assert.equal(p.w.SSMPDFinanceControls.panel('drawer-float'), 'PRIOR', 'other tabs untouched'); }
  // ---------------- B) accountant
  {
    const p = page('accountant'), { w, d, calls } = p; assert.equal(w.SSMPDFinanceApprovalCases.allowed(), true);
    const box = await open(p); assert(box, 'screen renders');
    const k1 = box.querySelector('.fac-kpi.fac-hero'); assert.equal(k1.querySelector('.hk-n b').textContent, '4,500', 'hero: the amount alone in the big line'); assert.equal(k1.querySelector('.hk-n em').textContent, 'ج.م', 'unit beside it');
    assert.match(k1.querySelector('.hk-chip').textContent.replace(/\s+/g, ' ').trim(), /^3 حالة/, 'the count under it (owner 2026-12-13 hero + supporting numbers)');
    assert.equal(box.querySelectorAll('.fac-hk .fac-kpi').length, 5, 'hero + 4 supporting numbers (nothing removed)'); assert.equal(box.querySelectorAll('.fac-hk .hk-s').length, 4, 'four supporting cells');
    assert.equal(box.querySelector('h3'), null, 'no second title (the shell header has it)');
    assert.equal(box.querySelector('[data-fac-chip="all"] bdi').textContent, '7', 'chips carry counts'); assert.equal(box.querySelector('[data-fac-chip="15+"] bdi').textContent, '2');
    assert.ok(box.querySelector('[data-fac-chip="all"]').classList.contains('active')); assert(!/[٠-٩]/.test(box.textContent), 'Latin digits');
    assert.equal(box.querySelector('[data-fac-chip="mine"]'), null, 'no «مستنية اعتمادك» for the accountant');
    assert.equal(box.querySelectorAll('[data-fac-row]').length, 7);
    assert.equal(box.querySelector('[data-fac-q]').placeholder, 'ملف، جهة، أو رقم موافقة…', 'short placeholder (was clipped on phone)');
    const q = box.querySelector('[data-fac-q]'); q.value = 'ميد نت ac-12'; q.dispatchEvent(new w.Event('input'));
    q.value = 'AC-12'; q.dispatchEvent(new w.Event('input')); assert.equal(box.querySelectorAll('[data-fac-row]').length, 1, 'typed search');
    q.value = ''; q.dispatchEvent(new w.Event('input'));
    box.querySelector('[data-fac-chip="13-15"]').click(); assert.deepEqual([...box.querySelectorAll('[data-fac-row]')].map((x) => x.getAttribute('data-fac-row')), ['r2']);
    box.querySelector('[data-fac-chip="all"]').click();
    const r1 = rowOf(box, 'r1'); assert.match(r1.textContent, /باقي 6 يوم \(8–12\) 🔔/, 'bell from day 7 for the accountant'); assert(r1.textContent.includes('سجّل: استقبال — منى سالم'));
    assert.equal(r1.querySelector('[data-fac-cnt]').getAttribute('data-fac-cnt'), 'o');
    assert.equal(box.querySelectorAll('[data-facm-approve]').length, 0);
    r1.querySelector('[data-fac="confirm"]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_reception_approval', 'confirm')[0][1].p_payload, { case_id: 'r1' }); assert.equal(rpcs(calls, 'clinic_reception_approval', 'confirm')[0][1].p_workspace, 'ws1');
    let b2 = d.querySelector('[data-fac]'); rowOf(b2, 'r1').querySelector('[data-fac="reject"]').click(); await tick();
    let m = [...d.querySelectorAll('[data-facm]')].pop(); m.querySelector('[data-facm-ok]').click(); await tick();
    assert.equal(m.querySelector('[data-facm-err]').textContent, 'اكتب السبب'); m.querySelector('[data-facm-back]').click(); assert.equal(d.querySelectorAll('[data-facm]').length, 0, '«← رجوع» closes');
    // details as accountant: read-only (no approve)
    b2 = d.querySelector('[data-fac]'); rowOf(b2, 'r2').querySelector('[data-fac="details"]').click(); await tick();
    m = [...d.querySelectorAll('[data-facm]')].pop(); assert.equal(m.querySelector('[data-facm-approve]'), null); assert(m.textContent.includes('لازم شخص تاني يعتمد'));
    m.querySelector('[data-facm-close]').click(); assert.equal(d.querySelectorAll('[data-facm]').length, 0, '✕ closes');
    // bank transfer
    rowOf(b2, 'r4').querySelector('[data-fac="transfer"]').click(); await tick(60);
    m = [...d.querySelectorAll('[data-facm]')].pop();
    assert(m.textContent.includes('المستفيد لازم يكون متضاف في تطبيق البنك — المدير المالي بيضيفه أول مرة'));
    const sel = m.querySelector('[data-fac-acc]'); const opts = [...sel.options];
    assert(opts.some((o) => o.textContent.includes('بنك مصر — ينتهي بـ ****7890 — أب / أم')), 'masked + relationship');
    assert(opts.find((o) => o.value === 'ba2').disabled, 'pending account cannot be used'); assert.equal(sel.value, 'ba1', 'the only active one is chosen');
    assert(!m.textContent.includes('1234567890'), 'never the full number');
    m.querySelector('[data-facm-ok]').click(); await tick(); assert.equal(m.querySelector('[data-facm-err]').textContent, 'اكتب رقم عملية التحويل');
    m.querySelector('input[name="reference"]').value = 'TRX-9001'; m.querySelector('input[name="transferred_on"]').value = '2099-01-01'; m.querySelector('[data-facm-ok]').click(); await tick();
    assert.equal(m.querySelector('[data-facm-err]').textContent, 'تاريخ التحويل مينفعش يبقى في المستقبل');
    m.querySelector('input[name="transferred_on"]').value = '2026-12-12'; m.querySelector('[data-facm-ok]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_reception_approval', 'pay_refund')[0][1].p_payload, { refund_id: 'rf4', bank_account_id: 'ba1', reference: 'TRX-9001', transferred_on: '2026-12-12' });
    // new account
    b2 = d.querySelector('[data-fac]'); rowOf(b2, 'r4').querySelector('[data-fac="transfer"]').click(); await tick(60);
    m = [...d.querySelectorAll('[data-facm]')].pop(); m.querySelector('[data-fac-newacc]').click(); await tick();
    const na = [...d.querySelectorAll('[data-facm]')].pop(), E = na.querySelector('form').elements;
    E.holder_name.value = 'محمد أحمد'; E.bank_name.value = 'بنك مصر'; E.account_no.value = '1234567890'; E.iban.value = 'EG380019000500000000263180003';
    na.querySelector('[data-facm-ok]').click(); await tick(); assert.equal(na.querySelector('[data-facm-err]').textContent, 'اختار صاحب الحساب يبقى إيه للمريض');
    E.relationship.value = 'other'; E.relationship.dispatchEvent(new w.Event('change')); assert.equal(na.querySelector('[data-fac-relnote]').hidden, false);
    na.querySelector('[data-facm-ok]').click(); await tick(); assert.equal(na.querySelector('[data-facm-err]').textContent, 'الـIBAN غلط — راجع الأرقام');
    E.iban.value = 'eg38 0019 0005 0000 0000 2631 8000 2'; E.relationship_note.value = 'كفيل العمل'; na.querySelector('[data-facm-ok]').click(); await tick();
    const pr = rpcs(calls, 'clinic_finance_patient_bank_command', 'propose')[0][1].p_payload;
    assert.deepEqual([pr.iban, pr.relationship, pr.relationship_note, pr.patient_id], ['EG380019000500000000263180002', 'other', 'كفيل العمل', 'p1']);
    d.querySelectorAll('[data-facm]').forEach((x) => x.remove());
    // accounts window: no «إظهار» for the accountant; approve another person's pending account
    d.querySelector('[data-fac-accounts]').click(); await tick(60);
    m = [...d.querySelectorAll('[data-facm]')].pop();
    assert.equal(m.querySelectorAll('[data-fac-reveal]').length, 0, 'the accountant never reveals'); assert(m.querySelector('[data-fac-aok="ba2"]'), 'another person\'s pending account can be approved'); assert.equal(m.querySelector('[data-fac-aok="ba1"]'), null, 'an active one has no approve');
    m.querySelector('[data-fac-aok="ba2"]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_finance_patient_bank_command', 'approve')[0][1].p_payload, { id: 'ba2' });
    const aq = m.querySelector('[data-fac-aq]'); aq.value = 'بنك'; aq.dispatchEvent(new w.Event('input')); await tick(320);
    assert.equal(rpcs(calls, 'clinic_finance_patient_bank_command', 'search').pop()[1].p_payload.q, 'بنك', 'typed search in the accounts');
    m.querySelector('[data-facm-back]').click();
    // print notice: ****last4 only
    let printed = ''; w.open = () => ({ document: { open() {}, write(h) { printed += h; }, close() {} }, focus() {}, print() {} });
    w.SSMPDPrint = { title: (a, b, c) => a + c, meta: (r) => r.map((x) => x[0] + ':' + x[1]).join(' '), kv: (a, b) => a + ':' + b, money: (n) => String(n), esc: (s) => String(s), words: () => 'خمسمائة', day: (s) => s,
      sig: () => '', page: (b) => b, documentHtml: (t, b) => b, open: (h) => { printed = h; } };
    b2 = d.querySelector('[data-fac]'); rowOf(b2, 'r7').querySelector('[data-fac="print"]').click();
    assert(printed.includes('حساب ينتهي بـ') && printed.includes('****7890') && printed.includes('تحويل بنكي'), 'print: last 4 only');
  }
  // ---------------- C) financial manager
  {
    const p = page('financial_manager'), { w, d, calls } = p; const box = await open(p);
    box.querySelector('[data-fac-chip="mine"]').click();
    assert.deepEqual([...box.querySelectorAll('[data-fac-row]')].map((x) => x.getAttribute('data-fac-row')), ['r2', 'r6'], '«مستنية اعتمادك»: not the one he confirmed');
    box.querySelector('[data-fac-chip="all"]').click();
    const r3 = rowOf(box, 'r3'); assert.equal(r3.querySelector('[data-fac-routed]').textContent, 'محوّل للسوبر أدمن لأنك أنت اللي أكّدت');
    assert.equal(r3.querySelector('[data-fac="details"]'), null, 'no details button on the case he confirmed');
    assert.equal(rowOf(box, 'r4').querySelector('[data-fac="transfer"]'), null, 'he approved the refund → no transfer button');
    assert.match(rowOf(box, 'r2').textContent, /🔔/, 'FM bell from day 12');
    assert.doesNotMatch(rowOf(box, 'r1').textContent, /🔔/, 'day 9: no FM bell');
    rowOf(box, 'r2').querySelector('[data-fac="details"]').click(); await tick();
    let m = [...d.querySelectorAll('[data-facm]')].pop();
    assert(m.textContent.includes('الحسبة خطوة بخطوة') && m.textContent.includes('أثر القيد') && m.textContent.includes('نصيب الدكتور'));
    m.querySelector('[data-facm-approve]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_reception_approval', 'decide')[0][1].p_payload, { request_id: 'q2', approve: true });
    let b2 = d.querySelector('[data-fac]'); rowOf(b2, 'r6').querySelector('[data-fac="details"]').click(); await tick();
    m = [...d.querySelectorAll('[data-facm]')].pop(); assert(m.textContent.includes('تحويل بنكي بس') && m.textContent.includes('ينتهي بـ ****7890'), 'refund: bank only, masked account');
    m.querySelector('[data-facm-reject]').click(); await tick();
    m = [...d.querySelectorAll('[data-facm]')].pop(); m.querySelector('[data-facm-ok]').click(); await tick(); assert.equal(m.querySelector('[data-facm-err]').textContent, 'اكتب السبب');
    m.querySelector('textarea').value = 'المبلغ غلط'; m.querySelector('[data-facm-ok]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_reception_approval', 'decide')[1][1].p_payload, { request_id: 'q6', approve: false, note: 'المبلغ غلط' });
    d.querySelector('[data-fac-accounts]').click(); await tick(60);
    m = [...d.querySelectorAll('[data-facm]')].pop(); m.querySelector('[data-fac-reveal="ba1"]').click(); await tick();
    let rf = [...d.querySelectorAll('[data-facm]')].pop(); rf.querySelector('[data-facm-ok]').click(); await tick(); assert.equal(rf.querySelector('[data-facm-err]').textContent, 'اكتب السبب');
    rf.querySelector('textarea').value = 'إضافة المستفيد'; rf.querySelector('[data-facm-ok]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_finance_patient_bank_command', 'reveal')[0][1].p_payload, { id: 'ba1', reason: 'إضافة المستفيد' });
    const shown = [...d.querySelectorAll('[data-facm]')].pop(); assert(shown.textContent.includes('EG380019000500000000263180002') && shown.textContent.includes('اتسجّل باسمك'));
  }
  // ---------------- D) super admin: approves the FM-confirmed case
  {
    const p = page('super_admin'), { d, calls } = p; const box = await open(p);
    rowOf(box, 'r3').querySelector('[data-fac="details"]').click(); await tick();
    const m = [...d.querySelectorAll('[data-facm]')].pop(); m.querySelector('[data-facm-approve]').click(); await tick();
    assert.deepEqual(rpcs(calls, 'clinic_reception_approval', 'decide')[0][1].p_payload, { request_id: 'q3', approve: true });
  }
  // ---------------- E) IBAN rule
  { const p = page('accountant'), ok = p.w.SSMPDFinanceApprovalCases.ibanOk;
    assert.equal(ok('EG380019000500000000263180002'), true); assert.equal(ok('GB82WEST12345698765432'), true);
    assert.equal(ok('EG380019000500000000263180003'), false); assert.equal(ok('EG38001900050000000026318'), false); }
  // ---------------- F) empty state (owner: must look intentional) + the shell header line + period bar hidden for this live list
  {
    const p = page('accountant'), { w, d } = p; const orig = w.SSMPDDb.client.rpc;
    w.SSMPDDb.client.rpc = (n, a) => n === 'clinic_finance_approval_cases' ? Promise.resolve({ data: { rows: [], summary: {} }, error: null }) : orig(n, a);
    const host = d.getElementById('host'); host.innerHTML = '<div class="fc-workspace"><form class="fc-filters"><label>من</label><span data-fc-status>آخر إقفال</span><button type="button" data-fc-reload>تحديث</button></form>' +
      '<div class="fc-section-head"><h3 data-fc-heading>موافقات التأمين والأعمار</h3></div><div data-fc-body>' + w.SSMPDFinanceControls.panel('approval-cases') + '<p class="fc-limit">ده كل اللي في الفترة دي.</p></div></div>';
    await tick(60); const box = d.querySelector('[data-fac]');
    assert.ok(box.hasAttribute('data-none')); const e = box.querySelector('[data-fac-empty]');
    assert.ok(e && /مفيش موافقات تأمين مستنية/.test(e.textContent), 'empty-state card');
    assert.ok([...box.querySelectorAll('.fac-kpi')].every((k) => k.classList.contains('zero')), 'zero tiles grey');
    assert.ok(d.querySelector('.fc-filters').hidden, 'period bar hidden here'); assert.ok(d.querySelector('.fc-limit').hidden, 'no «ده كل اللي في الفترة دي»');
    assert.match(d.querySelector('[data-fac-hint]').textContent, /من يوم تنفيذ الخدمة/, 'one line under the title');
    assert.match(read('assets/js/finance/finance-cash.js'), /var off=t==='doctors'\|\|t==='approval-cases'/, 'finance-cash hides the period for this tab and gives it back elsewhere');
  }
  console.log('PASS approval cases finance DOM (RCM 1c/1d): wiring, accountant (tiles, typed search, day chips, bell day 7, role+name, confirm, reject reason, no approve, bank transfer with masked saved account + relationship + beneficiary line + checks, new account relationship + IBAN mod-97, accounts list approve + no reveal, ✕ / رجوع, print ****last4), FM («مستنية اعتمادك», details + approve / reject reason, routed-to-super read-only without details, no transfer on own approval, bell day 12, reveal with reason), super admin approves FM-confirmed, IBAN rule.');
})().catch((e) => { console.error(e); process.exit(1); });
