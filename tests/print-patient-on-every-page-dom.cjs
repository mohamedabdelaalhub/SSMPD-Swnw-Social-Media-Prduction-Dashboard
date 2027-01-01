// ci:fast
// Printed reports (2026-12-31): the patient's name and file number are in the repeated table head, so they are on EVERY sheet (before: once, at the top of
// the first one), and the repeated head / foot keep the letterhead's room on every sheet. A real PDF, page by page, needs a browser: checked by hand in the lab.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8'), src = read('assets/js/patients/render-patients.js');
const w = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', url: 'https://app.test/' }).window; let html = '';
w.open = () => ({ document: { open() { html = ''; }, write(x) { html += x; }, close() {}, images: [] }, focus() {}, print() {} });
w.SSMPDToast = { show() {} }; w.SSMPDDb = {}; w.SSMPDAuth = { currentAdmin: { id: 'a', role: 'super_admin' } }; w.eval(read('assets/js/roles.js')); w.eval(src);
const F = w.SSMPDRenderPatients.clinicalForms, P = { id: 'p1', full_name: 'مريض <تجريبي>', patient_code: 'P-1', age: 30 };
for (const [name, print] of [['lab', () => F.printLabRequest(P, { report_date: '2026-12-31', tests: ['CBC'], others_text: 'x' })], ['radiology', () => F.printRadiologyRequest(P, { report_date: '2026-12-31', items: [], others_text: 'x' })]]) {
  print(); const d = new JSDOM(html).window.document, head = d.querySelector('table[data-print-pages] > thead');
  assert(head, name); assert.equal(head.textContent.replace(/\s+/g, ' ').trim(), 'المريض: مريض <تجريبي> · رقم الملف: P-1', name); assert.match(head.querySelector('td').getAttribute('style'), /height:56mm/); assert.match(d.querySelector('table[data-print-pages] > tfoot td').getAttribute('style'), /height:58mm/);
}
const calls = src.match(/[^n] letterheadPageHtml\([^\n]*|\+ letterheadPageHtml\([^)]*\)/g).filter(x => /"(rtl|ltr)"/.test(x)); assert(calls.length >= 7); for (const c of calls) assert.match(c, /letterheadPageHtml\("(rtl|ltr)", body, patient\)/, 'every report says whose it is: ' + c);
for (const c of src.match(/finish\w+\(buildXrayImagesPagesHtml\([^)]*\)/g)) assert.match(c, /, patient\)$/, c);
for (const f of ['printPatientProfile', 'printPatientProfileTextOnly']) { const i = src.indexOf('  function ' + f + '('); assert.match(src.slice(i, src.indexOf('\n  }\n', i)), /printFooterHtml\(patient\)/, f); }
console.log('PASS printed reports: name and file number are in the head that repeats on every sheet');
