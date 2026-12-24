// ci:fast
// Patient safety (2026-12-23): opening a patient form and saving it unchanged must leave the record identical, and a failed
// load must never be saved over real data. Real render-patients.js in jsdom, fake db, super_admin.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const sleep = ms => new Promise(r => setTimeout(r, ms || 30));
const clone = x => JSON.parse(JSON.stringify(x));

const PROFILE = () => ({ patient_id: 'p1', chronic_conditions: [
  { name: 'smoking', has: false, medication: '' }, { name: 'blood_pressure', has: true, medication: 'دواء تجريبي' }, { name: 'diabetes', has: false, medication: '' },
  { name: 'thyroid', has: false, medication: '' }, { name: 'kidney_disease', has: false, medication: '' }, { name: 'tumors', has: false, medication: '' },
  { name: 'drug_allergies', has: false, medication: '' }, { name: 'ربو', has: true, medication: '' }],
  surgeries: [{ name: 'عملية تجريبية', notes: '', has: true, year: 2001 }, { name: '', notes: '', has: false }], family_history: [{ disease: 'السكر', has: true, relative: 'الأب' }] });
const PATIENT = { id: 'p1', full_name: 'مريض تجريبي', phone: '01000000000', phone_owner: 'self', email: null, age: 40, gender: 'male', medical_record_no: '7', last_visit_date: '2026-01-02', patient_code: 'P-1' };
const VISIT = { id: 'v1', patient_id: 'p1', visit_date: '2026-01-02', complaint: 'ألم', blood_pressure: '120/80', referred_to_other_doctor: false, follow_up_date: null };
const MEDS = [{ medicine_name: 'دواء أ', strength: '5', dosage: 'قرص', frequency_hours: 12, duration_days: 5, start_date: '2026-01-02', start_time: '09:00:00', instructions: '', status: 'active' }];

async function open(opts) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://app.test/' });
  const w = dom.window, state = { writes: [], toasts: [], fail: Object.assign({}, opts.fail) };
  const reads = {
    getPatientFiles: () => ({ patient: clone(PATIENT), files: [] }), getPatientMedicalProfile: () => opts.profile === null ? null : (opts.profile || PROFILE()),
    listPatientVisits: () => [clone(VISIT)], listVisitMedications: () => clone(MEDS), listVisitMedicationDoseCompletions: () => [],
    listContractsForPatientVisit: () => [{ contract_id: 'c9', entity_name: 'جهة تجريبية', is_current_patient_contract: true }]
  };
  const writers = ['savePatientMedicalProfile', 'updatePatientRecord', 'updatePatientVisit', 'addPatientVisit', 'setVisitMedications'];
  w.SSMPDDb = new Proxy({}, { get: (_, n) => {
    if (n === 'client') return undefined;
    return (...args) => {
      if (writers.includes(n)) { state.writes.push([n, clone(args)]); return Promise.resolve({ id: 'v1' }); }
      if (state.fail[n]) { state.fail[n]--; return Promise.reject(new Error('network')); }
      return Promise.resolve(reads[n] ? reads[n]() : (/^list/.test(n) ? [] : null));
    };
  } });
  w.eval(read('assets/js/roles.js'));
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'super_admin', active: true } };
  w.SSMPDToast = { show: (t, k) => state.toasts.push([t, k]) };
  w.eval(read('assets/js/patients/render-patients.js'));
  w.SSMPDRenderPatients.openPatientById('p1');
  await sleep(150);
  const $ = q => w.document.querySelector(q);
  assert.ok($('[data-edit-medical]'), 'patient file rendered: ' + w.document.body.textContent.slice(0, 200));
  return { w, state, $, click: async q => { assert.ok($(q), 'missing ' + q); $(q).click(); await sleep(); } };
}

(async () => {
  // 1. medical history: unchanged save writes nothing, only has:true is ticked, other names are kept
  let t = await open({});
  await t.click('[data-edit-medical]');
  const ticked = () => [...t.w.document.querySelectorAll('[data-chronic-check]')].filter(c => c.checked).map(c => c.dataset.chronicCheck);
  assert.deepEqual(ticked(), ['blood_pressure'], 'only has === true is ticked');
  assert.match(t.$('[data-mp-others]').textContent, /ربو/);
  await t.click('#mp-save');
  assert.deepEqual(t.state.writes, [], 'unchanged medical history writes nothing');
  await t.click('[data-edit-medical]');
  t.$('[data-chronic-check="diabetes"]').checked = true;
  await t.click('#mp-save');
  const saved = t.state.writes[0][1][1], want = PROFILE();
  want.chronic_conditions[2] = { name: 'diabetes', has: true, medication: '' };
  for (const k of ['chronic_conditions', 'surgeries', 'family_history']) assert.deepEqual(saved[k], want[k], k + ': only the change, nurse name and extra fields kept');

  // 2. medical history that failed to load: error + retry, never an empty form
  t = await open({ fail: { getPatientMedicalProfile: 2 } });   // the file view and the form both fail
  await t.click('[data-edit-medical]');
  assert.equal(t.$('#mp-save'), null, 'no form after a failed load');
  await t.click('[data-mp-retry]');
  assert.ok(t.$('#mp-save'), 'retry loads the form');
  assert.deepEqual(ticked(), ['blood_pressure'], 'form is built on the fresh read');
  assert.deepEqual(t.state.writes, []);

  // 3. patient details: unchanged writes nothing; one change writes only it
  t = await open({});
  await t.click('[data-edit-personal]'); await t.click('#ep-save');
  assert.deepEqual(t.state.writes, [], 'unchanged details write nothing');
  await t.click('[data-edit-personal]'); t.$('#ep-age').value = '41'; await t.click('#ep-save');
  assert.deepEqual(t.state.writes, [['updatePatientRecord', ['p1', { age: 41 }]]]);

  // 4. visit: unchanged writes nothing (and no contract is added to an old visit)
  t = await open({});
  await t.click('[data-edit-visit="v1"]'); await t.click('#vs-save');
  assert.deepEqual(t.state.writes, [], 'unchanged visit writes nothing');
  await t.click('[data-edit-visit="v1"]'); t.$('#vs-complaint').value = 'صداع'; await t.click('#vs-save');
  assert.deepEqual(t.state.writes, [['updatePatientVisit', ['v1', { complaint: 'صداع' }]]], 'only the change; medicines not rewritten');

  // 5. visit medicines that failed to load can never be saved over
  t = await open({ fail: { listVisitMedications: 1 } });
  await t.click('[data-edit-visit="v1"]');
  t.$('#vs-complaint').value = 'صداع';
  await t.click('#vs-save');
  assert.deepEqual(t.state.writes, [], 'save refused while medicines are not loaded');
  assert.equal(t.$('#vs-add-medication').disabled, true);
  await t.click('[data-med-retry]');
  await t.click('#vs-save');
  assert.deepEqual(t.state.writes, [['updatePatientVisit', ['v1', { complaint: 'صداع' }]]], 'after retry the save goes through, medicines untouched');
  console.log('PASS patient file saves: unchanged = no write, only has:true ticked, other names kept, failed load is never saved');
  process.exit(0);
})().catch(e => { console.error(e.message || e); process.exit(1); });
