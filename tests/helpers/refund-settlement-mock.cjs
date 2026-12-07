// Mocked backend for «تسوية استرداد اتدفع خلاص» (mig 20261207850000): the answers of public.clinic_reception_refund_settlement,
// public.clinic_reception_doctor_debts, public.clinic_reception_command('request_review') and the «حساب الطبيب» detail, shaped as the live
// server gives them after the migration. FAKE names and numbers. Shared by tests/refund-settlement-dom.cjs (jsdom) and
// tests/refund-settlement-ui.cjs (Playwright). install(window, {role}) puts SSMPDDb / SSMPDAuth / a recording SSMPDCaseDetails on the window.
function install(w, opt) {
  opt = opt || {};
  const role = opt.role || 'reception', calls = [], opened = [];
  const ADM = { reception: 'a-rec', accountant: 'a-acc', financial_manager: 'a-fm' }, me = ADM[role] || 'a-x';
  const finance = role !== 'reception', canDecide = role === 'financial_manager';
  const staff = [['a-rec', 'منار (تجريبي)', 'reception'], ['a-sho', 'شروق (تجريبي)', 'reception'], ['a-acc', 'مريم (تجريبي)', 'accountant'], ['a-fm', 'مدير مالي (تجريبي)', 'financial_manager'],
    ['a-z', 'زينة (تجريبي)', 'reception'], ['a-m', 'محمود (تجريبي)', 'reception'], ['a-h', 'هبة (تجريبي)', 'customer_service'], ['a-k', 'كريم (تجريبي)', 'accountant'],
    ['a-y', 'ياسمين (تجريبي)', 'customer_service'], ['a-s', 'سارة (تجريبي)', 'reception']].map(x => ({ id: x[0], name: x[1], role: x[2] }));
  const shifts = [{ id: 'sh-sho', cashier_id: 'a-sho', owner: 'شروق (تجريبي)', register: 'خزينة الاستقبال', opened_at: '2026-12-07T14:00:00Z' },
    { id: 'sh-rec', cashier_id: 'a-rec', owner: 'منار (تجريبي)', register: 'خزينة الاستقبال 2', opened_at: '2026-12-07T15:00:00Z' }];
  const cases = [{ invoice_id: 'i303', reference: 'RX-303', patient: 'مريض تجريبي', file_no: 'F-1', phone: '0100', service: 'كشف الاستشاري', doctor: 'د. منى حسن (اسم وهمي)', amount: 600, paid: 600, created_at: '2026-12-05T17:40:00Z' }];
  for (let n = 1; n <= 9; n++) cases.push({ invoice_id: 'i3' + (10 + n), reference: 'RX-3' + (10 + n), patient: 'مريض تجريبي ' + (n + 1), file_no: 'F-' + (n + 1), phone: '0101' + n, service: 'كشف متابعة', doctor: 'د. منى حسن (اسم وهمي)', amount: 300, paid: 300, created_at: '2026-12-0' + (n % 6 + 1) + 'T12:00:00Z' });
  const rows = [];
  const S = { rows, calls, opened };
  const cairoDay = iso => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(iso));
  function quote(p) {
    const c = cases.find(x => x.invoice_id === p.invoice_id); if (!c) throw new Error('اختار الحالة (فاتورة خدمة اتنفذت)');
    const amt = p.amount != null ? Number(p.amount) : c.paid, fee = c.invoice_id === 'i303' ? 225 : 100, out = c.invoice_id === 'i303' ? 200 : 0;
    const rev = Math.round(fee * amt / c.amount * 100) / 100, debt = Math.min(rev, Math.max(0, out - Math.max(0, fee - rev)));
    const paidAt = p.paid_at || new Date().toISOString(), d1 = cairoDay(paidAt), d0 = cairoDay(c.created_at);
    const timing = d1 !== d0 ? 'other_day' : (p.channel === 'shift' && p.shift_id === 'sh-orig') ? 'same_shift' : 'other_shift';
    const paying = p.channel === 'shift' ? shifts.find(s => s.id === p.shift_id) : shifts.find(s => s.cashier_id === p.paid_by);
    return { invoice_id: c.invoice_id, reference: c.reference, patient: c.patient, service: c.service, doctor: c.doctor, invoice_amount: c.amount, paid: c.paid, refundable: c.paid,
      amount: amt, fee, paid_out: out, fee_reversed: p.fee_policy === 'center' ? 0 : rev, debt: p.fee_policy === 'center' ? 0 : debt,
      fee_if_center: { kept: fee, still_due: fee - out, loss: amt }, fee_if_doctor: { reversed: rev, debt, cancelled: rev - debt, loss: amt - rev },
      paid_at: paidAt, timing, service_day: d0, book_day: cairoDay(new Date().toISOString()), needs_owner: false,
      origin: { at: c.created_at, method: 'instapay', shift_id: 'sh-orig', owner: 'زينة (تجريبي)', register: 'خزينة الاستقبال', open: false },
      paying: { shift_id: paying ? paying.id : null, owner: paying ? paying.owner : null, open: !!paying } };
  }
  const label = { service: 'شكوى من الخدمة', price: 'السعر', wait: 'الانتظار', other: 'غيره' };
  const nameOf = id => (staff.find(a => a.id === id) || {}).name || 'موظف';
  function row(p, x) {
    return { id: 's' + (rows.length + 1), request_id: 'r' + (rows.length + 1), invoice_id: x.invoice_id, reference: x.reference, patient: x.patient, service: x.service, doctor: x.doctor,
      amount: Number(p.amount), paid_at: p.paid_at, paid_by: p.paid_by, paid_by_name: nameOf(p.paid_by), channel: p.channel, reason_kind: p.reason_kind, reason_label: label[p.reason_kind],
      reason: p.reason, fee_policy: p.fee_policy, timing: x.timing, quote: x, status: 'pending', created_by: me, created_by_name: nameOf(me), created_at: new Date().toISOString(),
      debt_amount: 0, custody_status: null };
  }
  // one settlement from someone else, pending (so the FM can decide) + one approved pocket custody of Shorouk
  const seedQ = quote({ invoice_id: 'i303', amount: 600, fee_policy: 'doctor', channel: 'pocket', paid_by: 'a-sho', paid_at: '2026-12-07T18:15:00Z' });
  rows.push(Object.assign(row({ amount: 600, paid_at: '2026-12-07T18:15:00Z', paid_by: 'a-sho', channel: 'pocket', reason_kind: 'service', reason: 'المريض اشتكى إن الكشف كان سريع ومفيش شرح', fee_policy: 'doctor' }, seedQ),
    { id: 'seed1', request_id: 'rseed1', created_by: 'a-sho', created_by_name: 'شروق (تجريبي)' }));
  rows.push(Object.assign(row({ amount: 300, paid_at: '2026-12-06T13:00:00Z', paid_by: 'a-sho', channel: 'pocket', reason_kind: 'wait', reason: 'انتظر ساعتين ومشي', fee_policy: 'center' },
    quote({ invoice_id: 'i311', amount: 300, fee_policy: 'center', channel: 'pocket', paid_by: 'a-sho', paid_at: '2026-12-06T13:00:00Z' })),
    { id: 'seed2', request_id: 'rseed2', created_by: 'a-rec', created_by_name: 'منار (تجريبي)', status: 'approved', custody_status: 'owed', decided_by_name: 'مدير مالي (تجريبي)', decided_at: '2026-12-06T15:00:00Z' }));
  const debts = { name: 'د. منى حسن (اسم وهمي)', total: 700, remaining: 60, debts: [
    { id: 'd1', kind: 'refund', source: 'doctor_receivable_refund', invoice_id: 'i303', reference: 'RX-303', request_id: 'rseed1', reason_kind: 'service', reason_label: 'شكوى من الخدمة', reason: 'المريض اشتكى إن الكشف كان سريع ومفيش شرح',
      amount: 200, at: '2026-12-07T19:02:00Z', remaining: 60, case: 'مريض تجريبي', service: 'كشف الاستشاري', settlement: { paid_at: '2026-12-07T18:15:00Z', paid_by_name: 'شروق (تجريبي)', channel: 'pocket', timing: 'other_day' },
      deductions: [{ kind: 'fee', amount: 140, at: '2026-12-08T11:20:00Z', invoice_id: 'i350', reference: 'RX-350', service: 'كشف الاستشاري', fee: 140, left: 60 }] },
    { id: 'd2', kind: 'void_after_payout', source: 'service_void', invoice_id: 'i189', reference: 'RX-189', request_id: 'rv189', reason: 'الخدمة اتسجلت بالغلط', amount: 500, at: '2026-12-02T10:00:00Z', remaining: 0,
      case: 'مريض تجريبي 9', service: 'جلسة ليزر', deductions: [{ kind: 'earlier_dues', amount: 300, at: '2026-12-02T10:00:00Z', left: 200 }, { kind: 'fee', amount: 200, at: '2026-12-04T12:00:00Z', invoice_id: 'i240', reference: 'RX-240', service: 'كشف', fee: 200, left: 0 }] }] };
  w.SSMPDAuth = { currentAdmin: { id: me, role } };
  w.SSMPDToast = { show: (m, k) => calls.push(['toast', k, m]) };
  w.SSMPDCaseDetails = { link: (attrs, text) => '<button type="button" class="rx-case-link" data-case-open ' + attrs + ' title="افتح تفاصيل الحالة">' + text + '</button>', open: o => { opened.push(o); return Promise.resolve(); } };
  w.document.addEventListener('click', ev => { const b = ev.target && ev.target.closest && ev.target.closest('[data-case-open]'); if (!b) return; ev.preventDefault(); ev.stopPropagation();
    opened.push({ invoice: b.getAttribute('data-case-invoice'), no: b.getAttribute('data-case-no') }); }, true);
  w.SSMPDPrint = { esc: s => String(s), money: n => Number(n).toFixed(2), METHOD: { cash: 'نقدي', bank: 'تحويل بنكي', instapay: 'إنستا باي' }, words: () => 'ستمائة جنيهًا فقط لا غير',
    stamp: v => String(v), title: (t, l, no) => '<h2>' + t + '</h2><b>' + no + '</b>', meta: () => '', kv: (a, b) => a + b, sig: () => '', page: b => b, documentHtml: (t, b) => b, open: html => { S.printed = html; } };
  w.SSMPDDb = { client: { rpc: async (name, args) => {
    const a = args && args.p_action, p = (args && args.p_payload) || {};
    calls.push([name, a, JSON.parse(JSON.stringify(p))]);
    try {
      if (name === 'clinic_reception_refund_settlement') {
        if (a === 'options') return { data: { workspace_id: 'ws1', me, finance, can_decide: canDecide, staff, shifts } };
        if (a === 'cases') { const q = String(p.q || '').trim(); return { data: { cases: cases.filter(c => !q || [c.reference, c.patient, c.phone, c.file_no].some(v => String(v).includes(q))) } }; }
        if (a === 'quote') return { data: quote(p) };
        if (a === 'file') {
          if (!p.reason || p.reason.length < 5 || !p.reason_kind) throw new Error('اكتب السبب (5 حروف على الأقل)');
          const x = quote(p), r = row(p, x); rows.unshift(r); return { data: r };
        }
        if (a === 'list') return { data: { rows: rows.filter(r => finance || r.created_by === me || r.paid_by === me), me, can_decide: canDecide } };
        if (a === 'custody') { if (!finance) throw new Error('العهد بتاعة الموظفين للحسابات بس'); return { data: { me, rows: rows.filter(r => r.custody_status === 'owed'), treasuries: [{ id: 'fs-main', register: 'الخزينة الرئيسية', owner: 'مدير مالي (تجريبي)' }] } }; }
        if (a === 'repay') {
          const r = rows.find(x => x.id === p.id); if (r.paid_by === me) throw new Error('مينفعش ترجّع العهدة لنفسك');
          if (p.method !== 'cash' && !(p.reference || '').trim()) throw new Error('اكتب رقم العملية / التحويل');
          Object.assign(r, { custody_status: 'repaid', repay_method: p.method, repay_reference: p.reference || null, repay_no: 'RSC-0A1B2C3D', repaid_at: '2026-12-07T20:00:00Z', repaid_by_name: nameOf(me) });
          return { data: r };
        }
      }
      if (name === 'clinic_reception_command' && a === 'request_review') {
        if (!canDecide) throw new Error('القرار ده للمدير المالي أو الإدارة بس');
        const r = rows.find(x => x.request_id === p.id); if (r.created_by === me) throw new Error('اللي سجّل التسوية مينفعش يقرر فيها');
        r.status = p.approve ? 'approved' : 'rejected'; r.decided_by_name = nameOf(me); r.decided_at = new Date().toISOString(); if (p.approve && r.channel === 'pocket') r.custody_status = 'owed';
        if (p.approve && r.fee_policy === 'doctor') r.debt_amount = r.quote.debt; return { data: { id: r.request_id } };
      }
      if (name === 'clinic_reception_doctor_debts') return { data: debts };
      if (name === 'clinic_reception_doctor_payout') return { data: { name: 'د. منى حسن (اسم وهمي)', state: 'nothing', payable: 0, held: 0, paid_today: 0, invoices: [], payouts: [] } };
      return { data: null, error: { message: 'unexpected ' + name + ' ' + a } };
    } catch (e) { return { data: null, error: { message: e.message } }; }
  } } };
  return S;
}
if (typeof module !== 'undefined' && module.exports) module.exports = { install }; else window.__rsInstall = install;
