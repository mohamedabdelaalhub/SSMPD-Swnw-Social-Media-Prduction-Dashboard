// ci:fast
// «مرضى محتاجين رد» around midnight Cairo: a booking of 23:45 answered «جه» at 00:05 opens its visit on the new day, while the screen opens the
// booking on the old one. «حصّل» must open the same collect window on both sides of midnight. The whole of shift-replies-live-ui.cjs (the real
// screens and server functions, role reception, live workspace) runs again on a fixed clock that keeps ticking; PGlite's now() follows it.
const { execFileSync } = require('child_process'), path = require('path'), assert = require('assert');
// before midnight · just after it (the booking is yesterday's) · later, when the last booking is of the new day · summer time
for (const at of ['2027-01-01T21:40:00Z', '2027-01-01T22:05:00Z', '2027-01-01T22:35:00Z', '2026-07-15T21:05:00Z']) {
  let out = ''; try { out = execFileSync(process.execPath, ['-r', path.join(__dirname, 'helpers/fake-now.cjs'), path.join(__dirname, 'shift-replies-live-ui.cjs')],
    { env: { ...process.env, FAKE_NOW: at }, encoding: 'utf8', stdio: 'pipe', timeout: 60000 }); } catch (e) { console.error('at ' + at + '\n' + e.stdout + e.stderr); process.exit(1); }
  assert.match(out, /^PASS/m, at);
}
console.log('PASS shift-replies-midnight-ui: «حصّل» opens before and after midnight Cairo');
