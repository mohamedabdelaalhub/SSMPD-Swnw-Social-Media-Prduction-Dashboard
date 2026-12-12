// ci:fast
// «اقفل الموافقات على المالي» (owner 2026-11-29, mig 20261129240000) — rule 9: a button the server refuses for a role is not shown.
// «التعاقدات والتصحيحات» (reception-controls.js) and «طلبات مستنية موافقة» (today-review-inbox.js): on money kinds, «مراجعة مستقلة» /
// «اعتماد» / «رفض» show only for super_admin / general_manager / financial_manager; a reception user with the workspace 'review'
// capability (can_review) and the accountant see «للمدير المالي أو الإدارة» instead; stock kinds (waste) keep the button. Sample data only.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = ms => new Promise(r => setTimeout(r, ms || 30));
const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
function controls(role) {
  const dom = new JSDOM('<main id="h"></main>', { runScripts: 'outside-only' }), w = dom.window;
  w.SSMPDAuth = { currentAdmin: { id: 'u', role } }; w.SSMPDRoles = { rolesOf: a => [a.role] };
  w.eval(fs.readFileSync('assets/js/reception/reception-controls.js', 'utf8'));
  const reqs = [{ id: 'q-refund', kind: 'refund', status: 'pending', amount: 50, reason: 'x', creator_name: 'منار' },
    { id: 'q-void', kind: 'service_void', status: 'pending', amount: 600, reason: 'x', creator_name: 'منار' },
    { id: 'q-fix', kind: 'receipt_amount_fix', status: 'pending', amount: 240, reason: 'x', creator_name: 'منار' },
    { id: 'q-waste', kind: 'waste', status: 'pending', amount: 10, reason: 'x', creator_name: 'منار' }];
  const c = { data: { requests: reqs, can_review: true, can_manage: false, entities: [], entity_contracts: [], claims: [], transfers: [], counts: [], tasks: [], outbox: [] }, esc, money: n => String(n) + ' ج.م',
    btn: (a, id, l) => '<button data-rx-action="' + a + '" data-id="' + id + '">' + l + '</button>', stamp: v => String(v || ''), lookup: () => '' };
  let html = ''; try { html = w.SSMPDReceptionControls.panel('controls', c) || ''; } catch (e) { throw new Error('panel failed: ' + e.message); }
  w.document.querySelector('#h').innerHTML = html; return w.document;
}
async function inbox(role) {
  const dom = new JSDOM('<!doctype html><html><body><section><div data-journey-root><div class="journey-top"><h2>تشغيل اليوم</h2></div></div></section></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window;
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role } }; w.SSMPDRoles = { rolesOf: a => [a.role] }; w.SSMPDToast = { show() {}, error() {} };
  const data = { visible: true, can_review: true, treasury: null, shifts: [], open_shifts: [], handovers: [], counts: { total: 2 },
    requests: [{ source: 'rx_request', id: 'q1', kind: 'refund', amount: 50, by: 'منار', mine: false, workspace_id: 'w' }, { source: 'rx_request', id: 'q2', kind: 'waste', amount: 10, by: 'منار', mine: false, workspace_id: 'w' }] };
  w.SSMPDDb = { client: { rpc: async n => n === 'clinic_review_inbox' ? { data, error: null } : { data: 'ok', error: null } } };
  w.eval(fs.readFileSync('assets/js/today/today-review-inbox.js', 'utf8')); await tick(80); return w.document;
}
(async () => {
  // «التعاقدات والتصحيحات» — reception with workspace review (can_review): money kinds → no button
  let d = controls('reception');
  for (const id of ['q-refund', 'q-void', 'q-fix']) assert.ok(!d.querySelector('[data-rx-action="request_review"][data-id="' + id + '"]'), 'reception: no «مراجعة مستقلة» on ' + id);
  assert.ok(d.querySelectorAll('[data-rx-finance-only]').length === 3, 'reception sees «للمدير المالي أو الإدارة» ×3');
  assert.ok(d.querySelector('[data-rx-action="request_review"][data-id="q-waste"]'), 'stock kind keeps the button');
  for (const role of ['financial_manager', 'general_manager', 'super_admin']) {
    d = controls(role); for (const id of ['q-refund', 'q-void', 'q-fix']) assert.ok(d.querySelector('[data-rx-action="request_review"][data-id="' + id + '"]'), role + ': «مراجعة مستقلة» on ' + id);
  }
  d = controls('accountant'); assert.ok(!d.querySelector('[data-rx-action="request_review"][data-id="q-refund"]'), 'accountant: no button on money kinds');
  // «طلبات مستنية موافقة» — accountant (inbox role, not a finance reviewer) vs financial manager
  d = await inbox('accountant');
  assert.ok(!d.querySelector('[data-tri-key="rx_request:q1"][data-tri-do]'), 'accountant: no اعتماد/رفض on refund');
  assert.ok(d.querySelector('[data-tri-item="rx_request:q1"] [data-tri-finance-only]'), 'accountant sees «للمدير المالي أو الإدارة بس»');
  assert.ok(d.querySelector('[data-tri-key="rx_request:q2"][data-tri-do="approve"]'), 'stock kind keeps اعتماد');
  d = await inbox('financial_manager');
  assert.ok(d.querySelector('[data-tri-key="rx_request:q1"][data-tri-do="approve"]') && d.querySelector('[data-tri-key="rx_request:q1"][data-tri-do="reject"]'), 'FM: اعتماد + رفض on refund');
  console.log('PASS finance-only buttons: reception (workspace review) / accountant see «للمدير المالي أو الإدارة» on refund / service_void / receipt_amount_fix; FM / GM / super admin keep «مراجعة مستقلة» and «اعتماد / رفض»; waste unchanged.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
