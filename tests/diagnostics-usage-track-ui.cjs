// ci:fast
// Owner 2026-12-20 «تشخيص النظام اوكي مفيش مشكلة»: a failed background usage-tracking call (ui_usage_track) is a side request,
// never a fault — it must not change the diagnostics level/count or the ☰ dot, but stays listed as «طلب جانبي … ليس عطلًا».
const assert = require('node:assert/strict'), fs = require('fs'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const MON = fs.readFileSync('assets/js/system-error-monitor.js', 'utf8'), LAUNCH = fs.readFileSync('assets/js/system-diagnostics-launcher.js', 'utf8');
function page(seed) {
  const dom = new JSDOM('<!doctype html><body><div id="app-root"><button id="dashboard-help-toggle">?</button><span data-system-diagnostics-admin-status></span></div></body>', { url: 'https://t.test/', runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window; w.SSMPDAuth = { currentAdmin: { id: 'a', role: 'super_admin' } };
  if (seed) w.localStorage.setItem('swnw_system_errors_v1', JSON.stringify(seed));
  return w;
}
(async () => {
  // 1) side call: recorded, listed, but health stays green
  let w = page(); w.eval(MON);
  const M = w.SWNWErrorMonitor;
  M.record('network', 'TypeError: Failed to fetch', { endpoint: 'https://api.swnwclinics.com/rest/v1/rpc/ui_usage_track' });
  assert.deepEqual(JSON.parse(JSON.stringify(M.getStatus())), { level: 'green', count: 0 }, 'usage-track failure keeps health green');
  const e = M.getRecent()[0];
  assert(e, 'entry is still listed');
  assert.equal(e.transient, true); assert.equal(e.side, true);
  assert.match(e.title, /طلب جانبي \(تسجيل الاستخدام\) — ليس عطلًا/);
  assert.equal(M.getActive().length, 0, 'not active');
  // launcher paints green (no dot) with the real monitor
  w.eval(LAUNCH); await new Promise(r => setTimeout(r, 120));
  const badge = w.document.querySelector('[data-system-diagnostics-admin-status]');
  assert(!/تنبيه/.test(badge.textContent), 'badge shows no alert: ' + badge.textContent);
  // 2) a real failure still counts
  M.record('js', 'TypeError: Cannot read properties of undefined (reading "id")', {});
  assert.notEqual(M.getStatus().level, 'green', 'a real failure still raises the level');
  // 3) launcher fallback (monitor not loaded) ignores legacy non-transient usage-track entries
  w = page([{ id: 'x', ts: new Date().toISOString(), severity: 'red', title: 't', endpoint: '/rest/v1/rpc/ui_usage_track', transient: false, resolved: false }]);
  w.eval(LAUNCH); await new Promise(r => setTimeout(r, 120));
  const b2 = w.document.querySelector('[data-system-diagnostics-admin-status]');
  assert(!/تنبيه/.test(b2.textContent), 'fallback ignores legacy usage-track entry: ' + b2.textContent);
  console.log('diagnostics-usage-track-ui OK');
})().catch(err => { console.error(err); process.exit(1); });
