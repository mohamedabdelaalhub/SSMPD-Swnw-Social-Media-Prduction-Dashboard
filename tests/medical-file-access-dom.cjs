// ci:fast
// «الملف الطبي» (owner 2026-12-27, 20261227160000) on the REAL screens in jsdom, one case per role:
//   reception / customer service / nursing: the psychology, speech and behaviour parts say «حسابك مالوش صلاحية» — never «مفيش», no count, no button; everything else of the file stays;
//   the treating doctor: reads, no phone, no button the server would refuse; on the day of his case the prescription and request buttons are there as before;
//   archive / management: exactly as before; a server without the function: exactly as before. «حالاتي» and «فتح الملف الطبي» are pressed.
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs'), { stripTypeScriptTypes } = require('node:module');
const read = f => fs.readFileSync(f, 'utf8'), tick = (n = 30) => new Promise(r => setTimeout(r, n));
const ID = n => `00000000-0000-4000-8000-00000000000${n}`, P = { id: ID(1), full_name: 'مريض تجربة', patient_code: 'P-T-1', age: 40, phone: '01900000001' };
const row = (n, x) => Object.assign({ id: ID(n), patient_id: P.id, report_date: '2026-12-01', created_by: 'someone' }, x);
async function open(admin, access, opts = {}) {
  const toasts = [], dom = new JSDOM('<main id="view-container"></main>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://example.test' }), w = dom.window, calls = [], errors = [];
  w.addEventListener('error', e => errors.push(e.message)); w.scrollTo = () => {}; w.open = () => null; w.confirm = () => true; w.prompt = () => null;
  w.SSMPDToast = { show(m, k) { toasts.push(m); if (k === 'error') errors.push(m); } }; w.SSMPDAuth = { currentAdmin: Object.assign({ id: 'me', active: true }, admin) };
  w.SSMPDLazy = { css: async () => {}, script: async l => { calls.push(['lazy', l[0]]); if (/patient-my-files/.test(l[0])) w.eval(read('assets/js/patients/patient-my-files.js')); } };
  const patient = Object.assign({}, P); if (access && access.read_only) delete patient.phone;
  const db = { client: { from: () => ({ select: () => ({ in: async () => ({ data: [] }) }) }), rpc: async (n, a) => { calls.push(['rpc', n, a]); return n === 'medical_report_context' && opts.ctx !== undefined ? (opts.ctx ? { data: opts.ctx } : { error: { message: 'x' } }) : { data: null }; } },
    listMedicalReports: async () => opts.reports || [], saveMedicalReport: async (...a) => { calls.push(['report', ...a]); return Object.assign({ id: 'new' }, a[1]); },
    getPatientArchiveStats: async () => ({}), getPatientFiles: async () => ({ patient, files: [] }), getPatientMedicalProfile: async () => opts.empty === false ? { chronic_conditions: [], surgeries: [], family_history: [] } : null, getPatientSpeechProfile: async () => null, getPatientPsychologyProfile: async () => null,
    listPatientPsychologySessions: async () => opts.sessions || [], listPrescriptions: async () => [row(2, { rx_text: 'x', created_by: 'me' }), row(3, { rx_text: 'y' })], listLabRequests: async () => [row(4, { tests: ['CBC'] })],
    listRadiologyRequests: async () => [row(5, { items: ['x'] })], listPatientVisits: async () => [{ id: ID(6), visit_date: '2026-12-01' }], refreshOverdueFollowups: async () => 0,
    ...(opts.empty === undefined ? {} : opts.empty ? { listPrescriptions: async () => [], listLabRequests: async () => [], listRadiologyRequests: async () => [], listPatientVisits: async () => [] } : {
      listPatientVisits: async () => ['attended', 'no_show', 'rescheduled', 'pending', null, null].map((x, i) => ({ id: ID(i + 1), visit_date: '2026-12-0' + (i + 1), follow_up_date: '2027-01-0' + (i + 1), follow_up_status: x })),
      listEchoReports: async () => [row(1, {})], listDentalReports: async () => [row(1, {})], listPhysioReports: async () => [row(1, { visit_date: '2026-12-01' })], listNutritionVisits: async () => [row(1, { visit_date: '2026-12-01', meals: [] })] }),
    patientAllergy: async () => opts.allergy || null, listMyDoctorAssignments: async () => opts.referred || [], myPatientFiles: async s => { calls.push(['mine', s]); if (opts.mine) return opts.mine(s); return [{ id: P.id, name: P.full_name, code: P.patient_code, age: 40, last: '2026-12-10' }]; } };
  if (access !== undefined) db.patientFileAccess = async () => access;
  w.SSMPDDb = new Proxy(db, { get: (o, k) => k === 'patientFileAccess' ? o[k] : o[k] || (() => Promise.resolve([])) });
  for (const f of ['roles', 'nutrition-view', 'patients/patient-medical-report', 'patients/patient-file-look', 'patients/patient-profile-ui', 'patients/child-assessment-forms', 'patients/portal-visibility-controls', 'patients/psychology-workspace', 'patients/render-patients']) w.eval(read('assets/js/' + f + '.js'));
  const root = w.document.getElementById('view-container');
  if (opts.screen) { w.SSMPDRenderPatients.render(root); await tick(60); } else { w.SSMPDRenderPatients.openPatientById(P.id); await tick(150); }
  return { w, calls, errors, toasts, root, $: s => w.document.querySelector(s), $$: s => [...w.document.querySelectorAll(s)], text: () => w.document.body.textContent };
}
const A = x => Object.assign({ treating: false, read_only: false, psychology: true, speech: true, behavior: true, skills: true, requests: false }, x);
const WRITES = '[data-add-visit],[data-edit-visit],[data-edit-lab-request],[data-edit-radiology-request],[data-edit-medical],[data-edit-personal],[data-upload-cat],[data-add-psychology-session],[data-add-speech-session],[data-del-prescription],[data-portal-vis]';
(async () => {
  let h;
  for (const [role, flag] of [['reception', 'has_archive_reception_access'], ['customer_service', 'has_archive_reception_access'], ['reception', 'has_archive_access'], ['nursing', 'has_archive_access'], ['nursing', 'has_archive_review_access']]) {
    const flagged = flag !== 'has_archive_reception_access', full = flag === 'has_archive_access';
    h = await open({ role, roles: [role], [flag]: true }, A({ psychology: false, speech: false, behavior: false, skills: flagged }));
    const psy = h.$('[data-psychology-hidden]'); assert(psy, role + ': the part is there'); assert.match(psy.textContent, /حسابك مالوش صلاحية يشوف الجلسات النفسية/); assert(psy.querySelector('details summary'), 'the long text is behind «إزاي؟»');
    assert.doesNotMatch(h.text(), /مفيش جلسات نفسية/); assert.equal(h.$$('[data-add-psychology-session],[data-edit-psychology-profile]').length, 0);
    assert.equal(h.$$('[data-specialist-history]').length, 0, 'the specialists\' window would hold nothing for him');
    const card = psy.closest('.pp-specialty'); assert.match(card.querySelector('summary').textContent, /مالوش صلاحية/); assert.doesNotMatch(card.querySelector('summary').textContent, /سجل/); assert(!card.closest('.pp-empty-specialties'), 'not under «لسه مفيهاش سجلات»');
    assert.equal(h.$$('[data-ca-denied]').length, flagged ? 1 : 2); assert.match(h.$('[data-ca-section="behavior"]').textContent, /حسابك مالوش صلاحية يشوف استمارات تعديل السلوك/); assert.equal(h.$$('[data-ca-new="behavior"]').length, 0); assert.equal(h.$$('[data-ca-new="skills"]').length, full ? 1 : 0, 'skills as before');
    const sp = h.$('[data-speech-hidden]'); assert(sp, role + ': the speech part is there'); assert.match(sp.textContent, /حسابك مالوش صلاحية يشوف جلسات التخاطب/); assert(sp.querySelector('details summary')); assert.doesNotMatch(h.text(), /مفيش جلسات تخاطب/);
    assert.equal(h.$$('[data-view-speech-assessment],[data-edit-speech-profile],[data-add-speech-session]').length, 0);
    const spCard = sp.closest('.pp-specialty'); assert.match(spCard.querySelector('summary').textContent, /التخاطب.*مالوش صلاحية/); assert(!spCard.closest('.pp-empty-specialties'));
    assert.match(h.text(), /01900000001/, 'the phone stays'); assert.equal(h.$$('[data-print-prescription]').length, 2, 'prescriptions stay'); assert.equal(!!h.$('[data-add-visit]'), full, 'visits as before'); assert.deepEqual(h.errors, []); h.w.close();
  }
  // unchanged: archive, management, and a server without the function
  for (const acc of [A(), null, undefined]) {
    h = await open({ role: 'page_manager', roles: ['page_manager'], has_archive_access: true }, acc);
    assert(!h.$('[data-psychology-hidden],[data-speech-hidden],[data-ca-denied]')); assert.match(h.text(), /مفيش جلسات نفسية مسجلة/); assert.match(h.text(), /مفيش جلسات تخاطب مسجلة/); assert(h.$('[data-specialist-history]') && h.$('[data-add-psychology-session]') && h.$('[data-view-speech-assessment]') && h.$('[data-add-speech-session]') && h.$('[data-ca-new="behavior"]') && h.$('[data-edit-lab-request]') && h.$('[data-add-visit]')); assert.deepEqual(h.errors, []); h.w.close();
  }
  h = await open({ role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: true }, A({ psychology: false, speech: false, behavior: false, skills: false }));
  assert.match(h.$('[data-speech-hidden]').textContent, /لا يملك حسابك صلاحية الاطلاع على جلسات التخاطب/);
  assert(h.$('[data-add-visit]') && h.$('[data-new-prescription]'), 'the referred doctor writes as before'); h.w.close();
  // the treating doctor, with and without the archive flag
  for (const flag of [true, false]) {
    h = await open({ role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: flag }, A({ treating: true, read_only: true, psychology: false, behavior: false }));
    assert.equal(h.$$(WRITES).length, 0, 'read only: ' + h.$$(WRITES).map(b => b.outerHTML.slice(0, 80))); assert.equal(h.$$('[data-new-prescription],[data-new-lab-request],[data-new-radiology-request],[data-edit-prescription]').length, 0);
    assert.doesNotMatch(h.text(), /التليفون|الهاتف/); assert.match(h.$('[data-psychology-hidden]').textContent, /لا يملك حسابك صلاحية/); assert.equal(h.$$('[data-ca-denied]').length, 1, 'behaviour only'); assert(h.$('[data-view-speech-assessment]') && !h.$('[data-speech-hidden]'), 'he reads speech');
    assert.equal(h.$$('[data-print-prescription]').length, 2, 'he reads every prescription'); assert.deepEqual(h.errors, []); h.w.close();
    h = await open({ role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: flag }, A({ treating: true, read_only: true, psychology: false, behavior: false, requests: true }));
    assert(h.$('[data-new-prescription]') && h.$('[data-new-lab-request]') && h.$('[data-new-radiology-request]'), 'today\'s case'); assert.deepEqual(h.$$('[data-edit-prescription]').map(b => b.getAttribute('data-edit-prescription')), [ID(2)], 'his own prescription only'); assert.equal(h.$$(WRITES).length, 0); h.w.close();
  }
  h = await open({ role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: true }, A({ treating: true, read_only: true }), { sessions: [{ id: ID(7), session_number: 1, session_at: '2026-12-01T10:00:00Z', next_session_plan: 'خطة تجربة' }] });
  assert.match(h.text(), /خطة تجربة/, 'the treating psychiatrist reads the session'); assert.equal(h.$$('[data-edit-psychology-session],[data-del-psychology-session]').length, 0); h.w.close();

  // «تقرير طبي جديد»: the treating doctor may write one under his own name (20261215900000), so the button is drawn exactly when that save would pass
  { const REP = [row(1, { doctor_key: 'K1', doctor_name: 'طبيب تجربة 1', status: 'approved', body_text: 'x' }), row(2, { doctor_key: 'K2', doctor_name: 'طبيب تجربة 2', status: 'approved', body_text: 'y' }), row(3, { doctor_key: 'K2', status: 'pending', body_text: 'z' })];
    const D = [{ key: 'K1', name: 'طبيب تجربة 1', specialty: 'باطنة' }, { key: 'K2', name: 'طبيب تجربة 2', specialty: 'جلدية' }], RO = A({ treating: true, read_only: true, psychology: false, behavior: false }), dr = { role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: true };
    const shown = b => !!b && b.style.display !== 'none', ctx = x => Object.assign({ can_write: true, approve_all: false, full_archive: false, my_doctor_keys: ['K1'], doctors: D, en: {} }, x);
    let r = await open(dr, RO, { reports: REP, ctx: ctx() }); assert(shown(r.$('[data-pf-new-report]')), 'his own name is there: shown'); assert.equal(r.$$('[data-new-medical-report]').length, 0);
    assert.deepEqual(r.$$('[data-edit-medical-report]').filter(shown).map(b => b.getAttribute('data-edit-medical-report')), [ID(1)], 'edit on his own report only'); assert.equal(r.$$('[data-print-medical-report]').length, 3, 'print as before');
    r.$('[data-pf-new-report]').click(); await tick(); assert.deepEqual([...r.$('#mr-doctor').options].map(o => o.value), ['', 'K1'], 'no other doctor and no free name: the server would refuse both'); assert.equal(r.$('#mr-doctor').value, 'K1');
    r.$('#mr-body').value = 'نص تجربة'; r.$('[data-mr-act="save"]').click(); await tick(); const sv = r.calls.find(c => c[0] === 'report'); assert.deepEqual([sv[1], sv[2].doctor_key, sv[2].status], [P.id, 'K1', 'approved']); r.w.close();
    for (const [why, c] of [['no linked name', ctx({ my_doctor_keys: [] })], ['his name is not an active doctor', ctx({ doctors: [D[1]] })], ['may not write', ctx({ can_write: false })], ['the server did not answer', null]]) {
      r = await open(dr, RO, { reports: REP, ctx: c }); assert(!shown(r.$('[data-pf-new-report]')), why + ': hidden'); assert.equal(r.$$('[data-new-medical-report]').length, 0, why);
      r.$('[data-pf-tile="reports"]').click(); await tick(); assert(r.$('.mr-list')); assert(!r.$('.mr-list .mr-new'), why + ': not in the list window either'); r.w.close(); }
    for (const [admin, acc] of [[dr, A({ psychology: false })], [{ role: 'reception', roles: ['reception'], has_archive_reception_access: true }, A({ psychology: false })], [{ role: 'page_manager', roles: ['page_manager'], has_archive_access: true }, A()]]) {
      r = await open(admin, acc, { reports: REP, ctx: ctx({ my_doctor_keys: [] }) }); assert(shown(r.$('[data-pf-new-report]')), admin.role + ': as before'); assert.equal(r.$$('[data-edit-medical-report]').filter(shown).length, 3);
      r.$('[data-pf-new-report]').click(); await tick(); assert.equal(r.$('#mr-doctor').options.length, 4, 'every doctor and a free name, as before'); r.w.close(); } }

  // the empty reports card does not invite the read-only doctor to write; the button alone says whether he may
  { const dr = { role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: true };
    for (const [acc, asks] of [[A({ treating: true, read_only: true, psychology: false }), false], [A({ psychology: false }), true]]) {
      const x = await open(dr, acc, { reports: [], ctx: { can_write: false, my_doctor_keys: [], doctors: [], en: {} } }); assert.equal(/لكتابة أول تقرير/.test(x.$('[data-pf-tile="reports"]').textContent), asks); x.w.close(); } }

  // every word a doctor's account sees is formal Arabic (owner 2026-12-21, 2026-12-27); the others keep the usual wording: one switch, Roles.say
  { const USUAL = /(^|[^ء-ي])(مفيش|مافيش|الاتنين|الداشبورد|لسه|علشان|عشان|دي|ده|دول|اللي|مش|ليه|إيه|إزاي|ازاي|فين|كده|بس|بقى|بقت|دوس|شوية|تاني|تانية|أكتر|زي|كام|سيب|الجاية|العيلة|سنين|تاب|التليفون|جوه|تحت|كومنت|ليد|مرضاي|النهارده|دلوقتي|اختار|جاوب|استنى|تقدر|كمّله|هي[ء-ي]{3,}|هت[ء-ي]{3,}|بي[حر][ء-يّ]{2,}|بيجهّز|بت(?!اريخ|وقيت|أكيد)[ء-ي]{3,}|ات(?:حدث|حفظ|ضاف|عمل|رفع|حذف|مسح|نسخ|فتح|عتمد|أجّل)[ء-ي]*|ما[ء-ي]{3,}ش|م[ء-ي]{3,}ش|متأكدتش|مستني[ء-ي]*|من غير|محتاج|متعلّم|الأول)(?![ء-ي])/;
    const words = w => {
      const out = [], walk = w.document.createTreeWalker(w.document.body, 4);
      let n; while ((n = walk.nextNode())) if (n.parentElement && !/^(SCRIPT|STYLE)$/.test(n.parentElement.tagName)) out.push(n.data);
      w.document.querySelectorAll('[placeholder],[title],[aria-label]').forEach(e => out.push(e.getAttribute('placeholder') || '', e.getAttribute('title') || '', e.getAttribute('aria-label') || ''));
      return out.map(x => x.trim()).filter(Boolean); };
    const formal = (h, where) => assert.deepEqual([...new Set(words(h.w).concat(h.toasts).filter(x => USUAL.test(x)))], [], where);
    const REP = [row(1, { doctor_key: 'K1', status: 'approved', body_text: 'x' }), row(2, { doctor_key: 'K2', status: 'pending', body_text: 'z' }), row(3, { doctor_key: 'K2', status: 'pending', body_text: 'z' })];
    const ctx = { can_write: true, my_doctor_keys: ['K1'], doctors: [{ key: 'K1', name: 'طبيب' }, { key: 'K2', name: 'طبيب' }], en: {} };
    const doc = { role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: true }, plain = { role: 'sono_doctor', roles: ['sono_doctor'] };
    const RO = A({ treating: true, read_only: true, psychology: false, behavior: false });
    { const x = await open(plain, RO, { allergy: { state: 'review', items: [], file_names: [], text: 'تحتاج إلى مراجعة', text_file: 'محتاج مراجعة — اسأل المريض' } }); formal(x, 'the allergy line'); assert.match(x.$('[data-pf-allergy-row]').textContent, /تحتاج إلى مراجعة/); x.w.close(); }
    const PRESS = ['[data-pf-new-report]', '[data-add-visit]', '[data-new-prescription]', '[data-new-lab-request]', '[data-new-radiology-request]', '[data-edit-echo-report]', '[data-edit-dental-report]', '[data-edit-physio-report]', '[data-edit-nutrition-visit]', '[data-view-visit]', '[data-pf-create]'];
    let pressed = 0;
    for (const [who, admin, acc] of [['referred', doc, A({ psychology: false, speech: false, behavior: false, skills: false })], ['treating', doc, RO], ['treating today, no archive flag', plain, A({ ...RO, requests: true })], ['treating psychiatrist', plain, A({ treating: true, read_only: true })], ['an older server', doc, null]])
      for (const empty of [true, false]) {
        const x = await open(admin, acc, { ctx, empty, reports: empty ? [] : REP }), at = p => `${who}, ${empty ? 'empty' : 'full'} file, ${p}`;
        const windows = () => x.$$('.modal-backdrop,dialog'); formal(x, at('the file'));
        for (const b of x.$$('[data-no-access] summary')) assert.equal(b.textContent, 'كيف؟');
        for (const t of ['popup', 'reports']) { x.$(`[data-pf-tile="${t}"]`).click(); await tick(20); formal(x, at(t)); windows().pop().querySelector('.pf-x,.modal-close').click(); }
        for (const sel of PRESS) {
          const b = x.$(sel); if (!b || b.style.display === 'none') continue;
          const before = windows().length; b.click(); await tick(30); formal(x, at(sel)); pressed++;
          if (windows().length <= before) continue;
          const save = windows().pop().querySelector('[id$="-save"],[data-mr-act]'); if (save) { save.click(); await tick(20); formal(x, at(sel + ' save')); }
          if (windows().length > before) { windows().pop().querySelector('.modal-close,.pf-x').click(); await tick(5); } }
        x.w.close(); }
    assert(pressed >= 30, 'the forms were really opened: ' + pressed);
    for (const referred of [[], [{ id: 'r', assigned_at: '2026-12-20T10:00:00Z', patients: P }]]) { const x = await open(doc, null, { screen: true, referred }); formal(x, 'the referred cases and «حالاتي»'); assert.match(x.text(), referred.length ? /الحالات المحالة إليك/ : /لا توجد حالات محالة إليك الآن/); x.w.close(); }
    // the same screen for the others: not one word moved
    const y = await open({ role: 'page_manager', roles: ['page_manager'], has_archive_access: true }, A(), { ctx, empty: true, reports: [] });
    for (const t of ['مفيش متابعة', 'لسه مفيش', 'دوس عشان تكتب أول تقرير', 'المتابعة الجاية', 'التليفون', 'مفيش مستندات مرفوعة.', 'مفيش جلسات نفسية مسجلة.']) assert(y.text().includes(t), 'usual wording kept: ' + t); y.w.close();
    // the switch itself
    const z = await open(doc, null, { screen: true }), R = z.w.SSMPDRoles, as = a => { z.w.SSMPDAuth.currentAdmin = a; return R.say('u', 'f'); };
    assert.deepEqual([doc, plain, { role: 'reception', roles: ['reception', 'sono_doctor'] }, { role: 'reception' }, { role: 'super_admin', has_archive_view_only: true }, { role: 'nursing' }, { role: 'doctor_assistant' }, null].map(as), ['f', 'f', 'f', 'u', 'u', 'u', 'u', 'u']);
    as(doc); assert.match(R.sayError('duplicate key value'), /تعذّر إتمام العملية/); assert.match(R.sayError('السجل ده مش موجود'), /تعذّر إتمام العملية/); assert.equal(R.sayError('لا يمكنك قراءة ملف هذا المريض'), 'لا يمكنك قراءة ملف هذا المريض');
    for (const m of ['راجع بيانات المريض', 'لا توجد بيانات بتاريخ اليوم هنا', 'الهيئة غير محددة']) assert.equal(R.sayError(m), m, 'a formal message is left alone');
    as({ role: 'reception' }); assert.equal(R.sayError('duplicate key value'), 'duplicate key value'); z.w.close(); }

  // «حالاتي»
  const doc = { role: 'sono_doctor', roles: ['sono_doctor'], has_archive_view_only: true };
  h = await open(doc, A({ treating: true, read_only: true }), { screen: true, mine: s => s ? [] : [{ id: P.id, name: P.full_name + ' <b>', code: 'P-T-1', last: '2026-12-10' }] });
  assert.match(h.$('[data-mpf] h2').textContent, /^حالاتي$/); assert(!h.$('[data-mpf] b b'), 'escaped'); assert(h.$('[data-mpf-help]').hidden); h.$('[data-mpf-how]').click(); assert(!h.$('[data-mpf-help]').hidden);
  h.$('[data-mpf-q]').value = 'لا أحد'; h.$('[data-mpf-q]').dispatchEvent(new h.w.Event('input')); await tick(320); assert.deepEqual(h.calls.filter(c => c[0] === 'mine').at(-1), ['mine', 'لا أحد']); assert.match(h.$('[data-mpf-list]').textContent, /لا يوجد مريض بهذا الاسم/);
  h.$('[data-mpf-q]').value = ''; h.$('[data-mpf-q]').dispatchEvent(new h.w.Event('input')); await tick(320); h.$('[data-mpf-open]').click(); await tick(150); assert(h.$('.pp-page'), 'the file opens'); h.$('.pf-back').click(); await tick(); assert(!h.$('.pp-page') && h.$('[data-mpf-open]'), 'back to the list'); h.w.close();
  let fail = true; h = await open(doc, null, { screen: true, mine: () => { if (fail) throw Object.assign(new Error('down'), { code: '500' }); return []; } });
  assert.match(h.$('[data-mpf-list] [role=alert]').textContent, /تعذّر تحميل/); assert.doesNotMatch(h.$('[data-mpf-list]').textContent, /down/); fail = false; h.$('[data-mpf-again]').click(); await tick(40); assert.match(h.$('[data-mpf-list]').textContent, /لا توجد حالات بعد/); h.w.close();
  h = await open(doc, null, { screen: true, mine: () => { throw { code: 'PGRST202', message: 'Could not find the function' }; } }); assert.equal(h.$('[data-my-files]').innerHTML, '', 'an older server: no box'); assert.match(h.text(), /الحالات المحالة إليك/); h.w.close();

  // the specialists' window: hidden psychology says so; a specialist who only reads has no «new» button
  h = await open({ role: 'reception', roles: ['reception'], has_archive_access: true }, A({ psychology: false }));
  const snap = x => Object.assign({ patient: P, me: 'me', full_view: true, can_write: true, can_add: true, requests: [], records: [{ id: 'r', specialty: 'psychology', record_kind: 'session', data: {}, created_at: '2026-12-01' }], speech_profiles: [], speech_sessions: [{ id: 's', session_at: '2026-12-01' }], psychology_profiles: [], psychology_sessions: [], behavior_assessments: [] }, x);
  h.w.SSMPDDb.psychologySnapshot; const setSnap = v => { h.w.SSMPDDb = Object.assign({}, { psychologySnapshot: async () => v }); };
  setSnap(snap({ psychology_hidden: true, records: [] })); h.w.SSMPDPsychology.openPatient(P.id); await tick(); assert(h.$('[data-pc-no-access]')); assert.equal(h.$$('.pc-backdrop [data-pc="session"]').length, 0); h.$('[data-pc-kind="speech"]').click(); await tick(); assert(!h.$('[data-pc-no-access]') && h.$('.pc-backdrop [data-pc="session"]'), 'only what the server says is hidden');
  h.$('.pc-backdrop .modal-close').click(); assert(!h.$('.pc-backdrop'));
  setSnap(snap({ psychology_hidden: true, specialties_hidden: true, can_add: false, records: [], speech_sessions: [] })); h.w.SSMPDPsychology.openPatient(P.id); await tick();
  for (const [k, re] of [['psychology', /يشوف الجلسات النفسية/], ['speech', /يشوف جلسات التخاطب/], ['behavior', /يشوف جلسات تعديل السلوك/]]) { h.$(`[data-pc-kind="${k}"]`).click(); await tick(); assert.match(h.$('[data-pc-no-access]').textContent, re);
    assert.equal(h.$$('.pc-backdrop [data-pc="session"],.pc-backdrop [data-pc="view"]').length, 0); assert.doesNotMatch(h.$('.pc-backdrop').textContent, /لا توجد سجلات ظاهرة/); }
  h.$('.pc-backdrop .modal-close').click();
  setSnap(snap({ full_view: false, psychology_view: true, can_add: false })); h.w.SSMPDPsychology.openPatient(P.id); await tick(); assert.equal(h.$$('.pc-backdrop [data-pc="view"]').length, 1); assert.equal(h.$$('.pc-backdrop [data-pc="session"]').length, 0); assert(h.$('.pc-backdrop [data-pc="request"]')); h.w.close();

  // «فتح الملف الطبي» in the doctor's sheet
  { const dom = new JSDOM('<div id="v"></div>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://t.test/' }), w = dom.window, opened = [], toasts = [];
    w.SSMPDToast = { show: m => toasts.push(m) }; w.SSMPDRenderPatients = { openPatientById: x => opened.push(x) };
    w.SSMPDDb = { client: { rpc: async (n, a) => ({ data: a.p_action === 'patient' ? { patient: 'تجربة', file_no: 'P-T-1', archive_patient_id: P.id, visits: [], note: null } : { rows: [], totals: {} } }) } };
    w.eval(read('assets/js/management/doctor-day.js')); await w.SSMPDDoctorDay.render(w.document.getElementById('v')); w.SSMPDDoctorDay.open(ID(9)); await tick();
    const $ = s => w.document.querySelector(s); $('[data-dd-note]').value = 'لم تُحفظ'; $('[data-dd-file]').click(); assert.deepEqual(opened, []); assert.match(toasts[0], /احفظ الملاحظات/); $('[data-dd-note]').value = ''; $('[data-dd-file]').click(); assert.deepEqual(opened, [P.id]); assert(!$('[data-dd-sheet]')); w.close(); }

  // the two file edge functions: a treating doctor in, everybody else exactly as before
  for (const name of ['patient-files-list', 'patient-files-download']) {
    let handler, caller, access, seen, assignment = null; const file = { id: 'f', patient_id: P.id, category: 'lab_result', drive_file_id: 'x', file_name: 'x', mime_type: 'x' };
    const client = { auth: { getUser: async () => ({ data: { user: { id: 'u' } } }) }, rpc: async n => { seen.push(n); return n === 'patient_file_access' ? access : { data: n === 'patient_in_scope' ? true : null, error: null }; },
      from: t => { const q = { select: () => q, eq: () => q, in: () => q, is: () => q, order: () => q, not: (...a) => { seen.push(['not', ...a]); return q; }, insert: async r => { seen.push(['insert', t, r.action]); return {}; },
        maybeSingle: async () => ({ data: t === 'admins' ? caller : t === 'patient_files' ? file : t === 'patients' ? { ...P, email: 'x', branch_id: 'b' } : t === 'patient_doctor_assignments' ? assignment : null }), then: (a, b) => Promise.resolve({ data: [] }).then(a, b) }; return q; } };
    const c = { Deno: { env: { get: k => k === 'GOOGLE_SERVICE_ACCOUNT_JSON' ? '{}' : 'https://x.test' }, serve: f => handler = f }, createClient: () => client, Response, Request, URL, console, fetch: async () => { throw Error('no network'); }, crypto: globalThis.crypto };
    vm.createContext(c); vm.runInContext(stripTypeScriptTypes(read('supabase/functions/' + name + '/index.ts').replace(/^import .*\n/gm, '')), c);
    const run = async () => { seen = []; return handler(new Request('https://x.test/?file_id=f&patient_id=' + P.id, { headers: { Authorization: 'Bearer x' } })); }, IN = name === 'patient-files-list' ? 200 : 502;   // 502 = past the check, no Drive here
    const base = { id: 'd', role: 'sono_doctor', active: true, admin_extra_roles: [] }, yes = { data: { treating: true } };
    for (const flag of [true, false]) { caller = { ...base, has_archive_view_only: flag };
      access = yes; let r = await run(); assert.equal(r.status, IN, name + ' treating');
      if (IN === 200) { const b = await r.json(); assert.equal(b.treating, true); for (const k of ['phone', 'email']) assert(!(k in b.patient)); assert(seen.some(x => x[0] === 'not' && /id_document/.test(x[3]))); assert(seen.some(x => x[0] === 'insert' && x[2] === 'view'), 'the opening is logged'); }
      else { file.category = 'id_document'; assert.equal((await run()).status, 403, 'not the identity document'); file.category = 'lab_result'; }
      for (const no of [{ data: { treating: false } }, { data: null, error: { message: 'x' } }]) { access = no; assert.equal((await run()).status, 403, name + ' fails closed'); } }
    assignment = { id: 1 }; caller = { ...base, has_archive_view_only: true }; let r = await run(); assert.equal(r.status, IN, 'a referred patient, as before'); if (IN === 200) assert.equal((await r.json()).patient.phone, P.phone); assignment = null;
    access = yes; for (const role of ['reception', 'customer_service', 'designer', 'doctor_assistant']) { caller = { ...base, role }; assert.equal((await run()).status, 403, name + ' ' + role); }
  }
  console.log('medical-file-access-dom: OK');
})().catch(e => { console.error(e); process.exit(1); });
