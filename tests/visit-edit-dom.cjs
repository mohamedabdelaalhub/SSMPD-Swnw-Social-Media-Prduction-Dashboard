// ci:fast
// «تعديل الزيارة» (owner 2026-12-12 «نفّذ», sample «التعديل من مكانه»; mig 20261212300000). Sample data only.
//  A) RECEPTION (today-visit-edit.js, opened by the «تعديل الزيارة» button of a finished «تشغيل اليوم» card): every executed service of the
//     visit with its doctor in place (a nurse-performed one is not listed); «أشعة أسنان» lists only the doctors who do it; no change → a
//     message, no request; no reason → a message; «احفظ التعديل» → a confirmation «هيتبعت طلب واحد فيه: …» (no doctor fee anywhere);
//     «رجوع» keeps the choices; «تمام، ابعته» sends ONE clinic_reception_visit_edit_request with only the changed service; ✕ closes.
//  B) FINANCIAL MANAGER (approvals window): the request reads «تعديل زيارة» with no «0» amount, and «تفاصيل» shows «قبل / بعد» with the
//     fee move (clinic_reception_visit_edit_preview), read-only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'); const { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const root = path.join(__dirname, '..'), read = (f) => fs.readFileSync(path.join(root, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 30));
const WS = '11111111-1111-4111-8111-111111111111', AT = new Date().toISOString();
(async () => {
  // ---------------- A) reception ----------------
  const ops = read('assets/js/today/today-operations.js'), fix = read('assets/js/reception/fix-visit.js');
  assert.match(ops, /s==='completed'&&a\.visit_id&&can\('collect'\)&&window\.SSMPDVisitEdit\)rest\+=action\('visit_edit',a\.id,'تعديل الزيارة'\)/, 'the button sits on a finished card, for whoever may collect');
  assert.match(ops, /name==='visit_edit'\)\{.*SSMPDVisitEdit\.open\(c,findAppointment\(id\)/, 'the button opens the edit window');
  assert.match(fix, /\['visit_edit','تعديل الزيارة'/, '«في غلط في زيارة» offers it too');
  const data = { services: [{ id: 's1', code: 'K1', name: 'كشف أسنان', department: 'الاسنان' }, { id: 's5', code: 'X5', name: 'أشعة أسنان', department: 'الاشعة' }, { id: 's9', code: 'N1', name: 'حقنة', department: 'التمريض' }],
    providers: [{ id: 'pr', name: 'د. أشعة', department: 'الاشعة' }, { id: 'pd1', name: 'د. نور', department: 'الاسنان' }, { id: 'pd2', name: 'د. هبة', department: 'الاسنان' }, { id: 'pg', name: 'د. جلدية', department: 'الجلدية' }],
    provider_service_scopes: { pd1: ['X5'], pd2: ['X5'] }, provider_departments: {}, basic_service_ids: [],
    orders: [{ id: 'o1', visit_id: 'v1', service_id: 's1', provider_id: 'pd1', status: 'completed', snapshot: { name: 'كشف أسنان' } },
      { id: 'o2', visit_id: 'v1', service_id: 's5', provider_id: 'pr', status: 'completed', snapshot: { name: 'أشعة أسنان' } },
      { id: 'o3', visit_id: 'v1', service_id: 's9', provider_id: 'pd1', status: 'completed', performed_by: 'n1', snapshot: { name: 'حقنة' } },
      { id: 'o4', visit_id: 'v1', service_id: 's1', provider_id: 'pd1', status: 'cancelled', snapshot: { name: 'كشف قديم' } }] };
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, d = w.document, calls = [], toasts = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto });
  w.SSMPDToast = { show: (m) => toasts.push(m) };
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); return Promise.resolve({ data: { id: 'rq', replayed: false }, error: null }); } } };
  w.eval(read('assets/js/reception/reception-visit-doctors.js')); w.eval(read('assets/js/today/today-visit-edit.js'));
  let sent = 0;
  w.SSMPDVisitEdit.open({ workspace: WS, data }, { id: 'ap1', visit_id: 'v1', patient_name: 'مريض تجريبي' }, { onSent: () => { sent++; } });
  const m = d.querySelector('[data-ve]'); assert(m, 'the window opens');
  assert.equal(m.querySelector('[role="dialog"]').getAttribute('aria-modal'), 'true');
  assert(m.textContent.includes('تعديل الزيارة — مريض تجريبي'));
  const sels = [...m.querySelectorAll('[data-ve-doc]')]; assert.deepEqual(sels.map((s) => s.getAttribute('data-ve-doc')), ['o1', 'o2'], 'executed services only, not the nurse one or a cancelled one');
  const xr = m.querySelector('[data-ve-doc="o2"]');
  assert.equal(xr.value, 'pr', 'the doctor saved now is chosen');
  assert.deepEqual([...xr.options].map((o) => o.value), ['pr', 'pd1', 'pd2'], 'X-ray: only the doctors who do it (+ the one saved now)');
  assert(xr.options[0].textContent.includes('المسجّل دلوقتي'));
  const save = m.querySelector('[data-ve-save]'); assert.equal(save.textContent, 'احفظ التعديل'); assert.equal(save.getAttribute('type'), 'submit');
  save.click(); await tick();
  assert.equal(m.querySelector('[data-ve-status]').textContent, 'ما غيّرتش أي دكتور.'); assert.equal(calls.length, 0);
  xr.value = 'pd2'; save.click(); await tick();
  assert(m.querySelector('[data-ve-status]').textContent.includes('اكتب سبب التعديل')); assert.equal(calls.length, 0);
  m.querySelector('[data-ve-reason]').value = 'اللي عمل الأشعة د. هبة'; save.click(); await tick();
  const conf = m.querySelector('[data-ve-confirm]'); assert(conf, 'a confirmation before sending');
  const ct = m.textContent;
  assert(ct.includes('هيتبعت طلب واحد فيه') && ct.includes('«أشعة أسنان»: د. أشعة ← د. هبة') && ct.includes('السبب: اللي عمل الأشعة د. هبة'));
  assert(!ct.includes('كشف أسنان»:'), 'the unchanged service is not in the request');
  assert(!/أتعاب|ج\.م|\d+ ج/.test(ct), 'no doctor fee on the reception screen');
  const back = m.querySelector('[data-ve-back]'); assert.equal(back.textContent, 'رجوع'); back.click(); await tick();
  assert.equal(m.querySelector('[data-ve-doc="o2"]').value, 'pd2', '«رجوع» keeps the choice'); assert.equal(m.querySelector('[data-ve-reason]').value, 'اللي عمل الأشعة د. هبة');
  m.querySelector('[data-ve-save]').click(); await tick();
  const go = m.querySelector('[data-ve-send]'); assert.equal(go.textContent, 'تمام، ابعته'); go.click(); await tick(60);
  assert.equal(calls.length, 1, 'ONE request'); const [n, a] = calls[0];
  assert.equal(n, 'clinic_reception_visit_edit_request');
  assert.deepEqual([a.p_workspace, a.p_appointment, a.p_reason, JSON.stringify(a.p_changes)], [WS, 'ap1', 'اللي عمل الأشعة د. هبة', JSON.stringify([{ order_id: 'o2', provider_id: 'pd2' }])]);
  assert.match(a.p_token, /^[0-9a-f-]{36}$/);
  assert(!d.querySelector('[data-ve]'), 'closes after sending'); assert.equal(sent, 1, 'the card refreshes'); assert(toasts[0].includes('طلب واحد للموافقة'));
  // ✕ and Escape
  w.SSMPDVisitEdit.open({ workspace: WS, data }, { id: 'ap1', visit_id: 'v1' }, {});
  const x = d.querySelector('[data-ve] [data-ve-close]'); assert.equal(x.textContent, '✕'); assert.equal(x.getAttribute('aria-label'), 'إغلاق'); x.click(); assert(!d.querySelector('[data-ve]'), '✕ closes');
  w.SSMPDVisitEdit.open({ workspace: WS, data }, { id: 'ap1', visit_id: 'v1' }, {});
  d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert(!d.querySelector('[data-ve]'), 'Escape closes');
  w.SSMPDVisitEdit.open({ workspace: WS, data }, { id: 'ap1', visit_id: 'v1' }, {});
  d.querySelector('[data-ve-cancel]').click(); assert(!d.querySelector('[data-ve]'), '«إلغاء» closes');
  // a visit not on the screen
  w.SSMPDVisitEdit.open({ workspace: WS, data }, { id: 'ap9', visit_id: 'v9' }, {});
  assert(d.querySelector('[data-ve]').textContent.includes('مفيش خدمة متنفذة')); d.querySelector('[data-ve-back]').click(); assert(!d.querySelector('[data-ve]'));
  assert.equal(calls.length, 1);

  // ---------------- B) financial manager ----------------
  const req = { source: 'rx_request', id: 'rq', kind: 'visit_edit', amount: 0, workspace_id: WS, patient: 'مريض تجريبي', visit_no: 498, by: 'موظفة تجريبية', reason: 'اللي عمل الأشعة د. هبة', at: AT, mine: false, rpc: 'clinic_reception_command' };
  const inboxData = { visible: true, can_review: true, treasury: null, shifts: [], handovers: [], counts: { total: 1 }, open_shifts: [], requests: [req] };
  const snap = { patients: [{ id: 'pt', file_no: '1', name: 'مريض تجريبي' }], providers: data.providers, visits: [{ id: 'v1', visit_no: 498, patient_id: 'pt', opened_at: AT }],
    orders: [{ id: 'o2', visit_id: 'v1', provider_id: 'pr', status: 'completed', price: 300, quantity: 1, snapshot: { name: 'أشعة أسنان' } }],
    invoices: [{ id: 'i2', visit_id: 'v1', order_id: 'o2', amount: 300, due: 0, invoice_no: 12 }],
    requests: [{ id: 'rq', kind: 'visit_edit', subject_id: 'v1', payload: { visit_id: 'v1', token: 'x', changes: [{ order_id: 'o2' }] } }], payments: [], allocations: [] };
  const preview = { id: 'rq', status: 'pending', reason: 'اللي عمل الأشعة د. هبة', lines: [{ order_id: 'o2', service: 'أشعة أسنان', from_name: 'د. أشعة', to_name: 'د. هبة', moved: 90, paid: 0, new_fee: 150 }] };
  const dom2 = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">الاستقبال</button></div><div data-journey-root><div class="journey-top"><div class="journey-top-row"><span class="journey-top-gap"></span></div></div><div class="journey-layout"></div></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w2 = dom2.window, d2 = w2.document, calls2 = [];
  w2.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'financial_manager' } }; w2.SSMPDRoles = { rolesOf: (x) => [x.role] }; w2.SSMPDToast = { show: () => {}, error: () => {} };
  w2.SSMPDDb = { client: { rpc: (n2, a2) => { calls2.push(n2); const ok = (v) => Promise.resolve({ data: v, error: null });
    if (n2 === 'clinic_review_inbox') return ok(inboxData); if (n2 === 'clinic_reception_snapshot') return ok(snap); if (n2 === 'clinic_reception_visit_edit_preview') return ok(preview); return ok({ ok: true }); } } };
  w2.eval(read('assets/js/today/today-review-details.js')); w2.eval(read('assets/js/today/today-review-inbox.js')); w2.eval(read('assets/js/approvals-banner.js'));
  await tick(80); w2.SSMPDApprovalsBanner.tick(); await tick(60);
  d2.querySelector('[data-apb-open]').click(); await tick(60);
  const m2 = d2.querySelector('[data-apb-modal]'); assert(m2, 'the approvals window opens');
  const card = m2.textContent; assert(card.includes('تعديل زيارة'), 'reads «تعديل زيارة»');
  assert(!m2.querySelector('.tri-amt'), 'no «0» amount on the card');
  m2.querySelector('[data-tri-details]').click();
  let slot; for (let i = 0; i < 60; i++) { slot = m2.querySelector('[data-rvf-for="rx_request:rq"]'); if (slot && slot.querySelector('[data-rvd-ve]')) break; await tick(15); }
  assert(slot && slot.querySelector('[data-rvd-ve]'), '«قبل / بعد» under the card');
  const b = slot.querySelector('[data-rvd-ve-before]').textContent, af = slot.querySelector('[data-rvd-ve-after]').textContent;
  assert(b.includes('أشعة أسنان') && b.includes('د. أشعة') && b.includes('90'), 'before: the old doctor and his fee');
  assert(af.includes('د. هبة') && af.includes('150'), 'after: the new doctor and her fee');
  assert(slot.textContent.includes('زيارة 498') && slot.textContent.includes('RX-12'), 'the case is still shown');
  assert(!slot.textContent.includes('token'), 'no raw request fields');
  assert(m2.textContent.includes('دكتور الخدمة بيتغيّر'), 'the «اللي هيحصل» sentence');
  assert(!/[٠-٩]/.test(slot.textContent), 'English digits');
  assert.deepEqual([...new Set(calls2)].sort(), ['clinic_reception_snapshot', 'clinic_reception_visit_edit_preview', 'clinic_review_inbox'], 'read-only');
  console.log('PASS «تعديل الزيارة»: reception edits the doctor in place (eligible doctors, no fee shown), confirmation, ONE request with only the change, رجوع/✕/Escape; the reviewer sees «تعديل زيارة», no 0 amount, «قبل / بعد» with the fee move.');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
