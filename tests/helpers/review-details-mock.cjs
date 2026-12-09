/* Mocked server for tests/review-details-fixture.html (FAKE data, no network): the reviewer inbox (clinic_review_inbox) with a desk doctor
   payout «د.دينا حسني · 375 · Zeina Badr» + an advance + a supplier payment + a reception request, and the READ RPCs the approval window
   uses (clinic_reception_doctor_payout pending_list / detail, clinic_reception_snapshot, clinic_finance_snapshot,
   clinic_finance_doctor_payout_receipt). Decisions (approve / reject / request_review …) are recorded in __rvd.calls and answer ok.
   Loaded as a plain <script>; window.__rvdInstall(window, { role, short }) returns { calls }. */
(function (g) {
  g.__rvdInstall = function (w, opt) {
    opt = opt || {}; var calls = [], WS = 'ws-live-1', AT = '2026-12-07T19:40:00Z';
    var cases = [
      { invoice_id: 'inv1', reference: 'RX-189', description: 'كشف جلدية', amount: 500, fee: 250, created_at: '2026-12-07T14:49:00Z', work_day: '2026-12-07', shift_owner: 'Zeina Badr' },
      { invoice_id: 'inv2', reference: 'RX-190', description: 'جلسة ليزر', amount: 250, fee: 125, created_at: '2026-12-07T16:10:00Z', work_day: '2026-12-07', shift_owner: 'Zeina Badr' }];
    var gross = opt.short ? 400 : 375;
    var item = { id: 'dp1', status: 'pending', gross: gross, net: gross, doctor_name: 'د.دينا حسني', provider_id: 'pr1', workspace_id: WS, requested_by: 'Zeina Badr',
      shift_owner: 'Zeina Badr', pay_source: opt.short ? 'none' : 'shift', created_at: AT, work_day: '2026-12-07', invoices: cases,
      reception_review: opt.short ? { computed_full: 375, kept: 375, requested_gross: 400, removed: [], note: 'الدكتور طلب يتقرّب' } : null };
    var inbox = { visible: true, can_review: true, treasury: { configured: true, balance: 48250, count: { last_count: null } }, shifts: [], handovers: [], counts: { total: 4 },
      open_shifts: [{ id: 'fs1', register: 'خزنة الاستقبال', cashier: 'Zeina Badr', opened_at: AT, expected: opt.short ? 200 : 1200, mine: false }],
      requests: [
        { source: 'desk_payout', id: 'dp1', kind: 'desk_payout', amount: gross, doctor: 'د.دينا حسني', by: 'Zeina Badr', at: AT, mine: false, rpc: 'clinic_reception_doctor_payout' },
        { source: 'business', id: 'b1', kind: 'advance', amount: 1000, reason: 'سلفة شخصية', by: 'منار', at: AT, mine: false },
        { source: 'supplier', id: 's1', kind: 'supplier_payment', amount: 2500, reason: 'فاتورة أدوية', supplier: 'صيدلية النور', by: 'أحمد', at: AT, mine: false },
        { source: 'rx_request', id: 'rq1', kind: 'receipt_amount_fix', amount: 100, reason: 'الإيصال اتكتب غلط', by: 'منار', at: AT, mine: false, visit_no: 49, patient: 'سارة تجريبية', workspace_id: WS }] };
    var detail = { name: 'د.دينا حسني', department: 'جلدية', state: 'pending', payable: 0, held: 500, paid_today: 0, pending: { id: 'dp1', gross: gross, created_at: AT },
      overpaid_total: 120, limit: { balance: 2040, held: 500, cap: 1540 }, work_today: '2026-12-07', invoices: [], not_today: [],
      held_cases: [{ reference: 'RX-201', service: 'حقن بلازما', fee: 500, patient_open: 1000, insurer_open: 0, created_at: '2026-12-06T12:00:00Z' }],
      overpaid_cases: [{ reference: 'RX-150', service: 'كشف', paid: 120, overpaid: 120, paid_at: '2026-12-01', voided_at: '2026-12-02', reason: 'الحالة اتسجلت غلط', created_at: '2026-11-30T12:00:00Z' }],
      payouts: [Object.assign({}, item, { requested_by: 'Zeina Badr' })] };
    var rxSnap = { invoices: [{ id: 'inv1', invoice_no: 189, visit_id: 'v1', patient_id: 'p1', order_id: 'o1', amount: 500, due: 0 }, { id: 'inv2', invoice_no: 190, visit_id: 'v2', patient_id: 'p2', order_id: 'o2', amount: 250, due: 0 }],
      visits: [{ id: 'v1', visit_no: 49, patient_id: 'p1', opened_at: '2026-12-07T14:30:00Z' }, { id: 'v2', visit_no: 50, patient_id: 'p2', opened_at: '2026-12-07T16:00:00Z' }],
      orders: [{ id: 'o1', visit_id: 'v1', snapshot: { name: 'كشف جلدية' }, price: 500, quantity: 1, discount: 0, status: 'completed' }, { id: 'o2', visit_id: 'v2', snapshot: { name: 'جلسة ليزر' }, price: 250, quantity: 1, discount: 0, status: 'completed' }],
      patients: [{ id: 'p1', name: 'سارة تجريبية', file_no: '1234' }, { id: 'p2', name: 'منى تجريبية', file_no: '1250' }],
      allocations: [{ invoice_id: 'inv1', payment_id: 'pay1', amount: 500 }, { invoice_id: 'inv2', payment_id: 'pay2', amount: 250 }],
      payments: [{ id: 'pay1', amount: 500, method: 'cash', receipt_no: 'R-77', created_by: 'u9', created_at: '2026-12-07T14:52:00Z' }, { id: 'pay2', amount: 250, method: 'instapay', receipt_no: 'R-78', created_by: 'u8', created_at: '2026-12-07T16:15:00Z' }],
      people: [{ id: 'u9', name: 'Zeina Badr' }, { id: 'u8', name: 'منار' }],
      requests: [{ id: 'rq1', kind: 'receipt_amount_fix', subject_id: 'inv1', payload: { visit_id: 'v1', new_amount: 400, old_amount: 500 } }] };
    var finSnap = { business_requests: [{ id: 'b1', kind: 'advance', subject: 'EMP-7', amount: 1000, payload: { employee_name: 'منار', method: 'cash', shift_id: 'fs1', installments: 4, note: 'تتخصم على 4 شهور' } }],
      employment_contracts: [{ id: 'c1', subject: 'EMP-7', amount: 6000, payload: { employee_name: 'منار' } }], employee_balances: [{ subject: 'EMP-7', advance: 500, due: 0, name: 'منار' }],
      supplier_actions: [{ id: 's1', kind: 'supplier_payment', supplier_id: 'sup1', amount: 2500, method: 'bank', reference: 'INV-5521', note: 'فاتورة أدوية', created_at: AT, payload: { invoice_date: '2026-12-05' } }],
      suppliers: [{ id: 'sup1', name: 'صيدلية النور', balance: 7300 }], requests: [] };
    var me = { id: 'a1', role: opt.role || 'financial_manager', name: opt.role === 'super_admin' ? 'محمد عبدالعال' : 'محمود' };
    w.SSMPDAuth = { currentAdmin: me };
    w.SSMPDRoles = { rolesOf: function (a) { return [a.role]; } };
    w.SSMPDDb = { client: { rpc: function (n, a) {
      a = a || {}; calls.push([n, a.p_action || '', JSON.parse(JSON.stringify(a))]);
      var ok = function (v) { return Promise.resolve({ data: v, error: null }); };
      if (n === 'clinic_review_inbox') return ok(inbox);
      if (n === 'clinic_reception_doctor_payout' && a.p_action === 'pending_list') return ok({ approver: true, items: [item] });
      if (n === 'clinic_reception_doctor_payout' && a.p_action === 'detail') return ok(detail);
      if (n === 'clinic_reception_doctor_payout' && a.p_action === 'board') return ok({ approver: true, doctors: [] });
      if (n === 'clinic_reception_snapshot') return ok(rxSnap);
      if (n === 'clinic_finance_snapshot') return ok(finSnap);
      if (n === 'clinic_reception_workspaces') return ok([{ id: WS, mode: 'live' }]);
      if (n === 'clinic_reception_doctor_debts') return ok({ debts: [], total: 0, remaining: 0 });
      return ok({ ok: true });
    }, storage: { from: function () { return { upload: function () { return Promise.resolve({}); }, createSignedUrl: function () { return Promise.resolve({ data: { signedUrl: '#' } }); } }; } } } };
    return { calls: calls };
  };
})(typeof window !== 'undefined' ? window : globalThis);
