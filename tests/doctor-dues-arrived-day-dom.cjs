// ci:fast
// «حساب الطبيب» — «وصل يوم … / اتنفذت يوم …» (owner 2026-12-19 «مشّيها بيوم الوصول زي الدفاتر», mig 20261219300000: arrived_day / done_day). jsdom with the REAL
// reception-doctor-payout.js; server mocked (tests/helpers/doctor-workday-mock.cjs, arrived: true). A case executed on another work day
// than the patient arrived (arrived_day ≠ done_day) shows both days under its shift line; a case with arrived_day = done_day (or without them) shows
// nothing new; work days / totals / grouping unchanged; latin digits; ✕ closes (rule 10). Reception and accountant.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict'), { webcrypto } = require('node:crypto');
const { install } = require('./helpers/doctor-workday-mock.cjs');
const tick = ms => new Promise(r => setTimeout(r, ms || 30));
async function boot(role, arrived) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { url: 'https://board.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, errors = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', e => errors.push(e.message)); w.confirm = () => true;
  w.eval(fs.readFileSync('assets/js/toast.js', 'utf8'));
  install(w, { role, arrived });
  w.SSMPDCaseDetails = { link: (attrs, text) => '<button type="button" class="rx-case-link" data-case-open ' + attrs + '>' + text + '</button>' };
  for (const f of ['select-search.js', 'reception/reception-doctor-payout.js']) w.eval(fs.readFileSync('assets/js/' + f, 'utf8'));
  w.SSMPDDoctorPayout.open('ws1', 'd1', '2026-12-05'); await tick(60);
  return { w, q: s => w.document.querySelector(s), qa: s => [...w.document.querySelectorAll(s)], errors };
}
(async () => {
  for (const role of ['reception', 'accountant']) {
    const plain = await boot(role, false), { q, qa, errors } = await boot(role, true);
    const rows = qa('.dp-details tbody tr:not(.dp-wd-row)');
    assert.equal(rows.length, 4, role);
    const lines = qa('.dp-details [data-dp-arr]');
    assert.equal(lines.length, 1, 'only the case executed on another day ' + role);
    assert.equal(lines[0].textContent, 'وصل يوم 5 ديسمبر / اتنفذت يوم 8 ديسمبر');
    assert(lines[0].closest('tr').textContent.includes('5108'), 'on RX-5108 ' + role);
    assert.equal(rows[1].querySelector('.dp-sh').textContent, 'وردية زينة — يوم الشغل 5 ديسمبر', 'shift line itself unchanged ' + role);
    assert.equal(plain.qa('[data-dp-arr]').length, 0, 'no arrived_day → nothing new ' + role);
    // nothing else on the screen changes: totals, summary, grouping
    assert.equal(q('.dp-details summary').textContent, plain.q('.dp-details summary').textContent);
    assert.equal(q('[data-dp-review]') && q('[data-dp-review]').textContent.replace(/وصل يوم 5 ديسمبر \/ اتنفذت يوم 8 ديسمبر/g, '').replace('8 ديسمبر 7:45 م', '5 ديسمبر 9:45 م'),   // RX-5108's own time is its execution time in this mock
                 plain.q('[data-dp-review]') && plain.q('[data-dp-review]').textContent);
    assert.deepEqual(qa('.dp-wd-row').map(r => r.textContent), plain.qa('.dp-wd-row').map(r => r.textContent));
    assert(!/[٠-٩۰-۹]/.test(q('[data-dp-modal]').textContent), 'latin digits ' + role);
    q('.dp-x').click(); assert.equal(q('[data-dp-modal]'), null, '✕ closes ' + role);
    assert.deepEqual(errors, [], role);
  }
  console.log('PASS doctor dues «وصل يوم / اتنفذت يوم» (jsdom, reception + accountant): line only when arrived_day ≠ done_day, shift line / totals / grouping unchanged, latin digits, ✕ closes.'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
