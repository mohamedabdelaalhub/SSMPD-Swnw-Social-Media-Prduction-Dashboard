// Mocked backend for «حساب الطبيب» by work day (mig 20261207740000): the answers of public.clinic_reception_doctor_payout as the live
// server gives them after the migration. FAKE names. Shared by tests/doctor-account-workday-dom.cjs (jsdom) and
// tests/doctor-account-workday-ui.cjs (Playwright). install(window, {role, manyDays}) puts SSMPDDb / SSMPDAuth on the window.
function install(w, opt) {
  opt = opt || {};
  const role = opt.role || 'reception', calls = [], S = { state: 'ready', pending: null };
  const c = (id, ref, desc, patient, at, wd, owner, fee, amount, mid) => ({ invoice_id: id, reference: ref, description: desc, patient, created_at: at, amount, fee,
    gross: amount, discount: 0, work_day: wd, shift_id: owner ? 'sh-' + owner : null, shift_name: owner ? 'خزينة الاستقبال' : null, shift_owner: owner, after_midnight: !!mid });
  const cases = [
    c('i1', 'RX-5101', 'كشف جلدية', 'حالة تجريبية (أ)', '2026-12-05T16:20:00Z', '2026-12-05', 'زينة', 200, 400),
    c('i2', 'RX-5108', 'فيلر', 'حالة تجريبية (ب)', '2026-12-05T19:45:00Z', '2026-12-05', 'زينة', 800, 2000),
    c('i3', 'RX-5113', 'كشف جلدية', 'حالة تجريبية (ج)', '2026-12-05T22:35:00Z', '2026-12-05', 'زينة', 200, 400, 1),
    c('i4', 'RX-5117', 'جلسة ليزر', 'حالة تجريبية (د)', '2026-12-06T00:49:00Z', '2026-12-05', 'زينة', 480, 1200, 1),
    c('p1', 'RX-5042', 'كشف جلدية', 'حالة تجريبية (هـ)', '2026-12-04T18:15:00Z', '2026-12-04', 'محمود', 250, 500),
    c('p2', 'RX-5049', 'جلسة ليزر', 'حالة تجريبية (و)', '2026-12-04T23:10:00Z', '2026-12-04', 'محمود', 300, 600, 1)];
  // ?arrived=1 (mig 20261219300000): every RX case carries arrived_day; RX-5108 arrived on its work day (5 Dec) and was executed 3 days later
  if (opt.arrived) cases.forEach(x => { x.arrived_day = x.work_day; x.done_day = x.work_day; if (x.invoice_id === 'i2') { x.done_day = '2026-12-08'; x.created_at = '2026-12-08T17:45:00Z'; } });
  if (opt.manyDays) for (let n = 0; n < 10; n++) {
    const d = new Date(Date.UTC(2026, 10, 20 + n, 15)).toISOString();
    cases.push(c('o' + n, 'RX-49' + String(n).padStart(2, '0'), 'كشف متابعة', 'حالة تجريبية ' + (n + 1), d, d.slice(0, 10), n % 2 ? 'محمود' : 'زينة', 100, 200));
  }
  const payouts = [
    { id: 'q0', status: 'approved', gross: 500, reference: 'صرف استقبال — تجريبي 1', created_at: '2026-12-05T20:50:00Z', reviewed_at: '2026-12-05T21:10:00Z', handed_at: '2026-12-05T21:12:00Z',
      receipt_path: null, requested_by: 'موظفة استقبال (تجريبي)', reviewed_by: 'مدير مالي (تجريبي)', invoices: [], work_day: '2026-12-05', shift_owner: 'زينة', shift_name: 'خزينة الاستقبال', after_midnight: false },
    { id: 'q00', status: 'approved', gross: 750, reference: 'صرف استقبال — تجريبي 2', created_at: '2026-12-04T23:20:00Z', reviewed_at: '2026-12-04T23:30:00Z', handed_at: '2026-12-04T23:35:00Z',
      receipt_path: null, requested_by: 'موظف استقبال (تجريبي)', reviewed_by: 'مدير مالي (تجريبي)', invoices: [], work_day: '2026-12-04', shift_owner: 'محمود', shift_name: 'خزينة الاستقبال', after_midnight: true }];
  const fees = l => Math.round(l.reduce((s, x) => s + x.fee, 0) * 100) / 100;
  w.SSMPDAuth = { currentAdmin: { id: 'u-' + role, role } };
  w.SSMPDDb = { client: { rpc: async (name, args) => {
    const a = args && args.p_action, p = (args && args.p_payload) || {};
    calls.push([name, a, JSON.parse(JSON.stringify(p))]);
    if (name !== 'clinic_reception_doctor_payout') return { data: null, error: { message: 'unexpected ' + name } };
    if (a === 'board') return { data: { approver: false, doctors: [] }, error: null };
    if (a === 'pending_list') return { data: { approver: false, items: [] }, error: null };
    if (a === 'detail') {
      const f = p.work_from || null, t = p.work_to || null, list = S.state === 'ready' ? cases : [];
      const inv = list.map(x => Object.assign({}, x, { in_range: !f || (x.work_day >= f && x.work_day <= t) }));
      const days = {}; inv.forEach(x => { const d = days[x.work_day] = days[x.work_day] || { day: x.work_day, count: 0, fee: 0, owners: [], in_range: x.in_range }; d.count++; d.fee += x.fee; if (d.owners.indexOf(x.shift_owner) < 0) d.owners.push(x.shift_owner); });
      return { data: { provider_id: 'd1', name: 'د. هالة سمير (تجريبي)', linked: true, doctor_key: 'DOC-H', state: S.state, payable: S.state === 'ready' ? fees(cases) : 0, held: 300, paid_today: 500,
        pending: S.pending, approved: null, invoices: inv, payouts: payouts.concat(S.pending ? [S.pendingRow] : []), work_today: '2026-12-05', work_from: f, work_to: t,
        work_days: Object.values(days).sort((x, y) => x.day < y.day ? 1 : -1) }, error: null };
    }
    if (a === 'request') {
      if (role !== 'reception') return { data: null, error: { message: 'افتح وردية الخزينة الأول علشان تصرف من الكاش' } };
      const kept = cases.filter(x => (p.remove || []).indexOf(x.invoice_id) < 0);
      if ((p.remove || []).length && !(p.note && p.note.length >= 3)) return { data: null, error: { message: 'اكتب سبب التعديل (ليه شلت حالة أو طلبت أقل)' } };
      const row = { id: 'q1', status: 'pending', gross: p.gross || fees(kept), requested_by: 'موظفة استقبال (تجريبي)', created_at: '2026-12-06T01:05:00Z', invoices: kept, work_day: '2026-12-05', shift_owner: 'زينة',
        reception_review: p.note ? { computed_full: fees(cases), kept: fees(kept), requested_gross: p.gross || fees(kept), removed: cases.filter(x => (p.remove || []).indexOf(x.invoice_id) >= 0), note: p.note } : undefined };
      S.state = 'pending'; S.pending = { id: 'q1', gross: row.gross }; S.pendingRow = row;
      return { data: row, error: null };
    }
    return { data: null, error: { message: '?' } };
  } } };
  return { calls, cases, payouts, S };
}
if (typeof module !== 'undefined' && module.exports) module.exports = { install }; else window.__wdInstall = install;   // also loaded by tests/doctor-account-workday-fixture.html
