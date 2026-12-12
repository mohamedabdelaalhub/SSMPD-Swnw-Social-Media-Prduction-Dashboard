// ci:fast
// «تفاصيل» on a desk doctor payout (owner 2026-12-11: «عايز هنا لما ادوس تفاصيل يظهر لي تفاصيل الحالات اللي هيتعمل لها صرف، عشان اقدر احسب
// هل فعلا نسبة الدكتور دي سليمة ولا فيها حاجة غلط»). Pressing «تفاصيل» on the card — in «طلبات مستنية موافقتك» (approvals-banner.js) and
// in the inbox (today-review-inbox.js) — lists every case: date + time, service + reference, amount (+ discount), the doctor's % (share ÷
// amount, compared with his agreement when the reception read has it) and his share, then the total vs the request. Pressing «تفاصيل»
// again closes it; ✕ still closes the window. Read-only: only 'pending_list' + clinic_reception_snapshot. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs');
const root = path.join(__dirname, '..');
const read = (f) => fs.readFileSync(path.join(root, f), 'utf8');
const details = read('assets/js/today/today-review-details.js'), inbox = read('assets/js/today/today-review-inbox.js'), banner = read('assets/js/approvals-banner.js');
const WS = '11111111-1111-4111-8111-111111111111', AT = '2026-12-07T19:40:00Z';
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 30));
const desk = { source: 'desk_payout', id: 'dp1', kind: 'desk_payout', amount: 425, doctor: 'د. تجريبي', by: 'موظفة تجريبية', at: AT, mine: false, rpc: 'clinic_reception_doctor_payout' };
const data = { visible: true, can_review: true, treasury: null, shifts: [], handovers: [], counts: { total: 1 }, open_shifts: [], requests: [desk] };
const cases = [
  { invoice_id: 'inv1', reference: 'RX-189', description: 'كشف جلدية', amount: 400, fee: 200, created_at: '2026-12-07T14:49:00Z' },
  { invoice_id: 'inv2', reference: 'RX-190', description: 'جلسة ليزر', amount: 250, fee: 125, created_at: '2026-12-07T16:10:00Z' },
  { invoice_id: 'inv3', reference: 'RX-191', description: 'جلسة تقشير', amount: 250, fee: 100, created_at: '2026-12-07T17:05:00Z' }];
const pending = (amount) => ({ approver: true, items: [{ id: 'dp1', status: 'pending', gross: amount, net: amount, doctor_name: 'د. تجريبي', provider_id: 'pr1', workspace_id: WS, requested_by: 'موظفة تجريبية', invoices: cases }] });
const snap = { invoices: [{ id: 'inv1', order_id: 'o1', amount: 400 }, { id: 'inv2', order_id: 'o2', amount: 250 }, { id: 'inv3', order_id: 'o3', amount: 250 }],
  orders: [{ id: 'o1', snapshot: { name: 'كشف جلدية' }, price: 400, quantity: 1, discount: 0, agreement_id: 'ag1' },
    { id: 'o2', snapshot: { name: 'جلسة ليزر' }, price: 278, quantity: 1, discount: 10, agreement_id: 'ag1' },
    { id: 'o3', snapshot: { name: 'جلسة تقشير' }, price: 250, quantity: 1, discount: 0, agreement_id: 'ag1' }],
  agreements: [{ id: 'ag1', rate: 50 }], visits: [], patients: [], allocations: [], payments: [] };

async function boot(o) {
  o = o || {};
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">الاستقبال</button></div><div data-journey-root><div class="journey-top"><div class="journey-top-row"><span class="journey-top-gap"></span></div></div><div class="journey-layout"></div></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, calls = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: o.role || 'financial_manager' } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show: () => {}, error: () => {} };
  w.SSMPDDb = { client: { rpc: (n, a) => {
    calls.push([n, a && a.p_action]);
    const ok = (v) => Promise.resolve({ data: v, error: null });
    if (n === 'clinic_review_inbox') return ok(Object.assign({}, data, { requests: [Object.assign({}, desk, { amount: o.amount || 425 })] }));
    if (n === 'clinic_reception_doctor_payout' && a.p_action === 'pending_list') return ok(pending(o.amount || 425));
    if (n === 'clinic_reception_snapshot') return o.noSnap ? Promise.resolve({ data: null, error: { message: 'مش مسموح' } }) : ok(snap);
    return ok({ ok: true });
  } } };
  w.eval(details); w.eval(inbox); w.eval(banner); await tick(80); w.SSMPDApprovalsBanner.tick();
  return { w, d: w.document, calls };
}
async function waitRows(el) { for (let i = 0; i < 40 && !el.querySelector('[data-rvc-row], .rvd-muted:not([data-rvc-loading])'); i++) await tick(15); }

(async () => {
  // ---------- the approvals window (the owner's screen) ----------
  let t = await boot(); const d = t.d;
  d.querySelector('[data-apb-open]').click(); await tick(60);
  let m = d.querySelector('[data-apb-modal]'); assert(m, 'window opens');
  assert(!m.querySelector('[data-rvc-for]'), 'cases closed until «تفاصيل» is pressed');
  let btn = m.querySelector('[data-tri-details]'); assert.equal(btn.textContent, 'تفاصيل');
  btn.click(); await tick(20);
  let slot = m.querySelector('[data-rvc-for="dp1"]'); assert(slot, '«تفاصيل» opens the cases under the card'); await waitRows(slot);
  slot = m.querySelector('[data-rvc-for="dp1"]');
  assert(m.querySelector('.tri-details'), 'the existing «تفاصيل» sentence is still there');
  const rows = slot.querySelectorAll('[data-rvc-row]'); assert.equal(rows.length, 3, 'one row per case');
  for (const s of ['RX-189', 'كشف جلدية', '400 ج', '50%', '200 ج', 'زي العقد']) assert(rows[0].textContent.includes(s), 'case 1 shows ' + s);
  assert(/\d{1,2}:\d{2}/.test(rows[0].textContent), 'date + time');
  assert(rows[1].textContent.includes('بعد خصم 10%'), 'discount said');
  assert.equal(rows[2].querySelector('[data-rvc-pct]').textContent, '40%', '% = share ÷ amount');
  assert(rows[2].classList.contains('is-flag') && rows[2].querySelector('[data-rvc-off]'), 'a % off the agreement is marked');
  assert(/عقده 50%/.test(rows[2].textContent) && /عمولة منصة أو تحويل أو تكلفة مستلزمات/.test(rows[2].textContent), 'plain reason for a lower %');
  assert(!rows[0].classList.contains('is-flag') && !rows[1].classList.contains('is-flag'), 'matching cases not marked');
  assert(slot.querySelector('[data-rvc-total]').textContent.includes('425 ج'), 'total of the shares');
  assert(slot.querySelector('[data-rvd-match="1"]'), 'total = the request');
  for (const l of ['التاريخ', 'الحالة', 'المبلغ', 'النسبة', 'نصيب الدكتور']) assert(slot.querySelector('.rvc-head').textContent.includes(l), 'column ' + l);
  assert(!/[٠-٩]/.test(slot.textContent), 'English digits only');
  // the 1.5 s repaint keeps the list (cached), no extra reads
  const reads = t.calls.filter((c) => c[0] !== 'clinic_review_inbox').length;
  t.w.SSMPDApprovalsBanner.tick(); await tick(20); t.w.SSMPDApprovalsBanner.tick();
  assert.equal(m.querySelectorAll('[data-rvc-row]').length, 3, 'list survives the repaint');
  assert.equal(t.calls.filter((c) => c[0] !== 'clinic_review_inbox').length, reads, 'no new read on repaint');
  // read-only: only the two reads
  assert.deepEqual([...new Set(t.calls.map((c) => c[0] + ':' + (c[1] || '')))].sort(), ['clinic_reception_doctor_payout:pending_list', 'clinic_reception_snapshot:', 'clinic_review_inbox:'].sort());
  // «تفاصيل» again closes; ✕ closes the window
  m.querySelector('[data-tri-details]').click(); await tick(20); assert(!m.querySelector('[data-rvc-for]'), 'pressing «تفاصيل» again closes the cases');
  m.querySelector('[data-apb-close]').click(); assert(!d.querySelector('[data-apb-modal]'), '✕ closes');
  t.w.SSMPDApprovalsBanner.stop(); t.w.SSMPDReviewInbox.stop(); t.w.close();

  // ---------- a difference with the request is red; no snapshot still lists the cases ----------
  t = await boot({ amount: 500, noSnap: true, role: 'super_admin' });
  t.d.querySelector('[data-apb-open]').click(); await tick(60); m = t.d.querySelector('[data-apb-modal]');
  m.querySelector('[data-tri-details]').click(); await tick(20); slot = m.querySelector('[data-rvc-for]'); await waitRows(slot); slot = m.querySelector('[data-rvc-for]');
  assert.equal(slot.querySelectorAll('[data-rvc-row]').length, 3, 'cases from the payout itself');
  assert.equal(slot.querySelectorAll('[data-rvc-row]')[2].querySelector('[data-rvc-pct]').textContent, '40%');
  assert(!slot.querySelector('[data-rvc-off]'), 'no agreement → nothing marked');
  const bad = slot.querySelector('[data-rvd-match="0"]'); assert(bad && bad.textContent.includes('فرق 75 ج'), 'red line on a difference');
  t.w.SSMPDApprovalsBanner.stop(); t.w.SSMPDReviewInbox.stop(); t.w.close();

  // ---------- the inbox card too ----------
  t = await boot();
  for (let i = 0; i < 30 && !t.d.querySelector('[data-review-inbox] [data-tri-details]'); i++) { t.w.SSMPDReviewInbox.paint(); await tick(20); }
  const ib = t.d.querySelector('[data-review-inbox]');
  assert(ib && ib.querySelector('[data-tri-details]'), 'inbox card with «تفاصيل»'); {
    ib.querySelector('[data-tri-details]').click(); await tick(20); slot = ib.querySelector('[data-rvc-for]'); assert(slot, 'inbox «تفاصيل» lists the cases'); await waitRows(slot);
    assert.equal(ib.querySelectorAll('[data-rvc-row]').length, 3);
  }
  t.w.SSMPDApprovalsBanner.stop(); t.w.SSMPDReviewInbox.stop(); t.w.close();
  console.log('PASS desk payout «تفاصيل» lists the cases with the doctor\'s %, the total vs the request, a mark when a % is off the agreement; read-only; repaint-safe; ✕ closes.');
})().catch((e) => { console.error(e); process.exit(1); });
