// ci:fast
// A lab or radiology request written from «عيادتي اليوم» keeps its author. The REAL render-patients.js in jsdom, its own screen never rendered (as when the doctor
// opens only «عيادتي اليوم»): the forms are opened through clinicalForms, saved, and the author handed to the database layer is the signed-in account. Invented data.
const fs = require('node:fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const read = f => fs.readFileSync(f, 'utf8'), tick = () => new Promise(r => setTimeout(r, 20));
(async () => {
  const dom = new JSDOM('<body></body>', { runScripts: 'outside-only', url: 'https://example.test' }), w = dom.window, d = w.document, saved = [], errors = [];
  w.SSMPDToast = { show: (m, k) => { if (k === 'error') errors.push(m); } }; w.SSMPDAuth = { currentAdmin: { id: 'admin-1', active: true, role: 'sono_doctor', roles: ['sono_doctor'] } };
  w.SSMPDDb = new Proxy({ saveLabRequest: async (p, x, by) => { saved.push(['lab', p, by]); return {}; }, saveRadiologyRequest: async (p, x, by) => { saved.push(['radiology', p, by]); return {}; } }, { get: (o, k) => o[k] || (() => Promise.resolve([])) });
  w.eval(read('assets/js/roles.js')); w.eval(read('assets/js/patients/render-patients.js'));
  const F = w.SSMPDRenderPatients.clinicalForms, patient = { id: 'p1', full_name: 'مريض تجربة' };
  F.labRequest(patient, null, () => {}); await tick(); d.querySelector('[data-lr-item="CBC"]').checked = true; d.querySelector('#lr-save').click(); await tick();
  F.radiologyRequest(patient, null, () => {}); await tick(); d.querySelector('#rr-diagnosis').value = 'تشخيص تجريبي'; d.querySelector('#rr-save').click(); await tick();
  assert.deepEqual(errors, []); assert.deepEqual(saved, [['lab', 'p1', 'admin-1'], ['radiology', 'p1', 'admin-1']]);
  console.log('request-author-dom: ok'); process.exit(0);
})().catch(e => { console.error(e.message); process.exit(1); });
