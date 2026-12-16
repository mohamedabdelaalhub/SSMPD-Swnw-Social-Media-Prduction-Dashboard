/* Fake server for the finance screen «موافقات التأمين والأعمار» (finance-approval-cases.js) — FAKE data only, used by
   tests/approval-cases-finance-dom.cjs (jsdom) and tests/approval-cases-finance-fixture.html (screenshots / layout-check).
   window.__facInstall(window, {role}) → {calls}. Records every rpc as a JSON copy. */
(function (g) {
  g.__facInstall = function (w, o) {
    o = o || {}; var role = o.role || 'accountant', calls = [];
    var who = function (rl, n, me) { return { role_label: rl, name: n, me: !!me }; };
    var base = { workspace_id: 'ws1', patient_id: 'p1', service: 'أشعة صدر', entity_name: 'ميد نت', has_proof: true, cash_amount: 1500, contract_amount: 1000, payer_share: 800,
      patient_share: 200, contractual_diff: 500, temp_paid: 1500, difference_for_patient: 1300, patient_owes: 0, coverage_percent: 80, credit_remaining: 0, performed_on: '2026-12-04', auth_ref: 'MN-5512' };
    function R(x) { var r = {}; for (var k in base) r[k] = base[k]; for (var k2 in x) r[k2] = x[k2]; return r; }
    var fm = role === 'financial_manager', sup = role === 'super_admin';
    var rows = [
      R({ id: 'r1', case_no: 'AC-11', file_no: 'P-2026-000311', status: 'recorded', days_passed: 9, days_left: 6, bucket: '8-12', alert_accountant: true, alert_fm: false,
        recorded: who('استقبال', 'منى سالم'), can_confirm: role !== 'reception' }),
      R({ id: 'r2', case_no: 'AC-12', file_no: 'P-2026-000312', status: 'confirmed', days_passed: 13, days_left: 2, bucket: '13-15', alert_accountant: true, alert_fm: true,
        recorded: who('استقبال', 'منى سالم'), confirmed: who('محاسب', 'أحمد علي', role === 'accountant'), pending_request: { id: 'q2', kind: 'approval_conversion', by: 'أحمد علي' } }),
      R({ id: 'r3', case_no: 'AC-13', file_no: 'P-2026-000313', status: 'confirmed', days_passed: 4, days_left: 11, bucket: '0-7', recorded: who('استقبال', 'هبة'),
        confirmed: who('مدير مالي', 'محمد حسن', fm), routed_to_super: true, pending_request: { id: 'q3', kind: 'approval_conversion', by: 'محمد حسن' },
        hide_details: fm, fm_readonly_note: fm ? 'محوّل للسوبر أدمن لأنك أنت اللي أكّدت' : null }),
      R({ id: 'r4', case_no: 'AC-14', file_no: 'P-2026-000314', status: 'refund_approved', days_passed: 10, bucket: '8-12', conversion_mode: 'after_service', credit_remaining: 920,
        recorded: who('استقبال', 'منى سالم'), confirmed: who('محاسب', 'أحمد علي'), approved: { role_label: 'مدير مالي', name: 'محمد حسن' },
        last_refund: { id: 'rf4', amount: 380, status: 'approved', requested_by: 'منى سالم', approved_by: 'محمد حسن', approved_by_me: fm },
        bank_account: { id: 'ba1', bank_name: 'بنك مصر', holder_hint: 'مح***', last4: '7890' } }),
      R({ id: 'r5', case_no: 'AC-15', file_no: 'P-2026-000315', status: 'late_rejected', days_passed: 17, bucket: '15+', deadline_passed: true, late_auth_ref: 'MN-77', recorded: null }),
      R({ id: 'r6', case_no: 'AC-16', file_no: 'P-2026-000316', status: 'refund_requested', days_passed: 6, bucket: '0-7', conversion_mode: 'after_service', credit_remaining: 0,
        recorded: who('استقبال', 'منى سالم'), confirmed: who('محاسب', 'أحمد علي'), approved: { role_label: 'مدير مالي', name: 'محمد حسن' },
        pending_request: { id: 'q6', kind: 'approval_refund', by: 'منى سالم' }, last_refund: { id: 'rf6', amount: 1300, status: 'pending', requested_by: 'منى سالم' },
        bank_account: { id: 'ba1', bank_name: 'بنك مصر', holder_hint: 'مح***', last4: '7890' } }),
      R({ id: 'r7', case_no: 'AC-17', file_no: 'P-2026-000317', status: 'refunded', days_passed: 20, bucket: '15+', conversion_mode: 'after_service',
        last_refund: { id: 'rf7', amount: 500, status: 'paid', bank_last4: '7890', reference: 'TRX-551', transferred_on: '2026-12-12' } })
    ];
    var accounts = [
      { id: 'ba1', patient_id: 'p1', file_no: 'P-2026-000314', bank_name: 'بنك مصر', holder_hint: 'مح***', last4: '7890', iban_last4: '0002', status: 'active', relationship: 'parent',
        shared_with_files: 1, created_by: 'أحمد علي', created_by_me: role === 'accountant', approved_by: 'محمد حسن' },
      { id: 'ba2', patient_id: 'p1', file_no: 'P-2026-000314', bank_name: 'البنك الأهلي المصري', holder_hint: 'شر***', last4: '4411', iban_last4: '9981', status: 'pending', relationship: 'employer',
        created_by: 'مريم', created_by_me: false }
    ];
    w.SSMPDAuth = { currentAdmin: { id: 'me', role: role } }; w.SSMPDRoles = { rolesOf: function (a) { return [a.role]; } };
    w.SSMPDToast = { show: function (m) { calls.push(['toast', m]); } };
    w.SSMPDDb = { client: { rpc: function (n, a) { calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
      var ok = function (d) { return Promise.resolve({ data: d, error: null }); };
      if (n === 'clinic_finance_approval_cases') return ok({ rows: rows, me: 'me', summary: { temp_waiting_count: 3, temp_waiting_total: 4500, waiting_confirm: 1, waiting_approval: 3, waiting_transfer: 1, late_rejected: 1 } });
      if (n === 'clinic_finance_patient_bank_command') {
        if (a.p_action === 'search') return ok({ rows: accounts });
        if (a.p_action === 'reveal') return ok({ id: a.p_payload.id, bank_name: 'بنك مصر', holder_name: 'محمد أحمد', account_no: '1234567890', iban: 'EG380019000500000000263180002' });
        if (a.p_action === 'propose') return ok({ id: 'ba9', status: 'pending', message: 'اتحفظ — مستني اعتماد شخص تاني' });
        return ok({ id: a.p_payload.id, status: 'active' });
      }
      return ok({ status: 'ok' }); } } };
    return { calls: calls, rows: rows };
  };
})(typeof window !== 'undefined' ? window : globalThis);
