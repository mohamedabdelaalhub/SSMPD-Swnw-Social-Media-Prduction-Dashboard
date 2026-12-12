// ci:fast
// Patient file «زيارات الاستقبال» (owner 2026-12-04, old leads), jsdom with the real patient-reception-visits.js:
// the placeholder render-patients.js leaves in the visits section is filled from patient_reception_visits (one call per open file):
// «من الليدز · <agent>» only on lead bookings, «من غير تواصل خدمة العملاء» on the rest, English digits, status words, latest 5 +
// «عرض الكل» / «إظهار آخر 5 بس», empty note, and a refused / failed call hides the block quietly (no error for the user).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const ROOT = path.join(__dirname, '..');
const JS = fs.readFileSync(path.join(ROOT, 'assets/js/patients/patient-reception-visits.js'), 'utf8');
const RP = fs.readFileSync(path.join(ROOT, 'assets/js/patients/render-patients.js'), 'utf8');
assert.match(RP, /html \+= '<div data-rx-history="' \+ escapeHtml\(String\(patient\.id\)\) \+ '"><\/div>';/, 'render-patients.js leaves the placeholder in the visits section');
assert.ok(RP.indexOf('data-rx-history') > RP.indexOf('data-visit-section') && RP.indexOf('data-rx-history') < RP.indexOf('var psychologyIssueLabels'), 'inside the visits section');
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function run(reply) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><div class="section" data-visit-section></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, calls = [];
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push(JSON.parse(JSON.stringify([n, a]))); return typeof reply === 'function' ? reply() : Promise.resolve(reply); } } };
  w.eval(JS);
  w.document.querySelector('[data-visit-section]').innerHTML = '<div data-rx-history="p-900"></div>';
  await sleep(50);
  return { w, calls, host: w.document.querySelector('[data-rx-history]') };
}
const row = (i, lead, extra) => Object.assign({ appointment_id: 'a' + i, starts_at: '2026-11-' + String(20 - i).padStart(2, '0') + 'T08:30:00Z', status: 'completed', doctor: 'د. تجربة', service: 'كشف باطنة', visit_no: 100 + i, booking_source: 'walk_in', lead_sourced: lead, agent: lead ? 'سارة' : null }, extra || {});
(async () => {
  const rows = [row(1, true), row(2, false, { status: 'no_show', visit_no: null }), row(3, false), row(4, true, { status: 'booked' }), row(5, false), row(6, false), row(7, false)];
  const a = await run({ data: rows, error: null });
  assert.deepEqual(a.calls, [['patient_reception_visits', { p_patient: 'p-900' }]], 'one call with the patient id');
  const tags = [...a.host.querySelectorAll('[data-prv-src]')].map(t => t.textContent);
  assert.deepEqual(tags, ['من الليدز · سارة', 'من غير تواصل خدمة العملاء', 'من غير تواصل خدمة العملاء', 'من الليدز · سارة', 'من غير تواصل خدمة العملاء', 'من غير تواصل خدمة العملاء', 'من غير تواصل خدمة العملاء']);
  assert.match(a.host.querySelector('h3').textContent, /زيارات الاستقبال \(7 · 2 من الليدز\)/);
  const first = a.host.querySelector('[data-prv-row]').textContent;
  assert.match(first, /د\. تجربة · كشف باطنة/); assert.match(first, /اتعملت · زيارة 101/); assert.ok(!/[٠-٩]/.test(a.host.textContent), 'English digits only');
  assert.match(a.host.querySelectorAll('[data-prv-row]')[1].textContent, /لم يحضر/); assert.match(a.host.querySelectorAll('[data-prv-row]')[3].textContent, /محجوز/);
  const hidden = () => [...a.host.querySelectorAll('[data-prv-row]')].filter(li => li.hidden).length;
  assert.equal(hidden(), 2, 'latest 5 shown');
  const all = a.host.querySelector('[data-prv-all]'); assert.equal(all.textContent, 'عرض الكل (7)');
  all.click(); assert.equal(hidden(), 0); assert.equal(all.textContent, 'إظهار آخر 5 بس');
  all.click(); assert.equal(hidden(), 2);
  // a second scan does not call again
  a.w.SSMPDPatientReceptionVisits.scan(); await sleep(20); assert.equal(a.calls.length, 1);
  const e = await run({ data: [], error: null });
  assert.match(e.host.textContent, /مفيش حجوزات استقبال على الملف ده/);
  const refused = await run({ data: null, error: { code: '42501', message: 'غير مسموح' } });
  assert.equal(refused.host.hidden, true, 'refused → hidden quietly'); assert.equal(refused.host.textContent, '');
  const failed = await run(() => Promise.reject(new Error('network')));
  await sleep(20); assert.equal(failed.host.hidden, true, 'network error → hidden');
  console.log('PASS patient file «زيارات الاستقبال»: one call per file, «من الليدز · agent» only on lead bookings, «من غير تواصل خدمة العملاء» on the rest, status words, English digits, latest 5 + عرض الكل, empty note, refused / failed → hidden.');
})().catch(e => { console.error(e); process.exit(1); });
