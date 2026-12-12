// ci:fast
// «تحميل رسائل أقدم» in «المتابعة والتواصل» (owner 2026-12-10 «تحميل المزيد», mig 20261210970000) — DOM test with the real modules.
//   - no outbox_older (before the migration) or 0: the section is byte-identical to the base module (nothing added);
//   - outbox_older > 0: the button shows the count; pressing it (real click through data-rx-action → act) calls
//     clinic_reception_outbox_more with the workspace / period / offset, appends the rows to the same table, lowers the count, redraws;
//   - the second press asks for the next offset; at 0 left the button is gone; a server error alerts and re-enables the button;
//   - every other followup button / action still goes to the base module.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const w = new JSDOM('<body><div id="host"></div></body>', { runScripts: 'outside-only' }).window;
w.SSMPDReceptionModules = { sections: () => [], panel: () => '', act: () => false };
w.eval(fs.readFileSync('assets/js/reception/reception-controls.js', 'utf8'));
w.eval(fs.readFileSync('assets/js/reception/reception-services.js', 'utf8'));
const base = w.SSMPDReceptionModules;
w.eval(fs.readFileSync('assets/js/reception/reception-outbox-more.js', 'utf8'));
const M = w.SSMPDReceptionModules;
assert.notEqual(M, base, 'wrapped');
const calls = [], alerts = []; let fail = false;
w.alert = m => alerts.push(m);
w.SSMPDDb = { client: { rpc: (name, args) => { calls.push([name, args]); if (fail) return Promise.resolve({ error: { message: 'مش مسموح' } });
  const rows = args.p_offset === 0 ? [{ id: 'o9', kind: 'reminder', body: 'قديم', status: 'approved' }, { id: 'o1', kind: 'confirmation', body: 'مكرر', status: 'draft' }] : [{ id: 'o8', kind: 'cancellation', body: 'أقدم', status: 'cancelled' }];
  return Promise.resolve({ data: { rows, total: 3, remaining: args.p_offset === 0 ? 1 : 0 } }); } } };
const esc = s => String(s == null ? '' : s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const host = w.document.getElementById('host');
let redraws = 0, baseActs = [];
const mk = older => {
  const c = { esc, money: v => String(v), btn: (a, id, l) => '<button type="button" data-rx-action="' + a + '" data-id="' + (id || '') + '">' + esc(l) + '</button>', stamp: v => v, lookup: () => '—', load() {},
    host, workspace: 'ws1', from: '2026-12-10', to: '2026-12-10',
    data: { workspace: { mode: 'live' }, visits: [], patients: [], invoices: [], payments: [], tasks: [],
      outbox: [{ id: 'o1', kind: 'confirmation', body: 'مرحبا', status: 'draft' }, { id: 'o2', kind: 'reminder', body: 'تذكير', status: 'approved' }] } };
  if (older !== undefined) c.data.outbox_older = older;
  c.act = (a, id) => { if (a === 'rv-redraw') { redraws++; draw(c); return; } if (!M.act(a, id, c)) baseActs.push(a); };
  return c;
};
function draw(c) { host.innerHTML = M.panel('followup', c); host.querySelectorAll('[data-rx-action]').forEach(b => { b.onclick = () => c.act(b.getAttribute('data-rx-action'), b.getAttribute('data-id')); }); }
const J = x => JSON.parse(JSON.stringify(x));
const tick = () => new Promise(r => setTimeout(r, 0));
(async () => {
  // before the migration / nothing older: identical to the base module
  for (const o of [undefined, 0]) { const c = mk(o); assert.equal(M.panel('followup', c), base.panel('followup', c), 'unchanged when outbox_older=' + o); }
  // other sections untouched
  { const c = mk(5); assert.equal(M.panel('operations', c), base.panel('operations', c)); }
  // with older messages: the button, real click, rows appended
  const c = mk(3); draw(c);
  let btn = host.querySelector('[data-rx-action="outbox-more"]');
  assert.ok(btn, 'button shown'); assert.equal(btn.textContent, 'تحميل رسائل أقدم (3)');
  for (const b of ['مهمة متابعة', 'مسودة تواصل', 'تثبيت مصدر الحجز']) assert.ok(host.textContent.includes(b), 'base button kept: ' + b);
  btn.click(); await tick(); await tick();
  assert.deepEqual(J(calls[0]), ['clinic_reception_outbox_more', { p_workspace: 'ws1', p_from: '2026-12-10', p_to: '2026-12-10', p_offset: 0, p_limit: 200 }]);
  assert.deepEqual(J(c.data.outbox.map(x => x.id)), ['o1', 'o2', 'o9'], 'appended, no duplicate');
  assert.equal(c.data.outbox_older, 1); assert.equal(redraws, 1);
  assert.ok(host.textContent.includes('قديم'), 'older message shown in the same table');
  btn = host.querySelector('[data-rx-action="outbox-more"]'); assert.equal(btn.textContent, 'تحميل رسائل أقدم (1)');
  btn.click(); await tick(); await tick();
  assert.equal(calls[1][1].p_offset, 2, 'next page offset = rows already paged');
  assert.deepEqual(J(c.data.outbox.map(x => x.id)), ['o1', 'o2', 'o9', 'o8']);
  assert.equal(host.querySelector('[data-rx-action="outbox-more"]'), null, 'button gone when nothing is left');
  assert.ok(host.textContent.includes('أقدم'));
  // server error: alert + button usable again
  const c2 = mk(2); draw(c2); fail = true;
  const b2 = host.querySelector('[data-rx-action="outbox-more"]'); b2.click(); await tick(); await tick();
  assert.deepEqual(alerts, ['مش مسموح']); assert.equal(b2.disabled, false); assert.equal(c2.data.outbox.length, 2);
  // other actions still reach the base module
  fail = false; const c3 = mk(1); assert.equal(M.act('reload', '', c3), base.act('reload', '', c3));
  console.log('PASS «تحميل رسائل أقدم»: hidden without older messages (section byte-identical), real click pages + appends + redraws, error alerts, base actions kept.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
