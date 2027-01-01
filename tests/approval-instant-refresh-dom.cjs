// ci:fast
// 2026-11-29 — financial manager (via the owner): «في الاعتماد لازم اعتمد واعمل ريفريش، مش بيعتمد على طول».
// Real role financial_manager, live workspace, no page reload anywhere. Checks:
//  1) «طلبات مستنية موافقة» (today-review-inbox.js): an inbox read that STARTED before «اعتماد» and lands after it must NOT bring the
//     approved item back (the bug: it cleared the «decided» list) — and the inbox reads again right after it.
//  2) a decision in the inbox tells the page: the reception screen below it (cards, «التعاقدات والتصحيحات») re-reads at once.
//  3) a decision in «التعاقدات والتصحيحات» (reception-workspace modal → request_review) shows «اتسجل القرار ✓», re-reads that screen
//     AND the inbox drops the item without waiting for the 60-second poll.
//  4) «طلبات صرف من الدرج» (drawer-requests.js): «وافق» → toast + its list re-reads + the inbox re-reads.
// Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs'), { webcrypto } = require('crypto');
const read = f => fs.readFileSync(path.join(__dirname, '..', 'assets', 'js', f), 'utf8');
const WS = '11111111-1111-4111-8111-111111111111';
const tick = ms => new Promise(r => setTimeout(r, ms || 15));
async function until(fn, msg) { for (let i = 0; i < 300; i++) { if (fn()) return; await tick(10); } throw new Error('timeout: ' + msg); }
const req = (id, extra) => Object.assign({ source: 'rx_request', id, kind: 'refund', amount: 240, reason: 'المبلغ اتكتب غلط', by: 'منار', at: new Date().toISOString(), mine: false, visit_no: 49, patient: 'مريضة تجريبية', workspace_id: WS }, extra || {});
const inbox = list => ({ visible: true, can_review: true, treasury: null, shifts: [], open_shifts: [], handovers: [], requests: list, counts: { total: list.length } });

(async () => {
  const dom = new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><main id="root"></main></body></html>', { url: 'https://dash.test/', runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, d = w.document, toasts = [], events = [], calls = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto });
  w.SSMPDAuth = { currentAdmin: { id: 'fm1', role: 'financial_manager' } };
  w.SSMPDRoles = { rolesOf: a => [a.role], canSeeTab: () => true };
  w.SSMPDToast = { show: (m, k) => toasts.push(m), error: m => toasts.push(m) };
  d.addEventListener('swnw:approval-decided', e => events.push(e.detail));

  // ---- fake live server (financial_manager): pending requests q1, q2; drawer request dr1 at the final step
  const pending = new Set(['q1', 'q2']), drawer = { id: 'dr1', kind: 'advance', subject: 'EMP-7', subject_name: 'موظفة تجريبية', amount: 300, reason: 'سلفة', status: 'first_ok', by: 'منار', at: '2030-01-01T09:00:00Z' };
  let inboxGate = null, inboxReads = 0, snapshots = 0;
  const inboxNow = () => inbox([...pending].map(id => req(id)));
  w.SSMPDDb = {
    client: { rpc: async (n, a) => {
      calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
      if (n === 'clinic_review_inbox') { inboxReads++; const snap = inboxNow(); if (inboxGate) await inboxGate; return { data: snap, error: null }; }   // snapshot taken when the read STARTS
      if (n === 'clinic_reception_command' && a.p_action === 'request_review') { pending.delete(a.p_payload.id); return { data: { ok: true }, error: null }; }
      if (n === 'clinic_finance_drawer_request') {
        if (a.p_action === 'review') { drawer.status = 'approved'; return { data: drawer, error: null }; }
        if (a.p_action === 'status') return { data: { shift_id: null, cash: 0, can_request: false, can_first: false, can_final: true, can_supplier: true, employees: [], suppliers: [], mine: [], inbox: drawer.status === 'first_ok' ? [Object.assign({ step: 'final', mine: false, employee_advance: 0 }, drawer)] : [] }, error: null };
        if (a.p_action === 'list') return { data: { items: [drawer] }, error: null };
      }
      return { data: null, error: null };
    } },
    receptionWorkspaces: async () => [{ id: WS }],
    receptionBootstrap: async () => WS,
    receptionSnapshot: async () => { snapshots++; return { workspace: { id: WS, mode: 'live' }, patients: [], services: [], providers: [], visits: [], orders: [], packages: [], appointments: [], availability: [], catalog_unavailable: [], can_manage: false, requests: [...pending].map(id => ({ id, kind: 'refund', status: 'pending', amount: 240 })) }; },
    receptionCommand: async (ws, action, payload, token) => { const r = await w.SSMPDDb.client.rpc('clinic_reception_command', { p_workspace: ws, p_action: action, p_payload: payload, p_token: token }); return r.data; },
  };
  // the «التعاقدات والتصحيحات» table, reduced to its request rows + the real modal → command path (reception-controls.js form())
  w.SSMPDReceptionModules = {
    sections: () => [['controls', 'التعاقدات والتصحيحات', 'طلبات التصحيح']],
    panel: (s, c) => s === 'controls' ? '<table data-test-requests>' + (c.data.requests || []).map(x => '<tr data-test-req="' + x.id + '"><td>' + x.kind + '</td><td><button type="button" data-rx-action="request_review" data-id="' + x.id + '">مراجعة مستقلة</button></td></tr>').join('') + '</table>' : '',
    act: (a, id, c) => { if (a !== 'request_review') return false; c.modal('قرار المراجعة المالية', c.select('approve', 'القرار', [['true', 'اعتماد'], ['false', 'رفض']]) + c.field('note', 'سبب القرار ونتيجة المراجعة'), function (v, k) { return c.command(a, Object.assign({}, v, { id: id }), k); }); return true; },
  };
  try { w.localStorage.setItem('swnw-reception-guide-v2:fm1:live', 'done'); } catch (_) {}

  w.eval(read('reception/reception-workspace.js'));
  w.eval(read('today/today-review-inbox.js'));
  w.eval(read('finance/drawer-requests.js'));
  const q = s => d.querySelector(s);
  w.SSMPDReception.render(q('#root'));
  await until(() => q('[data-rx-section="controls"]'), 'reception screen');
  // the «تشغيل اليوم» top with the inbox host, on the same page as the reception screen
  const jr = d.createElement('div'); jr.setAttribute('data-journey-root', ''); jr.innerHTML = '<div class="journey-top"><h2>تشغيل اليوم</h2></div><div data-review-inbox-host></div>'; q('#root').before(jr);
  await until(() => q('[data-tri-item="rx_request:q1"]'), 'inbox shows q1');

  // ---- 1) stale read in flight while «اعتماد» is pressed
  let open; inboxGate = new Promise(r => { open = r; });
  d.dispatchEvent(new w.Event('visibilitychange'));                       // a refresh starts (snapshot still has q1)
  await until(() => inboxReads >= 2, 'refresh in flight');
  q('[data-tri-key="rx_request:q1"][data-tri-do="approve"]').click();
  const f = q('.tri-modal form'); assert.ok(q('.tri-modal'), 'decision window opened'); f.elements.note.value = 'راجعت الإيصال';
  f.dispatchEvent(new w.Event('submit', { cancelable: true }));
  await until(() => !pending.has('q1'), 'request_review reached the server');
  await until(() => !q('[data-tri-item="rx_request:q1"]'), 'approved item leaves the list at once');
  assert.ok(toasts.some(t => /اتعتمد ✓/.test(t)), 'success message: ' + toasts.join(' | '));
  const readsBefore = inboxReads; inboxGate = null; open();               // the OLD read lands now, still carrying q1
  await tick(60);
  assert.ok(!q('[data-tri-item="rx_request:q1"]'), 'the stale read did NOT bring the approved item back');
  await until(() => inboxReads > readsBefore, 'inbox read again after the stale read');
  await tick(40);
  assert.ok(!q('[data-tri-item="rx_request:q1"]'), 'still gone after the fresh read');

  // ---- 2) the inbox decision re-read the reception screen (cards + corrections table)
  assert.ok(events.some(e => e.from === 'inbox'), 'inbox announced the decision');
  await until(() => !q('[data-test-req="q1"]') && q('[data-rx-section="controls"]'), 'corrections table refreshed without reload');

  // ---- 3) decision from «التعاقدات والتصحيحات» → toast + inbox drops q2 at once
  q('[data-rx-section="controls"]').click();
  await until(() => q('[data-test-req="q2"] [data-rx-action="request_review"]'), 'q2 row');
  assert.ok(q('[data-tri-item="rx_request:q2"]'), 'q2 still waiting in the inbox');
  const snapsBefore = snapshots, readsBefore2 = inboxReads;
  q('[data-test-req="q2"] [data-rx-action="request_review"]').click();
  const m = q('.rx-modal'); assert.ok(m && m.querySelector('.modal-close'), 'decision window with ✕');
  m.querySelector('[name=approve]').value = 'true'; m.querySelector('[name=note]').value = 'راجعت المستند';
  m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true }));
  await until(() => !pending.has('q2'), 'request_review q2 reached the server');
  await until(() => toasts.includes('اتسجل القرار ✓'), 'success message on the corrections table');
  await until(() => snapshots > snapsBefore && !q('[data-test-req="q2"]'), 'corrections table re-read');
  await until(() => inboxReads > readsBefore2 && !q('[data-tri-item="rx_request:q2"]'), 'inbox dropped q2 without reload / without the 60s poll');
  assert.ok(events.some(e => e.from === 'reception' && e.source === 'request_review'));

  // ---- 4) «طلبات صرف من الدرج»: «وافق» → its list re-reads + the inbox re-reads
  const box = d.createElement('div'); box.setAttribute('data-drawer-requests', ''); d.body.appendChild(box);
  w.SSMPDDrawerRequests.load(box);
  await until(() => box.querySelector('[data-rdr-ok="dr1"]'), 'drawer request waits for the financial manager');
  const readsBefore3 = inboxReads;
  box.querySelector('[data-rdr-ok="dr1"]').click();
  await until(() => drawer.status === 'approved', 'review reached the server');
  await until(() => !box.querySelector('[data-rdr-ok="dr1"]'), 'approved drawer request left «مستني موافقتك» without reload');
  assert.ok(toasts.some(t => /تمت الموافقة/.test(t)), 'success message on the drawer list');
  await until(() => inboxReads > readsBefore3, 'inbox re-read after the drawer decision');
  assert.ok(events.some(e => e.from === 'drawer-requests'));

  assert.ok(!/[٠-٩]/.test(d.body.textContent), 'English digits only');
  console.log('approval-instant-refresh-dom: ok (financial_manager, live, no reload — inbox race, inbox→screen, corrections→inbox, drawer→inbox)');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
