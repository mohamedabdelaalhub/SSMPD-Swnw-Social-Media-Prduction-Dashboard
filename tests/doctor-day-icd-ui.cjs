// ci:fast
// «عيادتي اليوم» — ICD-11 on the doctor's diagnosis + «الروشتة» (owner 2026-12-21, relayed by the main chat). As a real sono_doctor:
// the sheet's «التشخيص» uses the shared ICD-11 picker (assets/js/icd11-picker.js, real file, small fixture list), typing shows
// suggestions in فصحى, picking one shows «✓ مربوط بالكود», «حفظ الملاحظات» sends the code + WHO release to doctor_day('note_save'),
// «تغيير» unlinks, an emptied diagnosis drops the code, a saved code comes back as the chip, a past coded visit shows its code,
// «💊 الروشتة» opens the existing archive prescription form for this patient ABOVE the sheet, «إنهاء الكشف» saves the code first, ✕ closes.
// The archive forms keep their own (unchanged) picker wording.
const assert = require('node:assert/strict'), fs = require('fs'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
const A1 = 'a0000000-0000-4000-8000-000000000001', P1 = 'p0000000-0000-4000-8000-000000000001';
const COLLOQ = /النهارده|دلوقتي|معايا|مستني|لسه|مفيش|اتحصّل|اتعمل|اتفحص|ماوصلوش|خلصوا|بيحمّل|هيت|بيت|كلّم|زي ما|قايمة|قفل/;
const LIST = { day: '2026-12-21', linked: true, doctor: 'د. تجربة',
  rows: [{ appointment_id: A1, time: '10:30', patient: 'تجربة', file_no: 'P-1', service: 'كشف باطنة', state: 'in_visit', paid: true, triage: 'recorded' }],
  totals: { booked: 0, waiting: 0, in_visit: 1, done: 0, no_show: 0 } };
const ICD = { items: [['BA00', 'ارتفاع ضغط الدم الأساسي', 'Essential hypertension'], ['8D86.0', 'صداع التوتر', 'Tension-type headache'],
  ['5A11', 'داء السكري من النوع الثاني', 'Type 2 diabetes mellitus']] };

async function mount(note) {
  const calls = [];
  const dom = new JSDOM('<body><div id="v"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://t.test/' });
  const w = dom.window;
  const PATIENT = { appointment_id: A1, archive_patient_id: P1, patient: 'تجربة', full_name: 'تجربة واحد', file_no: 'P-1', triage: null,
    allergies: null, chronic: [], note: note || null,
    visits: [{ day: '2026-12-02', service: 'متابعة', doctor: 'د. تجربة', diagnosis: 'صداع التوتر', diagnosis_icd_code: '8D86.0' },
             { day: '2026-11-02', service: 'متابعة', doctor: 'د. تجربة', diagnosis: 'نص حر' }] };
  w.SSMPDDb = { client: { rpc: (n, a) => {
    calls.push([n, a]);
    if (n === 'doctor_day' && a.p_action === 'list') return Promise.resolve({ data: LIST });
    if (n === 'doctor_day' && a.p_action === 'patient') return Promise.resolve({ data: PATIENT });
    return Promise.resolve({ data: { ok: true } });
  } } };
  w.SSMPDAuth = { currentAdmin: { id: 'd1', role: 'sono_doctor', active: true } };
  w.SSMPDToast = { show: (m, k) => calls.push(['toast', m, k]) };
  w.SSMPDRenderPatients = { clinicalForms: {
    prescription: (p, e, cb) => { calls.push(['rxForm', p, e]); cb(); },
    labRequest: (p, e, cb) => { calls.push(['labForm', p]); cb(); }, radiologyRequest: (p, e, cb) => { calls.push(['radForm', p]); cb(); } } };
  w.eval(fs.readFileSync('assets/js/icd11-picker.js', 'utf8'));
  w.SSMPDIcd11.setData(ICD);
  w.eval(fs.readFileSync('assets/js/management/doctor-day.js', 'utf8'));
  const host = w.document.getElementById('v');
  w.SSMPDDoctorDay.render(host, { onBack: () => calls.push(['back']) }); await tick();
  host.querySelector(`[data-dd-card="${A1}"]`).click(); await tick();
  const sh = w.document.querySelector(`[data-dd-sheet="${A1}"]`);
  assert.ok(sh && sh.querySelector('[data-dd-diag]'), 'sheet opens with the diagnosis field');
  return { w, doc: w.document, sh, calls };
}
const notes = calls => calls.filter(c => c[0] === 'doctor_day' && c[1].p_action === 'note_save').map(c => JSON.parse(JSON.stringify(c[1].p_payload)));
async function type(w, input, text) { input.focus(); input.value = text; input.dispatchEvent(new w.Event('input', { bubbles: true })); await tick(200); }

(async () => {
  // 1. pick a code → chip → save sends code + release
  { const { w, doc, sh, calls } = await mount();
    const diag = sh.querySelector('[data-dd-diag]');
    assert.equal(diag.getAttribute('data-icd11'), '1', 'the diagnosis uses the shared ICD-11 picker');
    assert.ok(diag.closest('.icd-wrap'), 'picker wrapper around the field');
    await type(w, diag, 'ضغط');
    const sug = sh.querySelector('.icd-sug');
    assert.equal(sug.hidden, false, 'suggestions open while typing');
    assert.match(sug.textContent, /BA00/);
    assert.match(sug.textContent, /كما هو، بدون كود/, 'free-text option in فصحى');
    assert.doesNotMatch(sug.textContent, COLLOQ, 'picker wording on this screen is فصحى');
    sug.querySelector('[data-icd-i="0"]').click(); await tick();
    assert.equal(diag.value, 'ارتفاع ضغط الدم الأساسي', 'the Arabic title fills the field');
    const chip = sh.querySelector('.icd-chip');
    assert.equal(chip.hidden, false); assert.match(chip.textContent, /✓ مربوط بالكود/); assert.match(chip.textContent, /BA00/);
    sh.querySelector('[data-dd-note]').value = 'صداع';
    sh.querySelector('[data-dd-save]').click(); await tick();
    assert.deepEqual(notes(calls).pop(), { appointment_id: A1, note: 'صداع', diagnosis: 'ارتفاع ضغط الدم الأساسي', diagnosis_icd_code: 'BA00', diagnosis_icd_release: '2026-01' });
    assert.ok(calls.some(c => c[0] === 'toast' && c[1] === 'تم حفظ الملاحظات'));
    // «تغيير» unlinks → save without a code
    chip.querySelector('[data-icd-change]').click(); await tick();
    assert.equal(chip.hidden, true, '«تغيير» removes the link');
    sh.querySelector('[data-dd-save]').click(); await tick();
    assert.equal(notes(calls).pop().diagnosis_icd_code, null, 'unlinked → no code sent');
    // past visits show their code; a visit without one shows text only
    const visits = sh.querySelector('.dd-box ul').textContent;
    assert.match(visits, /صداع التوتر 8D86\.0/); assert.match(visits, /نص حر/);
    assert.equal(sh.querySelectorAll('.dd-icd').length, 1, 'one coded past visit');
    // «الروشتة» → the existing archive form for this patient
    const rx = sh.querySelector('[data-dd-rx]');
    assert.ok(rx, '«الروشتة» button shown'); assert.equal(rx.textContent.trim(), '💊 الروشتة');
    rx.click(); await tick();
    const f = calls.find(c => c[0] === 'rxForm');
    assert.ok(f, 'opens SSMPDRenderPatients.clinicalForms.prescription');
    assert.equal(f[1].id, P1, 'for the archive patient of this visit'); assert.equal(f[1].full_name, 'تجربة واحد'); assert.equal(f[2], null, 'a new prescription');
    assert.ok(calls.some(c => c[0] === 'toast' && c[1] === 'تم حفظ الروشتة'));
    sh.querySelector('[data-dd-lab]').click(); sh.querySelector('[data-dd-rad]').click(); await tick();
    assert.ok(calls.some(c => c[0] === 'labForm') && calls.some(c => c[0] === 'radForm'), 'lab / radiology still open');
    assert.doesNotMatch(sh.querySelector('.dd-sheet').textContent, COLLOQ, 'sheet stays فصحى');
    // the archive forms open ABOVE the sheet (they were hidden behind it), and Esc closes the form, not the sheet
    assert.ok(doc.body.classList.contains('dd-open'), 'body marked while the sheet is open');
    const bd = doc.createElement('div'); bd.className = 'modal-backdrop'; doc.body.appendChild(bd);
    assert.ok(+w.getComputedStyle(bd).zIndex > +w.getComputedStyle(sh).zIndex, 'form backdrop stacks above the sheet');
    doc.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); await tick();
    assert.ok(doc.querySelector('[data-dd-sheet]'), 'Esc with a form open keeps the sheet');
    bd.remove();
    sh.querySelector('[data-dd-close]').click(); await tick();
    assert.equal(doc.querySelector('[data-dd-sheet]'), null, '✕ closes the sheet');
    assert.ok(!doc.body.classList.contains('dd-open'), 'mark removed on close'); }

  // 2. a saved code comes back as the chip; emptied diagnosis drops it; «إنهاء الكشف» saves the code first
  { const { w, doc, sh, calls } = await mount({ note: 'ن', diagnosis: 'ارتفاع ضغط الدم الأساسي', diagnosis_icd_code: 'BA00', diagnosis_icd_release: '2026-01' });
    await tick(50);
    const chip = sh.querySelector('.icd-chip');
    assert.equal(chip.hidden, false, 'saved code shown as linked'); assert.match(chip.textContent, /BA00/);
    sh.querySelector('[data-dd-finish]').click(); await tick();
    doc.querySelector('[data-dd-confirm] [data-dd-yes]') ? doc.querySelector('[data-dd-confirm] [data-dd-yes]').click()
      : [...doc.querySelectorAll('[data-dd-confirm] button')].find(b => /إنهاء الكشف/.test(b.textContent)).click();
    await tick(60);
    const n = notes(calls).pop();
    assert.equal(n.diagnosis_icd_code, 'BA00', 'finish saves the code with the note'); assert.equal(n.diagnosis_icd_release, '2026-01');
    assert.ok(calls.some(c => c[0] === 'doctor_day' && c[1].p_action === 'done'), 'then «done»');
  }
  { const { sh, calls } = await mount({ note: '', diagnosis: 'ارتفاع ضغط الدم الأساسي', diagnosis_icd_code: 'BA00', diagnosis_icd_release: '2026-01' });
    sh.querySelector('[data-dd-diag]').value = ''; sh.querySelector('[data-dd-note]').value = 'ملاحظة';
    sh.querySelector('[data-dd-save]').click(); await tick();
    const n = notes(calls).pop();
    assert.equal(n.diagnosis_icd_code, null, 'emptied diagnosis → the code is dropped'); assert.equal(n.diagnosis_icd_release, null); }

  // 3. the archive forms keep their own picker wording (default texts unchanged)
  { const dom = new JSDOM('<body><input id="x"></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
    const w = dom.window; w.eval(fs.readFileSync('assets/js/icd11-picker.js', 'utf8')); w.SSMPDIcd11.setData(ICD);
    const inp = w.document.getElementById('x'); w.SSMPDIcd11.attach(inp, {});
    await type(w, inp, 'ضغط');
    assert.match(w.document.querySelector('.icd-sug').textContent, /زي ما هو، من غير كود/, 'archive wording unchanged'); }
  console.log('doctor-day-icd-ui: ok');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
