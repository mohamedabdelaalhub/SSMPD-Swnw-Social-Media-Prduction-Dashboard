// ci:fast
// «canceling statement due to statement timeout» (owner 2026-12-10, after 20261210970000): the reception screen asked the server for the
// full snapshot again on every action / event, so clicks in a row piled snapshots on the server at the same time. Now one at a time:
//   - 5 load() requests while one snapshot is running → exactly ONE more snapshot after it (2 in total, not 6);
//   - the overtaken (first) result is never drawn; the follow-up's fresh data is; a lone request behaves as before (no follow-up);
//   - a failed snapshot still shows the error box with «إعادة المحاولة», and that real button loads again.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict'), { webcrypto } = require('crypto');
(async () => {
  const d = new JSDOM('<main id="root"></main>', { url: 'https://r.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = d.window, errors = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.addEventListener('error', e => errors.push(e.message));
  w.SSMPDAuth = { currentAdmin: { id: 'me', role: 'reception' } }; w.SSMPDRoles = { canSeeTab: () => true };
  const snap = tag => ({ workspace: { id: 'w', mode: 'live', name: tag }, can_manage: false, patients: [{ id: 'pt', file_no: '1', name: 'مريض ' + tag }], services: [], providers: [],
    availability: [], appointments: [], visits: [], orders: [], packages: [], catalog_unavailable: [], consultation_scopes: {}, provider_service_scopes: {} });
  const calls = []; let fail = false;
  w.SSMPDDb = { receptionWorkspaces: async () => [{ id: 'w' }], receptionBootstrap: async () => 'w', receptionCommand: async () => ({}),
    receptionSnapshot: (ws, f, t) => new Promise((res, rej) => { const n = calls.length + 1; calls.push({ ws, f, t, res: () => res(snap('v' + n)), rej }); }) };
  w.eval(fs.readFileSync('assets/js/reception/reception-workspace.js', 'utf8'));
  const q = s => w.document.querySelector(s), sleep = ms => new Promise(r => setTimeout(r, ms));
  const R = w.SSMPDReception;
  R.render(q('#root')); await sleep(10);
  assert.equal(calls.length, 1, 'first open: one snapshot');
  calls[0].res(); await sleep(20);
  const sk = q('[data-guide-skip]'); if (sk) sk.click();
  const ps = q('[data-rx-section="patients"]'); assert.ok(ps, 'patients section'); ps.click(); await sleep(10);
  assert.ok(q('#root').textContent.includes('مريض v1'), 'patients list shows the drawn snapshot: ' + q('#root').textContent.slice(0, 200));
  const host = q('#root');
  // the screen's own trigger: an approval decided elsewhere → load() (same path as every action's load())
  const ev = () => w.document.dispatchEvent(new w.CustomEvent('swnw:approval-decided', { detail: { from: 'finance' } }));
  const drawn = () => host.textContent;
  // a burst of 5 while one is running → 1 running + exactly ONE follow-up
  ev(); await sleep(5);
  const s1 = calls.length; assert.equal(s1, 2, 'one snapshot started');
  ev(); ev(); ev(); ev(); await sleep(5);
  assert.equal(calls.length, s1, 'no new snapshot while one is running');
  calls[s1 - 1].res(); await sleep(20);
  assert.equal(calls.length, s1 + 1, 'exactly one follow-up snapshot for the 4 extra requests');
  assert.ok(!drawn().includes('مريض v' + s1), 'the stale (overtaken) result is not drawn');
  calls[s1].res(); await sleep(20);
  assert.equal(calls.length, s1 + 1, 'nothing more after the follow-up');
  assert.ok(drawn().includes('مريض v' + (s1 + 1)), 'the fresh data is drawn');
  // a single request (no overlap) behaves as before: one snapshot, drawn
  ev(); await sleep(5); const s2 = calls.length; assert.equal(s2, s1 + 2);
  calls[s2 - 1].res(); await sleep(20);
  assert.equal(calls.length, s2, 'no follow-up when nothing was asked meanwhile');
  assert.ok(drawn().includes('مريض v' + s2));
  // failure → error box + «إعادة المحاولة» → loads again (real click)
  ev(); await sleep(5); const f0 = calls.length; calls[f0 - 1].rej(new Error('canceling statement due to statement timeout')); await sleep(20);
  // since 2026-12-23: plain Arabic, and the last data stays on screen (was: the English error in place of the screen)
  assert.ok(host.textContent.includes('السيستم بطيء والتحديث ما تمّش'), 'error shown'); assert.ok(!host.textContent.includes('canceling statement'), 'no English');
  assert.ok(drawn().includes('مريض v' + s2), 'the last data stays');
  const retry = [...host.querySelectorAll('[data-rx-stale-retry]')].find(b => b.textContent.includes('إعادة المحاولة'));
  assert.ok(retry, '«إعادة المحاولة» button'); retry.click(); await sleep(5);
  assert.equal(calls.length, f0 + 1, 'retry loads again'); calls[f0].res(); await sleep(20);
  assert.ok(!host.querySelector('[data-rx-stale]') && !host.textContent.includes('canceling statement'), 'error gone after a good load');
  assert.deepEqual(errors, []);
  console.log('PASS reception load coalescing: one snapshot at a time, one follow-up for a burst, overtaken result not drawn, lone load unchanged, «إعادة المحاولة» works.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
