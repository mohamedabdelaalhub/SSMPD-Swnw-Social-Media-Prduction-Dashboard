// ci:fast
// «عيادتي اليوم» (owner 2026-12-21 «ابني الشكل الأول الكروت»): a real sono_doctor account lands on «التقارير», which opens the
// cards (doctor-day.js, lazy ?v=1) instead of the table. Every button is clicked as that doctor: نادِ / بدأ / خلص (+ confirm),
// the card → patient sheet (triage first with amber out-of-range values, allergy, chronic, last visits), احفظ الملاحظة,
// طلب تحاليل / أشعة (archive forms), خلص الكشف (+ the missing-supply second confirm), ✕ / Esc / outside click, ⟳ تحديث,
// → كل التقارير. The owner preview keeps the table. No prices, no phones.
const assert = require('node:assert/strict'), fs = require('fs'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
const A1 = 'a0000000-0000-4000-8000-000000000001', A2 = 'a0000000-0000-4000-8000-000000000002', A3 = 'a0000000-0000-4000-8000-000000000003',
  A4 = 'a0000000-0000-4000-8000-000000000004', A5 = 'a0000000-0000-4000-8000-000000000005';
const LIST = { day: '2026-12-21', linked: true, doctor: 'د. تجربة',
  rows: [
    { appointment_id: A1, time: '10:30', patient: 'تجربة', file_no: 'P-1', service: 'كشف باطنة', state: 'in_visit', paid: true, triage: 'recorded' },
    { appointment_id: A2, time: '10:45', patient: 'تجربة', file_no: 'P-2', service: 'متابعة', state: 'called', paid: true, triage: 'recorded', wait_min: 9 },
    { appointment_id: A3, time: '11:00', patient: 'تجربة', file_no: 'P-3', service: 'كشف باطنة', state: 'waiting', paid: false, triage: 'none', wait_min: 2 },
    { appointment_id: A4, time: '11:30', patient: 'تجربة', file_no: 'P-4', service: 'استشارة', state: 'booked', paid: false, triage: 'none' },
    { appointment_id: A5, time: '09:30', patient: 'تجربة', file_no: 'P-5', service: 'متابعة', state: 'done', paid: true, triage: 'recorded' }],
  totals: { booked: 1, waiting: 2, in_visit: 1, done: 1, no_show: 0 } };
const PATIENT = { appointment_id: A1, archive_patient_id: 'p0000000-0000-4000-8000-000000000001', patient: 'تجربة', full_name: 'تجربة واحد', file_no: 'P-1',
  triage: { status: 'recorded', bp_sys: 150, bp_dia: 95, pulse: 80, spo2: 97, chief_complaint: 'صداع من 3 أيام' },
  allergies: 'بنسلين', chronic: ['ضغط', 'سكر', 'smoking', 'blood_pressure'], visits: [{ day: '2026-12-02', service: 'متابعة', doctor: 'د. تجربة', diagnosis: 'توتر' }], note: null };

async function mount(opts = {}) {
  const calls = [], lazy = [];
  const dom = new JSDOM('<body><div id="v"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://t.test/' });
  const w = dom.window;
  let doneTries = 0;
  w.SSMPDDb = { client: { rpc: (n, a) => {
    calls.push([n, a]);
    if (n === 'report_catalog') return Promise.resolve({ data: { reports: [{ code: 'doctor_day', title: 'حالاتي اليوم', area: 'doctors', allowed: true }], branches: [] } });
    if (n === 'report_target_can_propose') return Promise.resolve({ data: false });
    if (n === 'report_doctor_day') return Promise.resolve({ data: { day: '2026-12-21', mode: 'preview', linked: true, rows: [], totals: {}, options: { doctors: [] } } });
    if (n === 'doctor_day') {
      const act = a.p_action;
      if (act === 'list') return Promise.resolve({ data: opts.unlinked ? { linked: false, rows: [], totals: {} } : LIST });
      if (act === 'patient') return Promise.resolve({ data: PATIENT });
      if (act === 'done' && opts.missingSupply && !a.p_payload.missing_ack && doneTries++ === 0)
        return Promise.resolve({ error: { message: 'فيه مستلزم بيتحاسب ناقص على الزيارة — راجع التنبيه وأكد الإنهاء' } });
      return Promise.resolve({ data: { ok: true } });
    }
    return Promise.resolve({ data: null });
  } } };
  w.SSMPDAuth = { currentAdmin: { id: 'd1', role: opts.role || 'sono_doctor', active: true } };
  w.SSMPDToast = { show: (m, k) => calls.push(['toast', m, k]) };
  w.SSMPDLazy = { script: list => { const l = [].concat(list); lazy.push(...l);
    if (l.some(u => /doctor-day\.js/.test(u)) && !w.SSMPDDoctorDay) w.eval(fs.readFileSync('assets/js/management/doctor-day.js', 'utf8')); return Promise.resolve(); } };
  w.SSMPDRenderPatients = { clinicalForms: { labRequest: (p, e, cb) => { calls.push(['labForm', p]); cb(); }, radiologyRequest: (p, e, cb) => { calls.push(['radForm', p]); cb(); } } };
  w.eval(fs.readFileSync('assets/js/roles.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/management/render-reports.js', 'utf8'));
  const host = w.document.getElementById('v');
  w.SSMPDRenderReports.render(host); await tick(); await tick(); await tick();
  return { w, host, calls, lazy };
}
const acts = (calls, a) => calls.filter(c => c[0] === 'doctor_day' && c[1].p_action === a);

(async () => {
  // landing: a doctor lands on «التقارير»
  { const dom = new JSDOM('<body></body>', { runScripts: 'outside-only' }); dom.window.eval(fs.readFileSync('assets/js/roles.js', 'utf8'));
    assert.equal(dom.window.SSMPDRoles.defaultTab({ role: 'sono_doctor' }), 'doctor_day', 'sono_doctor lands on «عيادتي اليوم»'); }

  let { w, host, calls, lazy } = await mount();
  const doc = w.document;
  assert.ok(/assets\/js\/management\/doctor-day\.js\?v=/.test(lazy), 'cards are lazy-loaded with a ?v= version');
  assert.ok(!calls.some(c => c[0] === 'report_doctor_day'), 'the doctor does not get the table');
  assert.match(host.textContent, /عيادتي اليوم/);
  assert.match(host.textContent, /د\. تجربة/);
  assert.equal(host.querySelectorAll('[data-dd-card]').length, 5);
  assert.deepEqual([...host.querySelectorAll('.dd-cnt b')].map(b => b.textContent), ['1', '2', '1', '1'], 'counters محجوز / في الانتظار / معي الآن / انتهى');
  assert.deepEqual([...host.querySelectorAll('.dd-sec')].map(s => s.textContent), ['معي الآن', 'في الانتظار (بالترتيب)', 'محجوز ولم يصل', 'انتهى اليوم']);
  assert.match(host.querySelector(`[data-dd-card="${A3}"]`).textContent, /لم يُفحص بعد/);
  assert.match(host.querySelector(`[data-dd-card="${A2}"]`).textContent, /تم الفحص ✓/);
  assert.equal(host.querySelector(`[data-dd-card="${A4}"] [data-dd-triage]`), null, 'no triage chip before arrival');
  assert.match(host.querySelector(`[data-dd-card="${A2}"]`).textContent, /ينتظر منذ 9 دقائق/);
  assert.match(host.querySelector(`[data-dd-card="${A3}"]`).textContent, /ينتظر منذ دقيقتين/);
  assert.deepEqual([0, 1, 2, 3, 10, 11, 25].map(w.SSMPDDoctorDay._minutes), ['دقيقة واحدة', 'دقيقة واحدة', 'دقيقتين', '3 دقائق', '10 دقائق', '11 دقيقة', '25 دقيقة'], 'Arabic number agreement');
  assert.match(host.querySelector(`[data-dd-card="${A1}"] [data-dd-paid]`).textContent, /تم التحصيل ✓/);
  assert.match(host.querySelector(`[data-dd-card="${A3}"] [data-dd-paid]`).textContent, /لم يُحصَّل/);
  assert.doesNotMatch(host.textContent, /ج\.م|جنيه|EGP|01[0-9]{9}/, 'no prices, no phones');
  const COLLOQ = /النهارده|دلوقتي|معايا|مستني|لسه|مفيش|اتحصّل|اتعمل|اتفحص|ماوصلوش|خلصوا|بيحمّل|هيت|بيت|كلّم/;
  assert.doesNotMatch(host.textContent, COLLOQ, 'owner 2026-12-21: the doctor screen is Modern Standard Arabic');

  // نادِ (first waiting is the orange one) / بدأ / خلص
  const call = host.querySelector(`[data-dd-card="${A3}"] [data-dd-act="call"]`);
  assert.ok(call.classList.contains('al')); call.click(); await tick();
  assert.equal(acts(calls, 'call').pop()[1].p_payload.appointment_id, A3);
  assert.ok(calls.some(c => c[0] === 'toast' && /تم نداء المريض/.test(c[1])));
  host.querySelector(`[data-dd-card="${A2}"] [data-dd-act="start"]`).click(); await tick();
  assert.equal(acts(calls, 'start').pop()[1].p_payload.appointment_id, A2);
  host.querySelector(`[data-dd-card="${A1}"] [data-dd-act="done"]`).click(); await tick();
  let dlg = doc.querySelector('[data-dd-confirm]'); assert.ok(dlg, 'خلص asks first');
  dlg.querySelector('[data-dd-x]').click(); await tick();
  assert.equal(doc.querySelector('[data-dd-confirm]'), null, '✕ closes the confirm'); assert.equal(acts(calls, 'done').length, 0);
  host.querySelector(`[data-dd-card="${A1}"] [data-dd-act="done"]`).click(); await tick();
  doc.querySelector('[data-dd-yes]').click(); await tick();
  assert.equal(acts(calls, 'done').pop()[1].p_payload.appointment_id, A1);

  // ⟳ تحديث
  const before = acts(calls, 'list').length; host.querySelector('[data-dd-refresh]').click(); await tick();
  assert.equal(acts(calls, 'list').length, before + 1);

  // card → sheet
  host.querySelector(`[data-dd-card="${A1}"]`).click(); await tick(); await tick();
  let sh = doc.querySelector(`[data-dd-sheet="${A1}"]`); assert.ok(sh, 'sheet opens');
  assert.equal(acts(calls, 'patient').pop()[1].p_payload.appointment_id, A1);
  const first = sh.querySelector('.dd-sheet').children[2];
  assert.ok(first && first.hasAttribute('data-dd-triage-box'), 'triage is at the very top of the sheet');
  assert.equal(sh.querySelectorAll('[data-dd-warn]').length, 1, 'only the high blood pressure is amber');
  assert.match(sh.querySelector('[data-dd-warn]').textContent, /150\/95.*مرتفع/);
  assert.match(sh.querySelector('[data-dd-allergy]').textContent, /بنسلين/);
  assert.match(sh.querySelector('[data-dd-chronic]').textContent, /ضغط · سكر · التدخين · الضغط$/);   // stored keys read in Arabic, typed names stay
  assert.doesNotMatch(sh.querySelector('[data-dd-chronic]').textContent, /smoking|blood_pressure/);
  assert.ok(!sh.querySelector('[data-dd-smoking]'), 'an older server sends no smoking field: no line');
  // «التدخين» (request #54): its own line between allergy and chronic flags, and not twice
  w.eval(fs.readFileSync('assets/js/patients/patient-smoking.js', 'utf8')); PATIENT.smoking = { name: 'smoking', has: true, status: 'current', per_day: 20 };
  sh.querySelector('[data-dd-close]').click(); await tick(); host.querySelector(`[data-dd-card="${A1}"]`).click(); await tick(); await tick(); sh = doc.querySelector(`[data-dd-sheet="${A1}"]`);
  assert.equal(sh.querySelector('[data-dd-smoking]').textContent, 'مدخّن — 20 سيجارة يوميًا');   // a doctor's screen is formal assert.equal(sh.querySelector('[data-dd-smoking]').nextElementSibling, sh.querySelector('[data-dd-chronic]'));
  assert.doesNotMatch(sh.querySelector('[data-dd-chronic]').textContent, /التدخين/); delete PATIENT.smoking;
  assert.match(sh.textContent, /2026-12-02 — متابعة · د\. تجربة · التشخيص: توتر/);
  assert.doesNotMatch(sh.textContent, COLLOQ, 'the sheet is Modern Standard Arabic too');
  sh.querySelector('[data-dd-note]').value = 'صداع'; sh.querySelector('[data-dd-diag]').value = 'توتر';
  sh.querySelector('[data-dd-save]').click(); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(acts(calls, 'note_save').pop()[1].p_payload)), { appointment_id: A1, note: 'صداع', diagnosis: 'توتر' });
  sh.querySelector('[data-dd-lab]').click(); sh.querySelector('[data-dd-rad]').click(); await tick();
  assert.equal(calls.filter(c => c[0] === 'labForm').pop()[1].id, PATIENT.archive_patient_id);
  assert.equal(calls.filter(c => c[0] === 'radForm').pop()[1].full_name, 'تجربة واحد');
  sh.querySelector('[data-dd-close]').click(); await tick();
  assert.equal(doc.querySelector('[data-dd-sheet]'), null, '✕ closes the sheet');
  host.querySelector(`[data-dd-card="${A1}"]`).click(); await tick(); await tick();
  doc.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); await tick();
  assert.equal(doc.querySelector('[data-dd-sheet]'), null, 'Esc closes the sheet');
  host.querySelector(`[data-dd-card="${A1}"]`).click(); await tick(); await tick();
  sh = doc.querySelector('[data-dd-sheet]'); sh.click(); await tick();
  assert.equal(doc.querySelector('[data-dd-sheet]'), null, 'outside click closes the sheet');

  // → كل التقارير
  host.querySelector('[data-dd-back]').click(); await tick();
  assert.equal(host.querySelector('[data-dd]'), null); assert.ok(host.querySelector('[data-code="doctor_day"]'), 'back to all reports');
  host.querySelector('[data-code="doctor_day"]').click(); await tick(); await tick();
  assert.ok(host.querySelector('[data-dd]'), 'the report card opens the cards again for a doctor');

  // خلص الكشف from the sheet with a missing billable supply → second confirm → missing_ack
  ({ w, host, calls } = await mount({ missingSupply: true }));
  host.querySelector(`[data-dd-card="${A1}"]`).click(); await tick(); await tick();
  w.document.querySelector('[data-dd-finish]').click(); await tick();
  w.document.querySelector('[data-dd-yes]').click(); await tick(); await tick();
  dlg = w.document.querySelector('[data-dd-confirm]'); assert.ok(dlg && /مستلزم ناقص/.test(dlg.textContent), 'the missing supply asks again');
  dlg.querySelector('[data-dd-yes]').click(); await tick(); await tick();
  const dn = acts(calls, 'done'); assert.equal(dn.length, 2); assert.equal(dn[1][1].p_payload.missing_ack, true);

  // an unlinked doctor sees the notice
  ({ host } = await mount({ unlinked: true }));
  assert.ok(host.querySelector('[data-dd-unlinked]'));

  // the owner keeps the table preview
  ({ host, calls } = await mount({ role: 'super_admin' }));
  assert.equal(host.querySelector('[data-dd]'), null, 'owner does not get the doctor cards');
  console.log('PASS doctor-day-ui'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
