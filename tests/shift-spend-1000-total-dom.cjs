// ci:fast
// Owner 2026-12-24 (mig 20261224130000): 1000 for the WHOLE shift without approval. jsdom, reception cashier, the REAL card + spend window of the
// shift expenses and the REAL source rule of the drawer float; the server answers as after the migration.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict');
const tick = ms => new Promise(r => setTimeout(r, ms || 10));
(async () => {
  const boot = async st => {
    const dom = new JSDOM('<!doctype html><body><div id="host"><div class="rx-actions"></div></div></body>', { runScripts: 'outside-only' }), w = dom.window, d = w.document, calls = [], toasts = []; let save;
    w.SSMPDToast = { show: m => toasts.push(m) };
    w.SSMPDDb = { client: { rpc: async (n, a) => { calls.push(a); return { data: a.p_action === 'status' ? st : { id: 'q', amount: a.p.amount, pending: a.p.amount > st.free_left } }; },
      auth: { getUser: async () => ({ data: { user: { id: 'u' } } }) }, storage: { from: () => ({ upload: async p => ({ data: { path: p } }) }) } } };
    w.eval(fs.readFileSync('assets/js/reception/reception-shift-expenses.js', 'utf8'));
    const ctx = { host: d.getElementById('host'), data: { workspace: { mode: 'live' } }, field: (n, t, ty, v, x) => '<label>' + t + '<input name="' + n + '" type="' + (ty || 'text') + '" ' + (x || '') + '></label>',
      modal: (t, body, fn, after) => { const r = d.createElement('div'); r.className = 'rx-modal'; r.innerHTML = '<form>' + body + '</form>'; d.body.appendChild(r); save = async v => { const o = await fn(v, 'tok'); after(o); }; return r; } };
    w.SSMPDShiftExpenses.decorate(ctx, 'operations'); await tick();
    d.querySelector('[data-rse-spend]').click(); return { d, calls, toasts, save: v => save(v), m: d.querySelector('.rx-modal') };
  };
  const items = [{ key: 'cleaning', label: 'مناديل' }, { key: 'charity', label: 'فلوس لله', no_receipt: true }];
  const base = { open: true, open_limits: false, shift_id: 's', register: 'خزينة', allowance: 1000, max: 1000, spent: 700, free_left: 300, cash: 5000, approval_threshold: 1000, pending_total: 0, items, expenses: [] };
  let t = await boot(base);
  assert.match(t.d.querySelector('[data-rse] .rse-k').textContent, /باقي300/); assert.match(t.m.querySelector('[data-rse-approval]').textContent, /من غير اعتماد: 300/); assert(!/حد المصروف الواحد/.test(t.m.textContent));
  const f = t.m.querySelector('form'), over = t.m.querySelector('[data-rse-over]'), set = v => { f.elements.amount.value = v; f.dispatchEvent(new t.d.defaultView.Event('input', { bubbles: true })); };
  set('300'); assert.equal(over.hidden, true); set('301'); assert.equal(over.hidden, false, 'the total of the shift, not one spend');
  const photo = { name: 'r.jpg', size: 9, type: 'image/jpeg' };
  await t.save({ item: 'cleaning', amount: '301', reason: 'مناديل', receipt: photo }); assert.match(t.toasts.pop(), /اتبعت للاعتماد/); assert.equal(t.calls.filter(c => c.p_action === 'spend').length, 1, 'sent, not refused');
  await t.save({ item: 'cleaning', amount: '300', reason: 'مناديل', receipt: photo }); assert.match(t.toasts.pop(), /اتصرف 300/);
  await assert.rejects(() => t.save({ item: 'cleaning', amount: '5001', reason: 'مناديل', receipt: photo }), /أكبر من نقدية الوردية/);
  await assert.rejects(() => t.save({ item: 'cleaning', amount: '5', reason: 'مناديل' }), /صوّر الإيصال/);
  await assert.rejects(() => t.save({ item: 'charity', amount: '5', reason: 'لله' }), /اكتب السبب/); await t.save({ item: 'charity', amount: '5', reason: 'صدقة لعامل' }); assert.equal(t.calls.filter(c => c.p_action === 'spend').pop().p.receipt_path, '');
  // nothing left: the button still works (a request), and an older server keeps the old window
  t = await boot({ ...base, free_left: 0, spent: 1000 }); assert(t.m); assert.equal(t.d.querySelector('[data-rse-spend]').disabled, false);
  t = await boot({ ...base, free_left: undefined }); assert.match(t.m.textContent, /حد المصروف الواحد/);
  // the drawer float shares the same 1000
  const w = new JSDOM('<body></body>', { runScripts: 'outside-only' }).window; w.eval(fs.readFileSync('assets/js/reception/reception-drawer-float.js', 'utf8'));
  const src = (amt, sh, bal) => w.SSMPDDrawerFloat.source({ balance: bal == null ? 900 : bal, float: { max: 1000 }, shift: { shift_id: 's', allowance: 1000, max: 1000, spent: 0, approval_threshold: 1000, free_left: 400, cash: 100, ...sh } }, amt);
  assert.equal(src(100).k, 'shift'); assert.equal(src(400).k, 'float'); assert(!/للمراجعة/.test(src(400).msg)); assert.equal(src(401).k, 'float'); assert.match(src(401).msg, /هيتبعت للمراجعة/);
  assert.match(src(500, { cash: 3000 }).msg, /يتصرف من تحصيل ورديتك/); assert.equal(src(901).k, ''); assert.match(src(901).msg, /اطلب تعويض/);
  console.log('PASS shift-spend-1000-total-dom'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
