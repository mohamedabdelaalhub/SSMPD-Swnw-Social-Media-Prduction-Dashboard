// ci:fast
// «فصل الأرقام المالية» PR3 (owner answer 3 → «ميزانية الـAI تبقى نسبة "استخدمت X%"، من غير المبلغ»): the REAL ai-clips.js in JSDOM
// fed with what ai_clip_overview sends a designer (money_hidden): the budget line is in percent, no «ج.م» anywhere, «ولّد لقطة»
// → confirm «هتستخدم حوالي X% من الحد الشهري» → «تأكيد التوليد» sends ai_clip_request (rule 9); when can_afford is false the button
// is disabled «الحد الشهري خلص».
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
async function run(canAfford) {
  const d = new JSDOM('<div id="slot"></div>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window, calls = [], errors = [];
  w.addEventListener('error', (e) => errors.push(e.message));
  const jobs = [{ id: 'j1', status: 'done', source: 'auto', created_at: new Date().toISOString(), drive_url: 'https://drive.google.com/file/d/ABC/view' }];
  w.SSMPDDb = {
    aiClipOverview: () => Promise.resolve({ settings: { enabled: true, auto_enqueue: true, default_model: 'veo-3.1-fast-generate-preview', clip_seconds: 8 },
      spent_pct: 8, clip_pct: 8.4, can_afford: canAfford, can_request: true, is_super: false, jobs, money_hidden: true }),
    aiClipRequest: (id, p) => { calls.push(['request', id, p]); return Promise.resolve('x'); }, aiClipCancel: () => Promise.resolve(), aiClipSaveSettings: () => Promise.resolve() };
  w.eval(fs.readFileSync('assets/js/content/ai-clips.js', 'utf8'));
  w.SSMPDAiClips.mount(w.document.getElementById('slot'), { id: 'c1', content_format: 'video' });
  const tick = () => new Promise((r) => setTimeout(r, 30)); await tick(); await tick();
  return { w, calls, errors, q: (s) => w.document.querySelector(s), tick };
}
(async () => {
  let { w, calls, errors, q, tick } = await run(true);
  const text = w.document.getElementById('slot').textContent;
  assert.match(q('[data-clip-pct]').textContent, /استخدمت 8% من الحد الشهري هذا الشهر · اللقطة الواحدة حوالي 8\.4% من الحد/);
  assert.ok(!/ج\.م|دولار|\$/.test(text), 'no money figure: ' + text);
  const ask = q('[data-ask]'); assert.equal(ask.textContent, 'ولّد لقطة'); assert.ok(!ask.disabled);
  ask.click(); await tick();
  assert.match(q('.ai-clips-confirm').textContent, /هتستخدم حوالي 8\.4% من الحد الشهري\./);
  q('[data-go]').click(); await tick(); await tick();
  assert.deepEqual(calls.map((c) => c[0] + ':' + c[1]), ['request:c1'], '«تأكيد التوليد» sends the request');
  assert.deepEqual(errors, []);
  ({ q, errors } = await run(false));
  assert.ok(q('[data-ask]').disabled && /الحد الشهري خلص/.test(q('[data-ask]').getAttribute('title')), 'limit reached → disabled');
  assert.deepEqual(errors, []);
  console.log('PASS money scope AI clips: designer sees percents of the monthly limit (no EGP / USD), «ولّد لقطة» → confirm in % → request sent; disabled when the limit is reached.');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
