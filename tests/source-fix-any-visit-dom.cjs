// ci:fast
// «صلّح تصحيح المصدر» (owner 2026-12-06; mig 20261206560000): assets/js/source-fix.js as the RECEPTION role (live data mocked).
// «أي زيارة» → title «تصحيح مصدر أي زيارة», asks for a search first, then lists a visit of ANY source with «المصدر دلوقتي»;
// «تصحيح المصدر» on it → the window shows the current source and the new wording (fees recalculated after approval);
// the request sends scope-free payload; ✕ closes; back to «مصدرها غير معروف». Made-up names only.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const tick = ms => new Promise(r => setTimeout(r, ms || 40));
(async () => {
  const dom = new JSDOM('<!doctype html><html><body><div class="rx-tl-head"><button type="button" class="btn" data-rx-action="book">حجز موعد</button></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://t.invalid/' });
  const w = dom.window, d = w.document, calls = [], toasts = [];
  w.SSMPDAuth = { currentAdmin: { id: 'u1', role: 'reception' } }; w.SSMPDRoles = { rolesOf: a => [a.role] }; w.SSMPDToast = { show: m => toasts.push(m) };
  const A = 'aaaaaaaa-0000-4000-8000-0000000000a9';
  w.SSMPDDb = { client: { rpc: (n, a) => {
    calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
    const p = a.p_payload || {};
    if (a.p_action === 'list' && p.scope === 'all' && !(p.q && p.q.length >= 2)) return Promise.resolve({ data: { scope: 'all', need_q: true, from: '2026-11-01', to: '2026-12-06', counts: { total: 0, suggested: 0, pending: 0 }, rows: [], can_request: true } });
    if (a.p_action === 'list' && p.scope === 'all') return Promise.resolve({ data: { scope: 'all', from: '2026-11-01', to: '2026-12-06', counts: { total: 1, suggested: 0, pending: 0 }, can_request: true,
      rows: [{ appointment_id: A, visit_no: 512, starts_at: '2026-12-06T09:00:00Z', patient: 'عزة تجربة', service: 'كشف الاستشاري', doctor: 'د. تجربة', amount: 600, source: 'walk_in', source_label: 'حضور مباشر', suggestion: null, pending: null, void_pending: false }] } });
    if (a.p_action === 'list') return Promise.resolve({ data: { from: '2026-11-01', to: '2026-12-06', counts: { total: 0, suggested: 0, pending: 0 }, rows: [], can_request: true } });
    return Promise.resolve({ data: { id: 'f1', status: 'pending' } });
  } } };
  w.eval(fs.readFileSync('assets/js/source-fix.js', 'utf8'));
  await tick();
  d.querySelector('[data-sf-open]').click(); await tick();
  const m = d.querySelector('[data-sf-modal]'); assert.ok(m);
  assert.equal(m.querySelector('#sf-title').textContent, 'زيارات مصدرها غير معروف');
  m.querySelector('[data-sf-scope="all"]').click(); await tick();
  assert.equal(m.querySelector('[data-sf-scope="all"]').getAttribute('aria-pressed'), 'true');
  assert.equal(m.querySelector('#sf-title').textContent, 'تصحيح مصدر أي زيارة');
  assert.ok(m.querySelector('[data-sf-need-q]'), 'asks for a search first');
  assert.equal(calls.at(-1)[1].p_payload.scope, 'all');
  const qi = m.querySelector('[data-sf-q]'); qi.value = 'عزة'; qi.dispatchEvent(new w.Event('input')); await tick(400);
  assert.deepEqual(calls.at(-1)[1].p_payload, { filter: 'all', q: 'عزة', scope: 'all' }, 'typed search with scope all');
  const row = m.querySelector('[data-sf-row="' + A + '"]'); assert.ok(row);
  assert.equal(row.querySelector('[data-sf-cur]').textContent, 'حضور مباشر', '«المصدر دلوقتي»');
  assert.match(m.textContent, /أتعاب الدكتور بتتحسب تاني على المصدر الجديد/);
  row.querySelector('[data-sf-fix]').click(); await tick();
  const rq = d.querySelector('[data-sf-req]'); assert.ok(rq);
  assert.match(rq.textContent, /المصدر دلوقتي: حضور مباشر/);
  assert.match(rq.textContent, /أتعاب الدكتور هتتحسب تاني على المصدر الجديد لما المدير المالي يعتمد/);
  rq.querySelector('[data-sf-src="vezeeta"]').click();
  rq.querySelector('textarea[name="reason"]').value = 'المريضة حجزت من فيزيتا';
  rq.querySelector('[data-sf-send]').click(); await tick(80);
  const req = calls.find(c => c[1].p_action === 'request'); assert.ok(req);
  assert.deepEqual([req[1].p_payload.appointment_id, req[1].p_payload.source], [A, 'vezeeta']);
  assert.equal(d.querySelector('[data-sf-req]'), null, 'request window closed after sending'); assert.match(toasts.join(' '), /اتبعت طلب التصحيح/);
  m.querySelector('[data-sf-scope="unknown"]').click(); await tick();
  assert.equal(m.querySelector('#sf-title').textContent, 'زيارات مصدرها غير معروف'); assert.equal(calls.at(-1)[1].p_payload.scope, 'unknown');
  m.querySelector('[data-sf-close]').click(); assert.equal(d.querySelector('[data-sf-modal]'), null, '✕ closes');
  console.log('PASS source fix any visit DOM (reception): «أي زيارة» → search first → any-source row with «المصدر دلوقتي» → request فيزيتا with the new fee wording; back to «غير معروف»; ✕.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
