// ci:fast
// Patient safety (2026-12-31): a part of the patient file that did not load is named and never reads «مفيش», such a file is not printed, and the
// printed file starts with the drug allergy (known / asked: none / not asked / not loaded). Real render-patients.js + patient-file-look.js in jsdom.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), sleep = ms => new Promise(r => setTimeout(r, ms || 30));
const PATIENT = { id: 'p1', full_name: 'مريض تجريبي', phone: '01000000000', age: 40, gender: 'male', patient_code: 'P-1' };
const VISIT = { id: 'v1', patient_id: 'p1', visit_date: '2026-01-02', complaint: 'ألم' };
async function open(opts) {
  const w = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><div id="view-container"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://app.test/' }).window;
  const st = { fail: opts.fail || {}, toasts: [], printed: [], allergy: opts.allergy };
  const reads = { getPatientFiles: () => ({ patient: { ...PATIENT }, files: [] }), getPatientMedicalProfile: () => ({ patient_id: 'p1', chronic_conditions: [], surgeries: [], family_history: [] }), listPatientVisits: () => [{ ...VISIT }],
    patientAllergy: () => { if (!st.allergy) throw Error('network'); return st.allergy; } };
  w.SSMPDDb = new Proxy({}, { get: (_, n) => n === 'client' || n === 'patientFileAccess' ? undefined : async () => {
    if (st.fail[n]) throw Object.assign(new Error('timeout'), st.fail[n]);
    return reads[n] ? reads[n]() : /^list/.test(n) ? [] : null; } });
  w.HTMLDialogElement.prototype.showModal = function () { this.setAttribute('open', ''); };
  w.open = () => { const d = { html: '', open() { this.html = ''; }, write(x) { this.html += x; }, close() {}, images: [] }, p = { document: d, focus() {}, print() {}, close() {} }; st.printed.push(d); return p; };
  w.eval(read('assets/js/roles.js')); w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'super_admin', active: true } }; w.SSMPDToast = { show: (t, k) => st.toasts.push([t, k]) };
  for (const f of ['patient-file-look', 'patient-profile-ui', 'render-patients']) w.eval(read('assets/js/patients/' + f + '.js'));
  w.SSMPDRenderPatients.openPatientById('p1'); await sleep(150);
  const $ = q => w.document.querySelector(q), text = () => $('.pp-page').textContent;
  const print = async () => { $('[data-pp-print]').click(); $('[data-pp-print-text]').click(); await sleep(); const p = st.printed.pop(); return p && p.html.replace(/<style>.*?<\/style>/g, '').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' '); };
  return { w, st, $, text, print };
}
(async () => {
  // loaded: no notice, the visit is there
  let t = await open({ allergy: { state: 'known', text: 'مسجَّل: بنسلين', text_file: 'مسجَّل: بنسلين', items: [{ text: 'بنسلين' }] } });
  assert.equal(t.$('[data-file-failed]'), null); assert.match(t.text(), /زيارة واحدة/);
  assert.match(await t.print(), /حساسية الأدوية: مسجَّل: بنسلين .*البيانات الشخصية.*الأمراض المزمنة: غير مسجَّل العمليات الجراحية: غير مسجَّل تاريخ مرضي بالعائلة: غير مسجَّل/);
  t.st.allergy = { state: 'not_asked', text: 'لم يُسأل المريض عن حساسية الأدوية.', text_file: 'ما اتسألش', items: [] }; assert.match(await t.print(), /حساسية الأدوية: لم يُسأل المريض/);
  t.st.allergy = null; assert.match(await t.print(), /حساسية الأدوية: تعذّر تحميل حالة الحساسية\. اسأل المريض/, 'a failed allergy read is said on the paper');
  // three reads fail: named, never «مفيش», not printable, and one press brings them back
  t = await open({ allergy: { state: 'not_asked', text: 'x', text_file: 'x', items: [] }, fail: { listPatientVisits: {}, getPatientMedicalProfile: {}, listPrescriptions: {} } });
  assert.match(t.$('[data-file-failed]').textContent, /ما قدرناش نحمّل: التاريخ الصحي، الزيارات، الروشتات/);
  for (const [tile, k] of [['آخر زيارة', 'visits'], ['المتابعة الجاية', 'visits'], ['الزيارات', 'popup']]) assert([...t.w.document.querySelectorAll('[data-pf-tile="' + k + '"]')].some(b => b.textContent === tile + 'ما اتحمّلتش'), tile);
  assert.doesNotMatch(t.text(), /مفيش زيارات مسجّلة|مفيش تاريخ صحي|مفيش روشتات/);
  assert.equal(await t.print(), undefined, 'an incomplete file is not printed'); assert.match(t.st.toasts.pop()[0], /ما اتحمّلش/);
  t.st.fail = {}; t.$('[data-file-again]').click(); await sleep(150); assert.equal(t.$('[data-file-failed]'), null); assert.match(t.text(), /زيارة واحدة/);
  // a part the server closes to this account is no failure
  t = await open({ allergy: null, fail: { listPatientPsychologySessions: { code: '42501' } } }); assert.equal(t.$('[data-file-failed]'), null);
  console.log('PASS patient file: a failed read is named and never «مفيش», an incomplete file is not printed, the print carries the drug allergy');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
