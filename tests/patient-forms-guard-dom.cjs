// ci:fast
// Patient file forms (2026-12-31), REAL db.js + patient-profile-ui.js + render-patients.js + patient-medical-report.js + doctor-day.js in jsdom over a small in-memory server:
//  1. two people on one report: the second save is refused, the first one's text stays, the second one's stays in the open form;
//  2. two presses on «حفظ» = one row, and a retry after a lost answer updates that row; 3. ✕ and a click outside ask before typed text is thrown away
//  (every form of the file, the medical report and the doctor's sheet); an untouched form closes at once; a drag from inside never closes.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), sleep = ms => new Promise(r => setTimeout(r, ms || 25));
const w = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://app.test/' }).window, $ = q => w.document.querySelector(q);
const T = {}, toasts = [], state = { slow: 0, loseAnswer: false }; let clock = 0;
const stamp = () => '2026-12-31T10:00:00.' + String(++clock).padStart(6, '0') + '+00:00';
function from(table) {   // the part of supabase-js the record saves use
  const rows = T[table] = T[table] || [], q = { op: 'select', where: [] };
  const run = async () => {
    if (state.slow) await sleep(state.slow);
    const hit = rows.filter(r => q.where.every(([k, v]) => r[k] === v)); let out = hit;
    if (q.op === 'insert') { const id = q.row.id || 'gen-' + rows.length; if (rows.some(r => r.id === id)) return { data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint "' + table + '_pkey"' } };
      if (/_profiles?$/.test(table) && rows.some(r => r.patient_id === q.row.patient_id)) return { data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint' } };
      const r = { updated_at: stamp(), ...q.row, id }; rows.push(r); out = [r]; if (state.loseAnswer) { state.loseAnswer = false; return { data: null, error: { message: 'Failed to fetch' } }; } }
    if (q.op === 'update') { hit.forEach(r => Object.assign(r, q.row)); if (state.loseAnswer && hit.length) { state.loseAnswer = false; return { data: null, error: { message: 'Failed to fetch' } }; } }   // the server keeps the updated_at it was sent (no trigger on these tables)
    const data = JSON.parse(JSON.stringify(out)); if (q.one && !data.length && !q.maybe) return { data: null, error: { message: 'JSON object requested, multiple (or no) rows returned' } };
    return { data: q.one ? data[0] || null : data, error: null };
  };
  const api = { select: () => api, order: () => api, insert: r => (q.op = 'insert', q.row = r, api), update: r => (q.op = 'update', q.row = r, api), eq: (k, v) => (q.where.push([k, v]), api), single: () => (q.one = true, api), maybeSingle: () => (q.one = q.maybe = true, api), then: (a, b) => run().then(a, b) };
  return api;
}
const DAY = { archive_patient_id: 'p1', patient: 'مريض تجريبي', note: { note: 'قديم', diagnosis: '' }, triage: null, past: [] };
const rpc = async (n, a) => n === 'medical_report_context' ? { data: { can_write: true, approve_all: true, my_doctor_keys: [], doctors: [{ key: 'd1', name: 'د. تجربة' }], en: {} }, error: null }
  : n === 'clinic_reception_doctor_day' || n === 'doctor_day' ? { data: a.p_action === 'patient' ? DAY : { ok: true }, error: null } : { data: null, error: null };
w.SSMPD_CONFIG = { supabase: { url: 'https://api.test', anonKey: 'k' } };
w.supabase = { createClient: () => ({ from, rpc: (n, a) => rpc(n, a || {}), auth: { getSession: async () => ({ data: {} }), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }) }) };
w.HTMLDialogElement.prototype.showModal = function () { this.setAttribute('open', ''); }; w.HTMLDialogElement.prototype.close = function () { this.removeAttribute('open'); };
if (!w.crypto.randomUUID) w.crypto.randomUUID = () => require('crypto').randomUUID();
for (const f of ['roles', 'db', 'patients/patient-profile-ui', 'patients/patient-medical-report', 'management/doctor-day']) w.eval(read('assets/js/' + f + '.js'));
w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'super_admin', active: true } }; w.SSMPDToast = { show: (t, k) => toasts.push([t, k]) }; w.eval(read('assets/js/patients/render-patients.js'));
const F = w.SSMPDRenderPatients, P = { id: 'p1', full_name: 'مريض تجريبي', age: 30, gender: 'male' }, top = () => [...w.document.querySelectorAll('.modal-backdrop')].pop(), ask = () => $('[data-form-leave]');
const type = (el, v) => { el.value = v; el.dispatchEvent(new w.Event('input', { bubbles: true })); };
(async () => {
  // 1. two editors of one lab request
  T.patient_lab_requests = [{ id: 'l1', patient_id: 'p1', tests: [], others_text: 'قديم أ', diagnosis: 'قديم ب', updated_at: stamp() }];
  F.clinicalForms.labRequest(P, { ...T.patient_lab_requests[0] }, () => {}); const second = top(); type(second.querySelector('#lr-diagnosis'), 'كتبها التاني');
  Object.assign(T.patient_lab_requests[0], { others_text: 'كتبها الأول', updated_at: stamp() });   // the first one saves meanwhile
  second.querySelector('#lr-save').click(); await sleep(60);
  assert.deepEqual([T.patient_lab_requests[0].others_text, T.patient_lab_requests[0].diagnosis], ['كتبها الأول', 'قديم ب'], 'the first save stays'); assert.match(toasts.pop()[0], /عدّل شخص آخر هذا السجل/);
  assert.equal(second.isConnected, true); assert.equal(second.querySelector('#lr-diagnosis').value, 'كتبها التاني', 'what the second one wrote is still in the form'); assert.equal(second.querySelector('#lr-save').disabled, false); second.remove();
  // the same for the one row per patient, and for a row somebody else created meanwhile
  T.patient_medical_profile = [{ id: 'm', patient_id: 'p1', surgeries: [], updated_at: stamp() }]; const seen = T.patient_medical_profile[0].updated_at; T.patient_medical_profile[0].updated_at = stamp();
  await assert.rejects(w.SSMPDDb.savePatientMedicalProfile('p1', { surgeries: [1] }, 'a1', seen), /عدّل شخص آخر/);
  await w.SSMPDDb.savePatientMedicalProfile('p1', { surgeries: [1] }, 'a1', T.patient_medical_profile[0].updated_at); assert.deepEqual(T.patient_medical_profile[0].surgeries, [1]);
  // 2. two presses, then a retry after a lost answer
  for (const [form, table, save] of [[F.clinicalForms.labRequest, 'patient_lab_requests', '#lr-save'], [F.clinicalForms.radiologyRequest, 'patient_radiology_requests', '#rr-save'], [F.reportForms.dental, 'patient_dental_reports', '#dr-save'], [F.reportForms.physio, 'patient_physio_reports', '#pr-save']]) {
    const n = (T[table] || []).length; state.slow = 30; form(P, null, () => {}); await sleep(80); const b = top().querySelector(save); b.click(); assert.equal(b.disabled, true); b.click(); b.onclick(); await sleep(140); state.slow = 0;
    assert.equal(T[table].length, n + 1, table + ': two presses, one row'); w.document.querySelectorAll('.modal-backdrop').forEach(x => x.remove());
  }
  let n = T.patient_lab_requests.length; F.clinicalForms.labRequest(P, null, () => {}); type($('#lr-others'), 'أول'); state.loseAnswer = true; $('#lr-save').click(); await sleep(60); assert.match(toasts.pop()[0], /خطأ/);
  type($('#lr-others'), 'أول وتاني'); $('#lr-save').click(); await sleep(60); assert.equal(T.patient_lab_requests.length, n + 1, 'a retry after a lost answer is the same row'); assert.equal(T.patient_lab_requests[n].others_text, 'أول وتاني'); assert.equal(top(), undefined);
  // the answer of an EDIT is lost: the second press is the same person, also when he changed more meanwhile; a colleague's save in between still stops it
  { const r0 = T.patient_lab_requests[n]; F.clinicalForms.labRequest(P, { ...r0 }, () => {}); type($('#lr-others'), 'تعديل'); state.loseAnswer = true; $('#lr-save').click(); await sleep(60); assert.match(toasts.pop()[0], /خطأ/); assert.equal(r0.others_text, 'تعديل');
    type($('#lr-others'), 'تعديل وزيادة'); $('#lr-save').click(); await sleep(60); assert.equal(r0.others_text, 'تعديل وزيادة', 'not «somebody else changed it»'); assert.equal(top(), undefined);
    F.clinicalForms.labRequest(P, { ...r0 }, () => {}); type($('#lr-others'), 'تالت'); state.loseAnswer = true; $('#lr-save').click(); await sleep(60); toasts.pop(); Object.assign(r0, { others_text: 'زميل', updated_at: stamp() });
    $('#lr-save').click(); await sleep(60); assert.match(toasts.pop()[0], /عدّل شخص آخر/); assert.equal(r0.others_text, 'زميل'); top().remove(); }
  T.patient_psychology_profiles = []; state.loseAnswer = true; await assert.rejects(w.SSMPDDb.savePatientPsychologyProfile('p9', { session_type: 'child' }, 'a1', null)); await w.SSMPDDb.savePatientPsychologyProfile('p9', { session_type: 'family' }, 'a1', null);
  assert.deepEqual(T.patient_psychology_profiles.map(x => x.session_type), ['family'], 'the one row per patient, first save with a lost answer'); await sleep(5); await assert.rejects(w.SSMPDDb.savePatientPsychologyProfile('p9', { session_type: 'child' }, 'a1', null), /عدّل شخص آخر/);
  // prescriptions and sessions: one row per form
  for (const [table, add] of [['patient_prescriptions', x => w.SSMPDDb.savePrescription('p1', x, 'a1')], ['patient_speech_sessions', x => w.SSMPDDb.addPatientSpeechSession('p1', x, 'a1')], ['patient_psychology_sessions', x => w.SSMPDDb.addPatientPsychologySession('p1', x, 'a1')]]) {
    state.loseAnswer = true; await assert.rejects(add({ new_id: 'n1', note: 'أ' })); await add({ new_id: 'n1', note: 'ب' }); assert.deepEqual(T[table].map(x => x.note), ['ب'], table); }
  // 3. typed text is never thrown away silently
  const leaves = async (name, open, field) => {
    open(); await sleep(80); let f = top(); f.click(); await sleep(); assert.equal(f.isConnected, false, name + ': an untouched form closes'); assert.equal(ask(), null);
    open(); await sleep(80); f = top(); type(f.querySelector(field), 'كلام'); const press = t => t.dispatchEvent(new w.MouseEvent('mousedown', { bubbles: true }));
    press(f.querySelector(field)); f.click(); await sleep(); assert.equal(ask(), null, name + ': a drag from inside does nothing'); assert.equal(f.isConnected, true);
    for (const way of ['outside', 'x']) { if (way === 'x') f.querySelector('.modal-close').click(); else { press(f); f.click(); } await sleep(); assert.match(ask().textContent, /اللي كتبته هيروح/, name + ' ' + way); $('[data-leave-stay]').click(); await sleep(); assert.equal(f.isConnected, true); assert.equal(f.querySelector(field).value, 'كلام'); }
    f.querySelector('.modal-close').click(); await sleep(); $('[data-leave-go]').click(); await sleep(); assert.equal(f.isConnected, false, name + ': closes once confirmed'); };
  const S = F.specialistForms;
  for (const [name, open, field] of [['lab', () => F.clinicalForms.labRequest(P, null, () => {}), '#lr-others'], ['radiology', () => F.clinicalForms.radiologyRequest(P, null, () => {}), '#rr-others'], ['dental', () => F.reportForms.dental(P, null, () => {}), '#dr-plan'], ['physio', () => F.reportForms.physio(P, null, () => {}), '#pr-diagnosis'],
    ['rating', () => F.openExperienceRatingFormModal(P, () => {}), '#er-comment'], ['speech session', () => S.speechSession(P, [], null, () => {}), 'textarea'], ['psychology session', () => S.psychologySession(P, [], null, () => {}), 'textarea'], ['psychology assessment', () => S.psychologyAssessment(P, null, () => {}), 'textarea'],
    ['medical report', () => w.SSMPDMedicalReport.openForm(P, null, () => {}), '#mr-body']]) await leaves(name, open, field);
  // chips and marks count as writing too
  F.reportForms.dental(P, null, () => {}); $('#dr-add-session').click(); await sleep(); top().querySelector('.modal-close').click(); await sleep(); assert(ask(), 'an added row counts'); $('[data-leave-go]').click(); await sleep();
  // the doctor's sheet
  w.SSMPDDoctorDay.open('ap1'); await sleep(60); let sh = $('[data-dd-sheet]'); assert(sh && sh.querySelector('[data-dd-note]'), 'sheet drawn: ' + (sh && sh.textContent)); sh.click(); await sleep(); assert.equal(sh.isConnected, false, 'nothing typed: closes');
  w.SSMPDDoctorDay.open('ap1'); await sleep(60); sh = $('[data-dd-sheet]'); type(sh.querySelector('[data-dd-note]'), 'ملاحظة جديدة');
  assert(sh.querySelector('[role="dialog"]').hasAttribute('data-form-guard'), 'the sheet asks by itself: the guard of all windows (unsaved-text.js) leaves it alone, or the doctor gets two questions');
  for (const go of [() => sh.click(), () => sh.querySelector('[data-dd-close]').click(), () => w.document.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' }))]) { go(); await sleep(); assert.match($('[data-dd-confirm]').textContent, /ملاحظات لم تُحفظ/); $('[data-dd-yes]').click(); await sleep(); assert.equal(sh.isConnected, true); }
  sh.querySelector('[data-dd-save]').click(); await sleep(60); sh.querySelector('[data-dd-close]').click(); await sleep(); assert.equal(sh.isConnected, false, 'saved: closes without a question');
  w.SSMPDDoctorDay.open('ap1'); await sleep(60); sh = $('[data-dd-sheet]'); type(sh.querySelector('[data-dd-diag]'), 'تشخيص'); sh.querySelector('[data-dd-close]').click(); await sleep(); $('[data-dd-no]').click(); await sleep(); assert.equal(sh.isConnected, false, 'closes once confirmed');
  console.log('PASS patient forms: a stale save is refused, two presses make one row, typed text is never thrown away silently');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
