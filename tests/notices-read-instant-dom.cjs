// ci:fast
// Speed checklist item 10 (owner 2026-12-16, main chat: notifications only): «مقروء» shows at once. Covers assets/js/personal-home.js
// (bell panel: «تحديد المعروض كمقروء» and opening one notice) in jsdom with the real module, as an employee:
//   - the badge and the notice drop to read BEFORE the server answers personal_home_read;
//   - when the server confirms, the inbox is re-read as before;
//   - when saving fails, the same notices go back to unread, the badge comes back, and «تعذر حفظ حالة القراءة» shows.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict');
const flush = async () => { for (let i = 0; i < 30; i++) await Promise.resolve(); await new Promise(r => setTimeout(r, 5)); };

function boot() {
  const dom = new JSDOM('<button id="notif-bell-btn" hidden>🔔<span id="notif-badge" hidden></span></button><div id="notif-panel" hidden></div><main id="view-container"></main>',
    { url: 'https://x.test/', runScripts: 'outside-only' });
  const w = dom.window, calls = [], pending = [];
  const notices = () => [{ key: 'task:a', type: 'task', id: 'a', message: 'مهمة أولى', at: '2026-12-16T09:00:00Z', read: false },
    { key: 'task:b', type: 'task', id: 'b', message: 'مهمة تانية', at: '2026-12-16T09:05:00Z', read: false },
    { key: 'task:c', type: 'task', id: 'c', message: 'مهمة قديمة', at: '2026-12-15T09:00:00Z', read: true }];
  let server = { notices: notices(), unread: 2 };
  w.SSMPDToast = { show() {}, error() {} };
  w.SSMPDAuth = { currentAdmin: { id: 'e1', name: 'موظفة', role: 'reception', roles: ['reception'] } };
  w.SSMPDRoles = { hasRole: () => false, hasAnyRole: () => false, canSeeTab: () => false, label: r => r, labelAll: () => 'reception' };
  w.SSMPDDb = { unsubscribe() {}, client: {
    channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {},
    rpc(n, a) {
      calls.push(n);
      if (n === 'personal_home_inbox') return Promise.resolve({ data: JSON.parse(JSON.stringify(server)) });
      if (n === 'personal_home_read') return new Promise((ok) => pending.push({ keys: a.p_keys, ok: () => { server.notices.forEach(x => { if (a.p_keys.includes(x.key)) x.read = true; }); server.unread = server.notices.filter(x => !x.read).length; ok({ data: null }); }, fail: () => ok({ error: { message: 'انقطع الاتصال' } }) }));
      return Promise.resolve({ data: null });
    } } };
  w.eval(fs.readFileSync('assets/js/personal-home.js', 'utf8'));
  return { w, d: w.document, calls, pending, reset() { server = { notices: notices(), unread: 2 }; } };
}
const badge = d => d.getElementById('notif-badge');

(async () => {
  // «تحديد المعروض كمقروء»: instant, then confirmed
  {
    const { w, d, calls, pending } = boot();
    w.SSMPDPersonalHome.mountNotifications({ id: 'e1', name: 'موظفة', role: 'reception' }, {}); await flush();
    assert.equal(badge(d).textContent, '2', 'two unread at start'); assert.equal(badge(d).hidden, false);
    d.getElementById('notif-bell-btn').click(); await flush();
    const mark = d.querySelector('[data-home-mark-all]'); assert.ok(mark, '«تحديد المعروض كمقروء» in the bell panel');
    mark.click(); await Promise.resolve();
    assert.equal(pending.length, 1); assert.deepEqual([...pending[0].keys].sort(), ['task:a', 'task:b']);
    assert.equal(badge(d).hidden, true, 'the badge drops at once, before the server answers');
    const before = calls.filter(c => c === 'personal_home_inbox').length;
    pending[0].ok(); await flush();
    assert.equal(calls.filter(c => c === 'personal_home_inbox').length, before + 1, 'then the inbox is re-read as before');
    assert.equal(badge(d).hidden, true); assert.doesNotMatch(d.getElementById('notif-panel').textContent, /تعذر حفظ حالة القراءة/);
    w.close();
  }
  // «تحديد المعروض كمقروء»: saving fails → back to unread + the existing message
  {
    const { w, d, pending } = boot();
    w.SSMPDPersonalHome.mountNotifications({ id: 'e1', name: 'موظفة', role: 'reception' }, {}); await flush();
    d.getElementById('notif-bell-btn').click(); await flush();
    d.querySelector('[data-home-mark-all]').click(); await Promise.resolve();
    assert.equal(badge(d).hidden, true, 'dropped at once');
    pending[0].fail(); await flush();
    assert.equal(badge(d).hidden, false, 'the badge comes back'); assert.equal(badge(d).textContent, '2');
    if (d.getElementById('notif-panel').hidden) { d.getElementById('notif-bell-btn').click(); await Promise.resolve(); }
    assert.match(d.getElementById('notif-panel').textContent, /تعذر حفظ حالة القراءة/, 'the existing error message shows in the bell');
    w.close();
  }
  // opening ONE notice: that notice read at once; on failure it comes back
  {
    const { w, d, pending } = boot(); const went = [];
    w.SSMPDPersonalHome.mountNotifications({ id: 'e1', name: 'موظفة', role: 'reception' }, { go: (t, id) => went.push([t, id]) }); await flush();
    d.getElementById('notif-bell-btn').click(); await flush();
    const row = d.querySelector('[data-home-notice="task:a"]'); assert.ok(row, 'notice row in the panel');
    row.click(); await Promise.resolve();
    assert.equal(badge(d).textContent, '1', 'one less unread at once');
    pending[0].fail(); await flush();
    assert.equal(badge(d).textContent, '2', 'back to two when saving fails');
    w.close();
  }
  console.log('PASS notices «مقروء» instant: the badge drops before the server answers, the inbox is re-read after it confirms, and a failed save puts the notices back to unread with «تعذر حفظ حالة القراءة».');
})().catch(e => { console.error(e); process.exit(1); });
