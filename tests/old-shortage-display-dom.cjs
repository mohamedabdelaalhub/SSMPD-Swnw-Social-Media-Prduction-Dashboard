// ci:fast
// «صلّح عرض العجز القديم» (owner 2026-12-06, mig 20261206630000): «الخزن والورديات» (reception) and «للمراجعة النهاردة» show the shift's OWN
// difference («فرق الوردية دي») with the colour on it, and the carried rest of the register total on its own line with the open case's day.
// Manar's case: the shift handed its 350 to a colleague, counted 0 vs expected 2,640 → total −2,640, own 0 → «مظبوطة» + «عجز قديم مرحّل: 2,640 (حالة 2026-11-29 مفتوحة)».
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require(require.resolve('jsdom', { paths: [process.env.SSMPD_TEST_MODULES || process.cwd()] }));
const tick = (ms = 20) => new Promise(r => setTimeout(r, ms));
(async () => {
  // ---------------------------------------------------------------- reception «الخزن والورديات»
  const dom = new JSDOM('<main id="host"></main>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document, calls = [];
  w.SSMPDDb = { client: { rpc: (fn, a) => { calls.push([fn, a]); return Promise.resolve({ data: { m1: { own: 0, case_day: '2026-11-29' }, z1: { own: -100, case_day: '2026-11-28' }, x1: { own: null } } }); } } };
  w.eval(fs.readFileSync('assets/js/reception/reception-shifts-view.js', 'utf8'));
  const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const b = (a, id, t) => '<button type="button" data-rx-action="' + a + '" data-id="' + esc(id) + '">' + esc(t) + '</button>', m = v => Number(v || 0).toFixed(2);
  const c = { lookup: () => 'خزينة منار', stamp: s => s, esc };
  const shifts = [{ id: 'm1', register_id: 'r1', status: 'submitted', counted: 0, difference: -2640 }, { id: 'z1', register_id: 'r1', status: 'submitted', counted: 100, difference: 450 },
    { id: 'x1', register_id: 'r1', status: 'reviewed', counted: 10, difference: -5 }, { id: 'o1', register_id: 'r1', status: 'open' }];
  const host = d.getElementById('host'); host.innerHTML = w.SSMPDReceptionShiftsView.panel({ c, d: { shifts, can_manage: true }, b, e: esc, m });
  assert(host.querySelector('[data-rsv-diff="m1"] .rsv-diff.n'), 'before the read: the old total, red');
  w.SSMPDReceptionShiftsView.decorate({ host }); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(calls[0])), ['clinic_finance_own_differences', { p_ids: ['m1', 'z1', 'x1'] }], 'one read for the non-open shifts');
  const m1 = host.querySelector('[data-rsv-diff="m1"]');
  assert.match(m1.textContent, /فرق الوردية دي: 0\s*— مظبوطة/); assert(m1.querySelector('.rsv-diff.z') && !m1.querySelector('.rsv-diff.n'), 'colour follows the own difference');
  assert.equal(m1.querySelector('[data-rsv-carried]').textContent, 'عجز قديم مرحّل: 2,640 (حالة 2026-11-29 مفتوحة)');
  const z1 = host.querySelector('[data-rsv-diff="z1"]');
  assert.match(z1.textContent, /فرق الوردية دي: -100\s*— عجز/); assert.equal(z1.querySelector('[data-rsv-carried]').textContent, 'زيادة قديمة مرحّلة: 550 (حالة 2026-11-28 مفتوحة)');
  const x1 = host.querySelector('[data-rsv-diff="x1"]'); assert.match(x1.textContent, /^الفرق:/, 'own null (not a collection drawer) → unchanged'); assert(!x1.querySelector('[data-rsv-carried]'));
  w.SSMPDReceptionShiftsView.decorate({ host }); await tick(); assert.equal(calls.length, 1, 'already read rows are not read again');
  assert(!/[٠-٩]/.test(host.textContent), 'English digits');
  // ---------------------------------------------------------------- «للمراجعة النهاردة»: the source uses the own difference everywhere
  const src = fs.readFileSync('assets/js/today/today-review-inbox.js', 'utf8');
  assert.match(src, /rpc\('clinic_review_inbox'\)\.then\(owns\)/, 'the inbox reads own differences after the inbox');
  assert.match(src, /function shiftFlag\(it\) \{ return ownDiff\(it\) !== 0/, 'flag on the own difference');
  assert.match(src, /var k = key\(it\), diff = ownDiff\(it\)/, 'row colour on the own difference');
  assert.match(src, /'عجز قديم مرحّل '/); assert.match(src, /ownDiff\(x\) !== 0 \|\| old\(x\.closed_at \|\| x\.at\)/, 'urgency count on the own difference');
  console.log('old shortage display DOM: all checks passed');
})().catch(e => { console.error(e); process.exit(1); });
