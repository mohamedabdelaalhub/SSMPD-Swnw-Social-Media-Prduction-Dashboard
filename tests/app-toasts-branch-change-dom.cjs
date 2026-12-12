// ci:fast
// owner 2026-12-10 «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»: app-toasts.js reloads the (branch-scoped, 20261210470000) feed as soon as
// another branch is picked in the top bar — the Sono booking card disappears at once, it never waits for the 90 s refresh.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 40) => new Promise(r => setTimeout(r, ms));
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://t.invalid', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, d = w.document;
  let feed = { bookings: [{ id: 'b1', appointment_id: 'a1', source_label: 'واتساب', patient_name: 'مريض سونو', created_at: new Date().toISOString(), starts_at: new Date(Date.now() + 3600e3).toISOString() }], decisions: [] };
  const calls = [];
  w.SSMPDDb = { client: { rpc: n => { calls.push(n); return Promise.resolve({ data: n === 'app_toasts_feed' ? JSON.parse(JSON.stringify(feed)) : { ok: true } }); }, channel: () => ({ on() { return this; }, subscribe() { return this; } }) } };
  w.SSMPDAuth = { currentAdmin: { id: 'rec', role: 'reception' } };
  w.eval(fs.readFileSync(__dirname + '/../assets/js/app-toasts.js', 'utf8'));
  await tick(80);
  assert(/مريض سونو/.test(d.body.textContent), 'the Sono booking card is shown');
  const before = calls.filter(c => c === 'app_toasts_feed').length;
  feed = { bookings: [], decisions: [] };                       // Zamzam picked → the server returns no Sono notice
  w.dispatchEvent(new w.CustomEvent('ssmpd:branch-change', { detail: { branch: 'zamzam' } }));
  await tick(80);
  assert.equal(calls.filter(c => c === 'app_toasts_feed').length, before + 1, 'feed reloaded at once');
  assert(!/مريض سونو/.test(d.body.textContent), 'no Sono booking left on screen');
  console.log('app-toasts-branch-change-dom: OK');
  w.close(); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
