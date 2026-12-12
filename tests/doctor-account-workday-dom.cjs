// ci:fast
// «حساب الطبيب» by work day (owner 2026-12-07 «نفّذ شكل يوم الشغل», mockup PR #1262). jsdom with the REAL reception-doctor-payout.js,
// select-search.js and toast.js; server mocked as it answers after mig 20261207740000 (tests/helpers/doctor-workday-mock.cjs).
// RECEPTION: full date + time on every case and payout, the shift/work-day line, grouping by work day, the after-midnight warning,
// «يوم الشغل: النهارده / امبارح / من … لـ …» (each sends work_from / work_to), «اصرف حالات يوم فات» (pick a day, tick cases → the request
// keeps them; unticked ones go in «remove» with the filled reason), #1260 case-name link kept, ✕ closes; a long day list gets the
// type-to-search box (rule 12). ACCOUNTANT: the selector works (detail only — no request button for a role the server refuses).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict'), { webcrypto } = require('node:crypto');
const { install } = require('./helpers/doctor-workday-mock.cjs');
const tick = ms => new Promise(r => setTimeout(r, ms || 30));
const ARABIC_DIGITS = /[٠-٩۰-۹]/;
async function boot(role, manyDays) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { url: 'https://board.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, errors = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', e => errors.push(e.message)); w.confirm = () => true;
  w.eval(fs.readFileSync('assets/js/toast.js', 'utf8'));
  const mock = install(w, { role, manyDays });
  w.SSMPDCaseDetails = { link: (attrs, text) => '<button type="button" class="rx-case-link" data-case-open ' + attrs + '>' + text + '</button>' };
  for (const f of ['select-search.js', 'reception/reception-doctor-payout.js']) w.eval(fs.readFileSync('assets/js/' + f, 'utf8'));
  w.SSMPDDoctorPayout.open('ws1', 'd1', '2026-12-05'); await tick(60);
  return { w, q: s => w.document.querySelector(s), qa: s => [...w.document.querySelectorAll(s)], mock, errors };
}
(async () => {
  // ---------------- reception ----------------
  let { w, q, qa, mock, errors } = await boot('reception');
  const det = () => mock.calls.filter(c => c[1] === 'detail');
  assert.equal(q('[data-dp-modal] h2').textContent, 'حساب الطبيب — د. هالة سمير (تجريبي)');
  assert(q('[data-dp-wd]'), 'the «يوم الشغل» selector');
  const modeBtn = m => q('[data-dp-wd-mode="' + m + '"]');
  assert.equal(modeBtn('today').getAttribute('aria-pressed'), 'true'); assert.match(modeBtn('today').textContent, /^النهارده — السبت 5 ديسمبر$/);
  assert.match(modeBtn('yesterday').textContent, /^امبارح — الجمعة 4 ديسمبر$/); assert.equal(modeBtn('range').textContent, 'من … لـ …');
  assert.match(q('.dp-wd-cap').textContent, /يوم الشغل 5 ديسمبر|يوم الوردية/);
  // details: today's work day only, grouped, full date + time + shift line, after-midnight warning, case name link (#1260)
  assert.equal(q('.dp-details summary').textContent, 'التفاصيل (4 حالة)');
  const head = qa('.dp-details .dp-wd-row'); assert.equal(head.length, 1); assert.match(head[0].textContent, /^يوم الشغل السبت 5 ديسمبر وردية زينة$/);
  const rows = qa('.dp-details tbody tr:not(.dp-wd-row)'); assert.equal(rows.length, 4);
  assert.equal(rows[3].querySelector('.dp-wh').textContent, '6 ديسمبر 2:49 ص', 'full date + time');
  assert.equal(rows[3].querySelector('.dp-sh').textContent, 'وردية زينة — يوم الشغل 5 ديسمبر');
  assert.equal(rows[3].querySelector('[data-dp-mid]').textContent, 'الحالة دي اتعملت 2:49 ص — محسوبة على يوم 5 ديسمبر (وردية زينة)');
  assert.equal(rows[0].querySelector('[data-dp-mid]'), null, 'no warning before midnight');
  assert.equal(rows[0].querySelector('.dp-wh').textContent, '5 ديسمبر 6:20 م');
  assert(rows[0].querySelector('[data-case-open][data-case-invoice="i1"][data-case-no="5101"]'), 'case name still opens its details (#1260)');
  // totals kept
  assert.match(q('.dp-total strong').textContent, /2,230/); assert.match(q('.dp-facts').textContent, /محجوز لحد ما المرضى يدفعوا: 300 ج/); assert.match(q('.dp-facts').textContent, /اتصرف النهارده: 500 ج/);
  // payouts: full date + time + shift line; the 1:30 am one counts on 4 Dec
  const po = qa('.dp-list li'); assert.equal(po.length, 2);
  assert.equal(po[0].querySelector('.dp-wh').textContent, '5 ديسمبر 11:10 م'); assert.equal(po[0].querySelector('.dp-sh').textContent, 'وردية زينة — يوم الشغل 5 ديسمبر');
  assert.equal(po[1].querySelector('[data-dp-mid]').textContent, 'اتصرف 1:30 ص — محسوب على يوم 4 ديسمبر (وردية محمود)');
  // review: today's cases + «اصرف حالات يوم فات» (unticked: they stay for the next payout, the reason is filled)
  const rv = q('[data-dp-review]'); assert.equal(rv.querySelectorAll('.dp-rv-row').length, 4); assert.match(rv.querySelector('.dp-rv-head').textContent, /يوم الشغل السبت 5 ديسمبر/);
  assert.equal(rv.querySelector('.dp-rv-row[data-dp-case="i4"] [data-dp-mid]').textContent, 'الحالة دي اتعملت 2:49 ص — محسوبة على يوم 5 ديسمبر (وردية زينة)');
  const past = q('[data-dp-past]'); assert(past, '«اصرف حالات يوم فات»'); assert.match(past.querySelector('summary').textContent, /^اصرف حالات يوم فات \(2 حالة في 1 يوم\)$/);
  const pick = past.querySelector('[data-dp-past-day]'); assert.equal(pick.options.length, 1); assert.match(pick.options[0].textContent, /^الجمعة 4 ديسمبر — وردية محمود \(2 حالة لسه ما اتصرفتش\)$/);
  assert.equal(past.querySelectorAll('[data-dp-past-case].is-off').length, 2, 'past cases start unticked');
  assert.match(past.querySelector('[data-dp-past-case][data-dp-case="p2"] [data-dp-mid]').textContent, /^الحالة دي اتعملت 1:10 ص — محسوبة على يوم 4 ديسمبر \(وردية محمود\)$/);
  const amt = rv.querySelector('[data-dp-amount]'), why = rv.querySelector('[data-dp-reason]'), req = q('[data-dp-request]');
  assert.equal(+amt.value, 1680, 'the amount = the cases of this work day'); assert.match(rv.querySelector('[data-dp-kept]').textContent, /1,680/); assert.match(req.textContent, /اطلب صرف 1,680 ج/);
  assert.match(why.value, /^صرف يوم الشغل 5 ديسمبر — حالات الأيام التانية للصرف الجاي$/, 'reason filled for the cases left for later');
  // tick one past case → added to the request
  const tickBox = past.querySelector('[data-dp-past-case][data-dp-case="p1"] [data-dp-tick]'); tickBox.checked = true; tickBox.onchange();
  assert.equal(+amt.value, 1930); assert.match(req.textContent, /اطلب صرف 1,930 ج/);
  req.click(); await tick(60);
  const r1 = mock.calls.find(c => c[1] === 'request'); assert(r1, 'request sent');
  assert.deepEqual(r1[2].remove, ['p2'], 'only the unticked past case stays'); assert.equal(r1[2].gross, undefined, 'full amount of the kept cases'); assert.match(r1[2].note, /صرف يوم الشغل 5 ديسمبر/);
  assert.match(w.document.querySelector('.toast').textContent, /اتطلب الصرف/);
  await tick(60); assert.match(q('.dp-total small').textContent, /معلّق/);
  q('.dp-x').click(); assert.equal(q('[data-dp-modal]'), null, '✕ closes');

  // selector: امبارح / من … لـ … → detail with work_from / work_to
  ({ w, q, qa, mock, errors } = await boot('reception'));
  modeBtn('yesterday').click(); await tick(60);
  assert.deepEqual([det().at(-1)[2].work_from, det().at(-1)[2].work_to], ['2026-12-04', '2026-12-04']);
  assert.equal(q('[data-dp-wd-mode="yesterday"]').getAttribute('aria-pressed'), 'true');
  assert.equal(q('.dp-details summary').textContent, 'التفاصيل (2 حالة)'); assert.match(q('.dp-details .dp-wd-row').textContent, /يوم الشغل الجمعة 4 ديسمبر/);
  assert.match(q('[data-dp-past] summary').textContent, /4 حالة في 1 يوم/, 'the other days now hold 5 Dec');
  q('[data-dp-wd-from]').value = '2026-12-04'; q('[data-dp-wd-to]').value = '2026-12-05'; q('[data-dp-wd-to]').onchange(); await tick(60);
  assert.deepEqual([det().at(-1)[2].work_from, det().at(-1)[2].work_to], ['2026-12-04', '2026-12-05']);
  assert.equal(q('[data-dp-wd-mode="range"]').getAttribute('aria-pressed'), 'true'); assert.equal(q('.dp-details summary').textContent, 'التفاصيل (6 حالة)');
  assert.equal(qa('.dp-details .dp-wd-row').length, 2, 'two work-day groups, newest first'); assert.match(qa('.dp-details .dp-wd-row')[0].textContent, /5 ديسمبر/);
  assert.equal(q('[data-dp-past]'), null, 'no other days left'); assert.equal(q('[data-dp-reason]').value, '', 'no reason needed');
  modeBtn('range').click(); await tick(60); assert.deepEqual([det().at(-1)[2].work_from, det().at(-1)[2].work_to], ['2026-12-04', '2026-12-05'], '«من … لـ …» keeps the dates');
  modeBtn('today').click(); await tick(60); assert.deepEqual([det().at(-1)[2].work_from, det().at(-1)[2].work_to], ['2026-12-05', '2026-12-05']);
  // a hand-removed case of the day: the filled reason is cleared — the employee writes their own
  q('.dp-rv-row[data-dp-case="i2"] [data-dp-drop]').click(); assert.equal(q('[data-dp-reason]').value, '');
  q('[data-dp-request]').click(); await tick(40); assert(!mock.calls.some(c => c[1] === 'request'), 'no reason → nothing sent');
  q('.dp-x').click();

  // many past days: the day list gets the type-to-search box (rule 12)
  ({ w, q, qa, mock, errors } = await boot('reception', true));
  const sel = q('[data-dp-past-day]'); assert.equal(sel.options.length, 11); await tick(60);
  const box = sel.parentNode.querySelector('[data-ss-q]') || w.document.querySelector('[data-dp-past] [data-ss-q]'); assert(box, 'type-to-search on the work-day list');
  box.value = '22 نوفمبر'; box.dispatchEvent(new w.Event('input')); await tick(20);
  const left = [...sel.options].filter(o => o.value); assert.equal(left.length, 1); assert.equal(left[0].value, '2026-11-22');
  sel.value = '2026-11-22'; sel.dispatchEvent(new w.Event('change')); await tick(20);
  assert.equal(q('[data-dp-past-group="2026-11-22"]').hidden, false); assert.equal(q('[data-dp-past-group="2026-12-04"]').hidden, true, 'one day at a time');
  q('.dp-x').click();

  // ---------------- accountant ----------------
  ({ w, q, qa, mock, errors } = await boot('accountant'));
  assert(q('[data-dp-wd]'), 'accountant sees the selector');
  q('[data-dp-wd-mode="yesterday"]').click(); await tick(60);
  assert.deepEqual([det().at(-1)[2].work_from, det().at(-1)[2].work_to], ['2026-12-04', '2026-12-04']);
  assert.equal(q('.dp-details summary').textContent, 'التفاصيل (2 حالة)');
  q('.dp-x').click(); assert.equal(q('[data-dp-modal]'), null);

  // latin digits everywhere this screen writes
  ({ w, q } = await boot('reception'));
  assert(!ARABIC_DIGITS.test(q('[data-dp-modal]').textContent), 'digits 0-9 only');
  assert.deepEqual(errors, []);
  console.log('PASS doctor account by work day (jsdom, reception + accountant): full date + time, shift/work-day line, grouping, after-midnight warning, «يوم الشغل» selector (today / yesterday / range → work_from/work_to), «اصرف حالات يوم فات» (tick → request keeps it, unticked → remove with the filled reason), case-name link, type-to-search on many days, ✕, latin digits.'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
