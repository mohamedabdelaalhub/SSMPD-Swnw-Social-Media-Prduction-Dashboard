// ci:fast
// owner 2026-12-10 «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»: the bell's staff-KPI alerts are per branch on the server (20261210480000), so
// personal-home.js reloads the bell (personal_home_inbox) as soon as another branch is picked in the top bar — the Sono items go at once, it never
// waits for the hourly refresh. Before a sign-in (no owner) nothing is called.
const assert = require('node:assert/strict'), fs = require('node:fs'), vm = require('node:vm'), path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../assets/js/personal-home.js'), 'utf8');
const flush = async () => { for (let i = 0; i < 24; i++) await Promise.resolve(); };
(async () => {
  const winListeners = {}, calls = [];
  const panel = { hidden: true, dataset: {}, classList: { add() {} }, contains() { return false; }, querySelectorAll() { return []; }, querySelector() { return null; } };
  const bell = { hidden: true, contains() { return false; }, setAttribute() {} };
  const document = { hidden: false, documentElement: { lang: 'ar' }, getElementById(id) { return { 'notif-bell-btn': bell, 'notif-panel': panel, 'notif-badge': {} }[id] || null; },
    addEventListener() {}, removeEventListener() {} };
  let data = { notices: [{ key: 'kpi:1', type: 'kpi', id: '1', at: new Date().toISOString(), message: 'تنبيه موظف سونو', read: false }], unread: 1 };
  const window = { addEventListener(k, fn) { (winListeners[k] = winListeners[k] || []).push(fn); },
    SSMPDDb: { unsubscribe() {}, client: { channel() { return { on() { return this; }, subscribe() { return this; } }; },
      rpc(name) { calls.push(name); return Promise.resolve({ data: name === 'personal_home_inbox' ? data : null }); } } } };
  vm.runInNewContext(source, { window, document, console, localStorage: { getItem() { return null; }, setItem() {} }, setTimeout() { return 1; }, clearTimeout() {} });
  assert.equal((winListeners['ssmpd:branch-change'] || []).length, 1, 'listens to the top-bar branch picker');
  winListeners['ssmpd:branch-change'][0]({ detail: {} }); await flush();
  assert.equal(calls.filter(c => c === 'personal_home_inbox').length, 0, 'no owner yet → no call');
  window.SSMPDPersonalHome.mountNotifications({ id: 'owner' }, {}); await flush();
  const before = calls.filter(c => c === 'personal_home_inbox').length;
  assert.equal(before, 1, 'first load on mount');
  data = { notices: [], unread: 0 };                          // Zamzam picked → the server returns no Sono-staff kpi item
  winListeners['ssmpd:branch-change'][0]({ detail: { branch: 'zamzam' } }); await flush();
  assert.equal(calls.filter(c => c === 'personal_home_inbox').length, before + 1, 'bell reloaded at once on a branch change (not after an hour)');
  console.log('personal-home-branch-change: OK');
})().catch(e => { console.error(e); process.exit(1); });
