// ci:fast
// «راجع هنا قبل ما تقرر» (today-review-details.js + today-review-inbox.js dialog, owner 2026-12-08 «طب ما يبقى في التفاصيل بتاعت الكشف والحجز
// والتفاصيل اللي محتاجها عشان يراجع»): inside the approval window, BEFORE «سبب القرار», the reviewer sees every case of a desk doctor
// payout (file, visit, date + time, service, price, the doctor's share, paid / held, who collected), the total vs the request (red on a
// difference), the doctor's balance before / after + «محجوز» / «مخصوم» (every number opens a sentence or its cases, ✕ closes), the shift's
// cash vs the amount BEFORE clicking, «افتح حساب الطبيب» as a side panel with ✕ (the window stays), and the same idea for an advance, a
// supplier payment, an accounting doctor payout and a reception request. Approve / reject still call the SAME RPCs. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs');
const root = path.join(__dirname, '..');
const inbox = fs.readFileSync(path.join(root, 'assets/js/today/today-review-inbox.js'), 'utf8');
const details = fs.readFileSync(path.join(root, 'assets/js/today/today-review-details.js'), 'utf8');
const WS = '11111111-1111-4111-8111-111111111111';
const AT = '2026-12-07T19:40:00Z';
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 30));
const desk = (o) => Object.assign({ source: 'desk_payout', id: 'dp1', kind: 'desk_payout', amount: 375, doctor: 'د.دينا حسني', by: 'Zeina Badr', at: AT, mine: false, rpc: 'clinic_reception_doctor_payout' }, o || {});
function inboxData(o) {
  return Object.assign({ visible: true, can_review: true, treasury: null, shifts: [], handovers: [], counts: { total: 1 },
    open_shifts: [{ id: 'fs1', register: 'خزنة الاستقبال', cashier: 'Zeina Badr', opened_at: AT, expected: 1200, mine: false }],
    requests: [desk(), { source: 'business', id: 'b1', kind: 'advance', amount: 1000, reason: 'سلفة شخصية', by: 'منار', at: AT, mine: false },
      { source: 'supplier', id: 's1', kind: 'supplier_payment', amount: 2500, reason: 'فاتورة أدوية', supplier: 'صيدلية النور', by: 'أحمد', at: AT, mine: false },
      { source: 'doctor_payout', id: 'fp1', kind: 'doctor_payout', amount: 900, doctor: 'د. أسنان', by: 'أحمد', at: AT, mine: false },
      { source: 'rx_request', id: 'rq1', kind: 'receipt_amount_fix', amount: 100, reason: 'الإيصال اتكتب غلط', by: 'منار', at: AT, mine: false, visit_no: 49, patient: 'سارة تجريبية', workspace_id: WS }] }, o || {});
}
const cases = [
  { invoice_id: 'inv1', reference: 'RX-189', description: 'كشف جلدية', amount: 500, fee: 250, created_at: '2026-12-07T14:49:00Z', work_day: '2026-12-07', shift_owner: 'Zeina Badr', arrived_day: '2026-12-04', done_day: '2026-12-07' },
  { invoice_id: 'inv2', reference: 'RX-190', description: 'جلسة ليزر', amount: 250, fee: 125, created_at: '2026-12-07T16:10:00Z', work_day: '2026-12-07', shift_owner: 'Zeina Badr' }];
function pending(o) { return { approver: true, items: [Object.assign({ id: 'dp1', status: 'pending', gross: 375, net: 375, doctor_name: 'د.دينا حسني', provider_id: 'pr1', workspace_id: WS, requested_by: 'Zeina Badr', shift_owner: 'Zeina Badr', pay_source: 'shift', invoices: cases }, o || {})] }; }
const detail = { payable: 0, held: 500, overpaid_total: 120, limit: { balance: 2040, held: 500, cap: 1540 },
  held_cases: [{ reference: 'RX-201', service: 'حقن بلازما', fee: 500, patient_open: 1000, insurer_open: 0 }],
  overpaid_cases: [{ reference: 'RX-150', service: 'كشف', paid: 120, overpaid: 120, paid_at: '2026-12-01', voided_at: '2026-12-02', reason: 'الحالة اتسجلت غلط' }] };
const rxSnap = { invoices: [{ id: 'inv1', invoice_no: 189, visit_id: 'v1', patient_id: 'p1', order_id: 'o1', amount: 500, due: 0 }, { id: 'inv2', invoice_no: 190, visit_id: 'v2', patient_id: 'p2', order_id: 'o2', amount: 250, due: 50 }],
  visits: [{ id: 'v1', visit_no: 49, patient_id: 'p1', opened_at: '2026-12-07T14:30:00Z' }, { id: 'v2', visit_no: 50, patient_id: 'p2', opened_at: '2026-12-07T16:00:00Z' }],
  orders: [{ id: 'o1', visit_id: 'v1', snapshot: { name: 'كشف جلدية' }, price: 500, quantity: 1, discount: 0, status: 'completed' }, { id: 'o2', visit_id: 'v2', snapshot: { name: 'جلسة ليزر' }, price: 250, quantity: 1, discount: 0, status: 'completed' }],
  patients: [{ id: 'p1', name: 'سارة تجريبية', file_no: '1234' }, { id: 'p2', name: 'منى تجريبية', file_no: '1250' }],
  allocations: [{ invoice_id: 'inv1', payment_id: 'pay1', amount: 500 }, { invoice_id: 'inv2', payment_id: 'pay2', amount: 200 }],
  payments: [{ id: 'pay1', amount: 500, method: 'cash', receipt_no: 'R-77', created_by: 'u9', created_at: '2026-12-07T14:52:00Z' }, { id: 'pay2', amount: 200, method: 'instapay', receipt_no: 'R-78', created_by: 'u8', created_at: '2026-12-07T16:15:00Z' }],
  people: [{ id: 'u9', name: 'Zeina Badr' }, { id: 'u8', name: 'منار' }],
  requests: [{ id: 'rq1', kind: 'receipt_amount_fix', subject_id: 'inv1', payload: { visit_id: 'v1', new_amount: 400, old_amount: 500, installments: 2, employee_name: 'منار' } }] };
const finSnap = { business_requests: [{ id: 'b1', kind: 'advance', subject: 'EMP-7', amount: 1000, payload: { employee_name: 'منار', method: 'cash', shift_id: 'fs1', installments: 4, note: 'تتخصم على 4 شهور' } }],
  employment_contracts: [{ id: 'c1', subject: 'EMP-7', amount: 6000, payload: { employee_name: 'منار' } }], employee_balances: [{ subject: 'EMP-7', advance: 500, due: 0, name: 'منار' }],
  supplier_actions: [{ id: 's1', kind: 'supplier_payment', supplier_id: 'sup1', amount: 2500, method: 'bank', reference: 'INV-5521', note: 'فاتورة أدوية', created_at: AT, payload: { invoice_date: '2026-12-05' } }],
  suppliers: [{ id: 'sup1', name: 'صيدلية النور', balance: 7300 }], requests: [] };
const receipt = { doctor_name: 'د. أسنان', gross: 900, withheld: 0, net: 900, register_name: 'الخزينة الرئيسية', method: 'cash', lines: [{ reference: 'FIN-11', service: 'حشو', paid: 600 }, { reference: 'FIN-12', service: 'خلع', paid: 250 }] };

async function boot(role, opt) {
  opt = opt || {};
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">الاستقبال</button></div><div data-journey-root><div class="journey-top"><div class="journey-top-row"><span class="journey-top-gap"></span></div></div></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, calls = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show: () => {}, error: () => {} };
  const data = inboxData(opt.inbox);
  w.SSMPDDb = { client: { rpc: (n, a) => {
    calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
    const ok = (v) => Promise.resolve({ data: v, error: null });
    if (n === 'clinic_review_inbox') return ok(data);
    if (n === 'clinic_reception_doctor_payout' && a.p_action === 'pending_list') return ok(opt.pending || pending());
    if (n === 'clinic_reception_doctor_payout' && a.p_action === 'detail') return opt.noDetail ? Promise.resolve({ data: null, error: { message: 'مش مسموح' } }) : ok(detail);
    if (n === 'clinic_reception_snapshot') return ok(rxSnap);
    if (n === 'clinic_finance_snapshot') return ok(finSnap);
    if (n === 'clinic_finance_doctor_payout_receipt') return ok(receipt);
    return ok({ ok: true });
  } } };
  // «حساب الطبيب» stub with the same shell as reception-doctor-payout.js overlay()
  w.SSMPDDoctorPayout = { open: (ws, pid) => { calls.push(['open-doctor', { ws, pid }]); const o = w.document.createElement('div'); o.className = 'dp-backdrop'; o.setAttribute('data-dp-modal', ''); o.innerHTML = '<div class="dp-modal"><header><h2>حساب الطبيب</h2><button type="button" class="dp-x">×</button></header></div>'; o.querySelector('.dp-x').onclick = () => o.remove(); w.document.body.appendChild(o); } };
  w.SSMPDCaseDetails = { open: (q) => { calls.push(['case-details', q]); return Promise.resolve(); }, link: () => '' };
  w.eval(details); w.eval(inbox); await tick(60);
  return { w, d: w.document, calls, R: w.SSMPDReviewInbox };
}
async function openFor(t, id, approve) { const it = t.R.find(id); assert(it, 'item ' + id); t.R.dialog(it, approve !== false); for (let i = 0; i < 40 && t.d.querySelector('[data-rvd][aria-busy]'); i++) await tick(15); await tick(20); return t.d.querySelector('.tri-modal'); }
async function submit(t, note) { const f = t.d.querySelector('.tri-modal form'); f.elements.note.value = note; f.dispatchEvent(new t.w.Event('submit', { cancelable: true })); await tick(60); }

(async () => {
  for (const role of ['financial_manager', 'super_admin']) {
    // ---------- desk doctor payout ----------
    let t = await boot(role); let m = await openFor(t, 'desk_payout:dp1');
    const rvd = m.querySelector('[data-rvd]'), form = m.querySelector('form');
    assert(rvd, role + ': details in the window');
    assert(rvd.compareDocumentPosition(form) & t.w.Node.DOCUMENT_POSITION_FOLLOWING, 'details BEFORE «سبب القرار»');
    assert(m.querySelector('.tri-note').textContent.includes('اللي هيحصل'), 'effect line still there');
    const cards = rvd.querySelectorAll('[data-rvd-line]'); assert.equal(cards.length, 2, 'each case on its own card');
    const c1 = cards[0].textContent;
    for (const s of ['RX-189', 'ملف 1234', 'سارة تجريبية', 'زيارة 49', 'كشف جلدية', '500 ج', '250 ج', 'مدفوعة بالكامل', 'Zeina Badr', 'إيصال R-77', 'يوم الشغل']) assert(c1.includes(s), 'case 1 shows ' + s);
    assert(/\d{1,2}:\d{2}/.test(c1), 'date + time');
    // mig 20261219300000: arrived on one work day, executed on another → both shown; same day (case 2, no keys) → nothing
    assert.equal(cards[0].querySelector('[data-rvd-arr]').textContent, 'وصل يوم 4 ديسمبر / اتنفذت يوم 7 ديسمبر'); assert.equal(cards[1].querySelector('[data-rvd-arr]'), null);
    assert(cards[1].textContent.includes('محجوزة — باقي 50 ج'), 'held case says what is left');
    assert(cards[1].querySelector('.rvd-num.is-bad'), 'held state in red');
    assert(cards[1].textContent.includes('منار'), 'case 2 collector');
    // totals
    const tot = rvd.querySelector('[data-rvd-total]'); assert(tot.querySelector('[data-rvd-match="1"]'), 'total = request'); assert(tot.textContent.includes('375 ج'));
    // balance before / after + held / overpaid lists
    const bal = rvd.querySelector('[data-rvd-balance]'); assert(bal.querySelector('[data-rvd-before]').textContent.includes('2,040 ج'), 'balance before'); assert(bal.querySelector('[data-rvd-after]').textContent.includes('1,665 ج'), 'after = 2040 - 375');
    const sayB = bal.querySelector('[data-rvd-before] .rvd-num'); sayB.click(); const said = bal.querySelector('[data-rvd-said]'); assert(said && /كل أتعاب د.دينا حسني اللي لسه ما اتصرفتلوش/.test(said.textContent), 'number → full sentence'); assert.equal(sayB.getAttribute('aria-expanded'), 'true'); sayB.click(); assert(!bal.querySelector('[data-rvd-said]'), 'pressing again hides it');
    const held = bal.querySelector('[data-rvd-list="held"]'); held.click(); let lb = bal.querySelector('[data-rvd-list-box="held"]'); assert(lb && /المريض لسه ما دفعش 1,000 ج/.test(lb.textContent), 'محجوز opens its cases with a sentence');
    lb.querySelector('[data-rvd-list-x]').click(); assert(!bal.querySelector('[data-rvd-list-box]'), '✕ closes the cases');
    bal.querySelector('[data-rvd-list="over"]').click(); lb = bal.querySelector('[data-rvd-list-box="over"]'); assert(lb && /بتتخصم من مستحقاته الجديدة/.test(lb.textContent), 'مخصوم opens its cases');
    // cash
    const cash = rvd.querySelector('[data-rvd-cash-box]'); assert(cash.querySelector('[data-rvd-cash="ok"]'), 'cash enough sentence'); assert(cash.textContent.includes('1,200 ج'), 'shift cash shown');
    // case details from a case card
    rvd.querySelector('[data-rvd-case-open]').click(); await tick(); assert(t.calls.some((c) => c[0] === 'case-details' && c[1].invoice === 'inv1'), '«تفاصيل الحجز» opens the case');
    // side panel «افتح حساب الطبيب»
    const link = rvd.querySelector('[data-rvd-doctor]'); assert(link, 'link to the doctor account'); link.click(); await tick();
    const side = t.d.querySelector('[data-dp-modal]'); assert(side && side.classList.contains('rvd-side'), 'opens as a side panel'); assert(t.d.querySelector('.tri-modal').classList.contains('rvd-split'), 'approval window stays open'); assert(t.calls.some((c) => c[0] === 'open-doctor' && c[1].pid === 'pr1'));
    side.querySelector('.dp-x').click(); await tick(); assert(!t.d.querySelector('[data-dp-modal]'), '✕ closes the side panel'); assert(t.d.querySelector('.tri-modal') && !t.d.querySelector('.tri-modal').classList.contains('rvd-split'), 'the window is still there');
    assert(!/[٠-٩]/.test(rvd.textContent), 'English digits only');
    // only reads were called
    const reads = t.calls.filter((c) => c[0] !== 'clinic_review_inbox' && c[0] !== 'open-doctor' && c[0] !== 'case-details');
    assert(reads.every((c) => ['clinic_reception_snapshot', 'clinic_finance_snapshot', 'clinic_finance_doctor_payout_receipt'].includes(c[0]) || (c[0] === 'clinic_reception_doctor_payout' && ['pending_list', 'detail'].includes(c[1].p_action))), 'read-only: ' + JSON.stringify(reads.map((c) => c[0] + ':' + (c[1].p_action || ''))));
    // approve: the same RPC
    await submit(t, 'راجعت الحالات'); const ap = t.calls.find((c) => c[0] === 'clinic_reception_doctor_payout' && c[1].p_action === 'approve'); assert(ap && ap[1].p_payload.id === 'dp1' && ap[1].p_payload.note === 'راجعت الحالات', 'approve → same RPC');
    assert(!t.d.querySelector('.tri-modal'), 'window closes after the decision');

    // reject: same RPC, and ✕ closes the window
    t = await boot(role); m = await openFor(t, 'desk_payout:dp1', false); assert(m.querySelector('[data-rvd] [data-rvd-line]'), 'details on reject too');
    await submit(t, 'الحالة دي مش مدفوعة'); assert(t.calls.some((c) => c[0] === 'clinic_reception_doctor_payout' && c[1].p_action === 'reject' && c[1].p_payload.id === 'dp1'), 'reject → same RPC');
    t = await boot(role); m = await openFor(t, 'desk_payout:dp1'); m.querySelector('[data-tri-x]').click(); assert(!t.d.querySelector('.tri-modal'), '✕ closes the approval window');

    // mismatch → red; cash short → sentence before clicking
    t = await boot(role, { pending: pending({ gross: 400, net: 400, pay_source: 'none', reception_review: { note: 'الدكتور طلب يتقرّب' } }), inbox: { open_shifts: [{ id: 'fs1', cashier: 'Zeina Badr', expected: 200 }], requests: [desk({ amount: 400 })] } });
    m = await openFor(t, 'desk_payout:dp1');
    const bad = m.querySelector('[data-rvd-match="0"]'); assert(bad && bad.classList.contains('is-bad') && /فيه فرق 25 ج/.test(bad.textContent) && bad.textContent.includes('الدكتور طلب يتقرّب'), 'difference in red with the reason');
    const none = m.querySelector('[data-rvd-cash="none"]'); assert(none && none.classList.contains('is-bad') && /الاعتماد هيترفض/.test(none.textContent) && /الناقص 200 ج/.test(none.textContent), 'not enough cash said before clicking');
    t = await boot(role, { pending: pending({ pay_source: 'float' }), inbox: { open_shifts: [{ id: 'fs1', cashier: 'Zeina Badr', expected: 100 }] } });
    m = await openFor(t, 'desk_payout:dp1'); assert(m.querySelector('[data-rvd-cash="float"]').textContent.includes('عهدة الدرج'), 'float sentence');
    t = await boot(role, { inbox: { open_shifts: [] } }); m = await openFor(t, 'desk_payout:dp1'); assert(m.querySelector('[data-rvd-cash="closed"]'), 'no open shift for the requester → sentence');
    t = await boot(role, { noDetail: true }); m = await openFor(t, 'desk_payout:dp1'); assert(/رصيد الدكتور مش ظاهر هنا \(مش مسموح\)/.test(m.querySelector('[data-rvd-balance]').textContent), 'a refused read shows a line, the rest still shows'); assert.equal(m.querySelectorAll('[data-rvd-line]').length, 2);

    // ---------- other request types ----------
    t = await boot(role);
    m = await openFor(t, 'business:b1'); let x = m.querySelector('[data-rvd-employee]').textContent;
    for (const s of ['منار', '6,000 ج', '500 ج', '1,500 ج']) assert(x.includes(s), 'advance shows ' + s);
    assert(m.querySelector('[data-rvd-req]').textContent.includes('الأقساط') && m.querySelector('[data-rvd-req]').textContent.includes('4'), 'advance installments');
    assert(m.querySelector('[data-rvd-cash="short"]') === null && m.querySelector('[data-rvd-cash-box]'), 'cash box for a cash advance');
    m.querySelector('[data-tri-x]').click();
    m = await openFor(t, 'supplier:s1'); x = m.querySelector('[data-rvd-supplier]').textContent;
    for (const s of ['صيدلية النور', 'INV-5521', '7,300 ج', '4,800 ج']) assert(x.includes(s), 'supplier shows ' + s);
    assert(m.querySelector('[data-rvd-req]').textContent.includes('2026-12-05'), 'invoice date'); m.querySelector('[data-tri-x]').click();
    m = await openFor(t, 'doctor_payout:fp1'); assert.equal(m.querySelectorAll('[data-rvd-line]').length, 2); const fb = m.querySelector('[data-rvd-match="0"]'); assert(fb && /فيه فرق 50 ج/.test(fb.textContent), 'accounting payout mismatch in red'); m.querySelector('[data-tri-x]').click();
    m = await openFor(t, 'rx_request:rq1'); x = m.querySelector('[data-rvd]').textContent;
    for (const s of ['ملف 1234', 'زيارة 49', 'كشف جلدية', 'R-77', 'حصّلها Zeina Badr', 'المبلغ الصح', '400 ج', 'الأقساط']) assert(x.includes(s), 'reception request shows ' + s);
    await submit(t, 'راجعت الإيصال'); assert(t.calls.some((c) => c[0] === 'clinic_reception_command' && c[1].p_action === 'request_review' && c[1].p_payload.id === 'rq1' && c[1].p_payload.approve === true), 'reception approve → same RPC');
    console.log('review-details ' + role + ': OK');
  }
  console.log('review-details-dom: OK'); process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
