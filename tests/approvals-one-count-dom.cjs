// ci:fast
// Full screen check 2026-12-31: (1) the orange approvals bar stuck at top:0 over the page header, so the menu, back, search and bell could not be
// pressed after scrolling; (2) under a bar that says «طلبين مستنيين موافقتك» the home cards and «شغلي النهارده» said «مفيش حاجة مستنياك» and
// «كل حاجة تمام». jsdom, the real approvals-banner.js, finance-today.js, role-landing.js, personal-home.js and accounting-overview.js.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const read = f => fs.readFileSync(path.join(__dirname, '..', 'assets', f), 'utf8'), tick = ms => new Promise(r => setTimeout(r, ms || 30));
const css = read('css/approvals-banner.css'), bar = /\.apb-bar\{position:sticky;top:([^;]+);z-index:(\d+)/.exec(css);
assert(bar && /var\(--apb-top/.test(bar[1]), 'the bar sticks under the header, not at top:0');
const header = /\.topbar\{[^}]*z-index:\s*(\d+)/.exec(read('css/styles.css')); assert(+bar[2] < +header[1], 'header menus open above the bar');
(async () => {
  const dom = new JSDOM('<!doctype html><html><body><header class="topbar"><div><button id="notif-bell-btn"></button></div></header><div id="tabs-bar"></div><div id="notif-panel"></div><main><div id="acc"></div><div id="ov"></div><div id="home"></div></main></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window, d = w.document, errors = []; w.addEventListener('error', e => errors.push(e.message));
  Object.defineProperty(d.querySelector('.topbar'), 'offsetHeight', { value: 142 });
  let waiting = [], opened = 0; const item = id => ({ id, mine: false, at: new Date().toISOString() });
  w.SSMPDAuth = { currentAdmin: { id: 'fm-1', name: 'مدير مالي', role: 'financial_manager' } };
  w.SSMPDRoles = { canSeeTab: () => true, hasAnyRole: (a, l) => l.includes(a.role), rolesOf: a => [a.role], labelAll: () => 'مدير مالي' };
  w.SSMPDReviewInbox = { eligible: () => true, requests: () => waiting, actionable: x => !x.mine, itemHtml: x => '<article>' + x.id + '</article>', _state: { data: {}, open: {} } };
  const answers = { clinic_finance_overview: { can_review: true, needs: [], today: '2026-12-31' }, personal_home_inbox: { unread: 0, notices: [] }, operations_home_snapshot: { generated_at: '2026-12-31T10:00:00Z', tasks: null, content: null, supplies: [] } };
  w.SSMPDDb = { unsubscribe() {}, client: { channel: () => ({ on() { return this; }, subscribe() { return this; } }), rpc: n => Promise.resolve({ data: answers[n] === undefined ? null : answers[n], error: null }) } };
  for (const f of ['approvals-banner.js', 'finance/finance-today.js', 'finance/accounting-overview.js', 'role-landing.js', 'personal-home.js']) w.eval(read('js/' + f));
  w.SSMPDPersonalHome.render(d.getElementById('home')); await w.SSMPDFinanceToday.mountAccounting(d.getElementById('acc'), {}); await tick(120);
  const text = s => (d.querySelector(s) || { textContent: '' }).textContent;
  assert.match(text('.ph2-need'), /كل حاجة تمام/); assert.match(text('[data-rl-kind=finance]'), /مفيش حاجة مستنياك/, 'nothing waits → the calm words stay');
  // two requests arrive (a refund and a discount: the overview does not count them)
  waiting = [item('q1'), item('q2'), Object.assign(item('own'), { mine: true })]; w.SSMPDApprovalsBanner.tick();
  assert.equal(d.querySelector('.apb-n').textContent, '2'); assert.equal(d.querySelector('.apb-bar').style.getPropertyValue('--apb-top'), '142px', 'the real header height');
  assert(!/كل حاجة تمام/.test(text('.ph2-need')), 'home card'); assert.match(text('.ph2-need'), /طلبات مستنية موافقتك2/);
  assert(!/مفيش حاجة مستنياك/.test(text('[data-rl-kind=finance]')), '«شغلي النهارده» card'); assert.match(text('[data-rl-kind=finance]'), /2 حاجات مستنياك/);
  const task = [...d.querySelectorAll('#acc .ft-task')].find(x => /اعتمادات مستنياك/.test(x.textContent)); assert.equal(task.querySelector('.ft-badge').textContent, '2', 'accounting card');
  // every number opens the same window
  for (const b of [d.querySelector('.ph2-need [data-home-section="@approvals"]'), d.querySelector('[data-rl-apb]'), d.querySelector('[data-ft-approvals]')]) { assert(b); b.click(); assert.match(text('[data-apb-title]'), /\(2\)/); d.querySelector('[data-apb-close]').click(); assert(!d.querySelector('[data-apb-modal]')); opened++; }
  assert.equal(opened, 3);
  await w.SSMPDAccountingOverview.render(d.getElementById('ov'), { go() {}, onUnavailable() {}, onReady() {} }); await tick();
  assert(!/مفيش حاجة مستنياك/.test(text('#ov')), 'accounting overview «محتاج منك»'); d.querySelector('#ov [data-aco-go="@approvals"]').click(); assert(d.querySelector('[data-apb-modal]')); d.querySelector('[data-apb-close]').click();
  // decided → everything calm again
  waiting = []; w.SSMPDApprovalsBanner.tick(); assert(!d.querySelector('.apb-bar')); assert.match(text('.ph2-need'), /كل حاجة تمام/); assert.match(text('[data-rl-kind=finance]'), /مفيش حاجة مستنياك/);
  assert.deepEqual(errors, []); w.SSMPDApprovalsBanner.stop(); w.close();
  console.log('PASS approvals bar under the header; bar, home, «شغلي النهارده» and accounts show one number and open one window');
})().catch(e => { console.error(e); process.exit(1); });
