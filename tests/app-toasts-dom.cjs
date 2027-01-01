// ci:fast
// «إشعار حجز جديد / اعتماد الطلب» (owner 2026-12-06 «تمام»): assets/js/app-toasts.js as the RECEPTION role, live feed mocked.
//  - 6 new bookings → the OLDEST card «حجز جديد من فيزيتا» + orange «+5»; a decision → «تم اعتماد طلب صرف العهدة» card;
//  - ✕ closes it for good (app_toasts_dismiss('booking',[id])) and the next one shows with «+4» (rule 10);
//  - «فتح التفاصيل» → dismissed + SSMPDReception.openAppointment(appointment, day);  decision → SSMPDRequestDecisions.open(id);
//  - «+N» → the list (✕, search by typing, «افتح»), Esc closes it; rejected decision shows «اترفض» + the reason;
//  - Realtime INSERT → the feed reloads; logged out → nothing; English digits only.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://t.invalid', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, d = w.document, errors = [];
  w.addEventListener('error', e => errors.push(e.message));
  const now = Date.now(), iso = m => new Date(now - m * 60000).toISOString(), soon = new Date(now + 3 * 3600000).toISOString();
  const day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(now + 3 * 3600000));
  const src = ['فيزيتا', 'اكشف', 'كلينيدو', 'ماسا', 'الموقع', 'وكيل الواتساب'];
  let feed = { bookings: src.map((s, i) => ({ id: 'b' + i, appointment_id: 'a' + i, source_label: s, patient_name: 'مريض ' + i + (i === 0 ? ' <b>x</b>' : ''), provider_name: i === 2 ? 'د. أمل' : 'د. دينا حسني', department: 'جلدية', service_name: 'كشف', starts_at: soon, day, created_at: iso(30 - i) })),
    decisions: [{ id: 'd1', decision: 'approved', kind_label: 'طلب صرف العهدة', subject: '750 ج — شراء مستلزمات', decided_by_name: 'المدير المالي', note: 'اتصرف من خزنة الوردية', created_at: iso(5) }] };
  const calls = [], opened = [], decided = [], channels = [];
  w.SSMPDDb = { client: {
    rpc: (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]); if (n === 'app_toasts_feed') return Promise.resolve({ data: JSON.parse(JSON.stringify(feed)) }); if (n === 'app_toasts_dismiss') return Promise.resolve({ data: { ok: true } }); return Promise.resolve({ error: { message: 'x' } }); },
    channel: name => { const ch = { name, handlers: [], on(ev, f, cb) { this.handlers.push([f, cb]); return this; }, subscribe() { channels.push(this); return this; } }; return ch; } } };
  w.SSMPDReception = { openAppointment: (id, dd) => { opened.push([id, dd]); return Promise.resolve(); } };
  w.SSMPDRequestDecisions = { open: id => decided.push(id) };
  w.eval(fs.readFileSync('assets/js/app-toasts.js', 'utf8'));
  await tick(); assert.equal(d.getElementById('app-toasts'), null, 'logged out: nothing');
  w.SSMPDAuth = { currentAdmin: { id: 'u3', role: 'reception' } }; w.SSMPDAppToasts.check(); await tick(60);
  const dockEl = () => d.getElementById('app-toasts'), card = k => dockEl().querySelector('[data-atx="' + k + '"]');
  assert.ok(card('booking') && card('decision'), 'two cards');
  assert.equal(card('booking').querySelector('.atx-t').textContent, 'حجز جديد من فيزيتا');
  assert.equal(card('booking').querySelector('.atx-t em').textContent, 'فيزيتا');
  assert.match(card('booking').querySelector('.atx-m').textContent, /مريض 0 <b>x<\/b> · د. دينا حسني — جلدية/); assert.equal(card('booking').querySelector('.atx-m b'), null, 'escaped');
  assert.match(card('booking').querySelector('.atx-s').textContent, /(النهارده|بكرة) \d+:\d\d (ص|م) · كشف · من 30 دقيقة/);
  assert.equal(card('booking').querySelector('[data-atx-more]').textContent, '+5', 'orange +5');
  assert.equal(card('decision').querySelector('.atx-t').textContent, 'تم اعتماد طلب صرف العهدة');
  assert.match(card('decision').textContent, /اعتمده المدير المالي/); assert.match(card('decision').textContent, /ملاحظة: اتصرف من خزنة الوردية/);
  assert.equal(card('decision').querySelector('[data-atx-more]'), null, 'one decision: no circle');
  assert.ok(card('booking').querySelector('[data-atx-x]') && card('decision').querySelector('[data-atx-x]'), '✕ on every card (rule 10)');
  assert.ok(!/[٠-٩]/.test(dockEl().textContent), 'English digits only');
  // ✕
  card('booking').querySelector('[data-atx-x]').click(); await tick();
  assert.equal(JSON.stringify(calls.filter(c => c[0] === 'app_toasts_dismiss')[0]), JSON.stringify(['app_toasts_dismiss', { p_kind: 'booking', p_ids: ['b0'] }]));
  assert.equal(card('booking').querySelector('.atx-t em').textContent, 'اكشف', 'the next oldest shows'); assert.equal(card('booking').querySelector('[data-atx-more]').textContent, '+4');
  // «فتح التفاصيل»
  card('booking').querySelector('[data-atx-open]').click(); await tick();
  assert.deepEqual(opened, [['a1', day]], 'opens the booking on its day'); assert.equal(calls.filter(c => c[0] === 'app_toasts_dismiss')[1][1].p_ids[0], 'b1');
  card('decision').querySelector('[data-atx-open]').click(); await tick();
  assert.deepEqual(decided, ['d1']); assert.equal(card('decision'), null, 'decision card gone');
  // +N list
  card('booking').querySelector('[data-atx-more]').click(); await tick();
  const list = () => dockEl().querySelector('[data-atx-list]');
  assert.ok(list() && list().querySelector('[data-atx-lx]'), 'the list with ✕');
  assert.equal(list().querySelector('b').textContent, '3 حجوزات جديدة تانية'); assert.equal(list().querySelectorAll('.atx-row').length, 3);
  const q = list().querySelector('[data-atx-q]'); q.value = 'امل'; q.dispatchEvent(new w.Event('input', { bubbles: true }));
  assert.equal(list().querySelectorAll('.atx-row').length, 0, 'the card on top is not in the list');
  const q2 = list().querySelector('[data-atx-q]'); q2.value = 'الواتساب'; q2.dispatchEvent(new w.Event('input', { bubbles: true }));
  assert.equal(list().querySelectorAll('.atx-row').length, 1, 'search by typing (rule 12)');
  list().querySelector('[data-atx-pick]').click(); await tick();
  assert.deepEqual(opened[1], ['a5', day], '«افتح» from the list');
  assert.equal(card('booking').querySelector('[data-atx-more]').textContent, '+2');
  card('booking').querySelector('[data-atx-more]').click(); await tick(); assert.ok(list());
  d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert.equal(list(), null, 'Esc closes the list');
  card('booking').querySelector('[data-atx-more]').click(); await tick(); list().querySelector('[data-atx-lx]').click(); assert.equal(list(), null, '✕ closes the list');
  // Realtime: a rejected decision arrives
  feed = { bookings: [], decisions: [{ id: 'd2', decision: 'rejected', kind_label: 'طلب مستحقات الدكتور', subject: 'د. عمر — 1,200 ج', decided_by_name: 'المدير العام', note: 'الفاتورة مش مرفقة', created_at: iso(1) }] };
  assert.equal(channels.length, 2, 'two live channels'); const dch = channels.find(c => c.name.startsWith('app-toasts-d-'));
  assert.equal(dch.handlers[0][0].filter, 'recipient_admin_id=eq.u3');
  dch.handlers[0][1](); await tick(60);
  assert.equal(card('decision').querySelector('.atx-t').textContent, 'اترفض طلب مستحقات الدكتور'); assert.match(card('decision').textContent, /رفضه المدير العام/); assert.match(card('decision').textContent, /السبب: الفاتورة مش مرفقة/);
  assert.equal(card('booking'), null);
  // «قفل الكل» (owner 2026-12-29)
  const old = (id, m) => ({ id, appointment_id: 'x' + id, source_label: 'ماسا', patient_name: 'مريض', starts_at: soon, day, created_at: iso(m) }), dis = () => calls.filter(c => c[0] === 'app_toasts_dismiss');
  const dec = { id: 'd9', decision: 'approved', kind_label: 'طلب', created_at: iso(3) }, allB = () => dockEl().querySelectorAll('[data-atx-all]');
  feed = { bookings: [old('n1', 9)], decisions: [] }; await w.SSMPDAppToasts.load(); assert.equal(allB().length, 0, 'one card: no «قفل الكل»');
  feed = { bookings: [old('n1', 9), old('n2', 8)], decisions: [dec] }; await w.SSMPDAppToasts.load();
  assert.equal(allB().length, 1, 'one button for both kinds'); assert.equal(allB()[0].textContent, 'قفل الكل (3)');
  let before = dis().length; const late = { ...old('late', 0), created_at: new Date(Date.now() + 60000).toISOString() };
  const rpc0 = w.SSMPDDb.client.rpc; let gone = 0;   // the server still held n3 behind the 50, and «late» arrives after the press
  w.SSMPDDb.client.rpc = (n, a) => { if (n === 'app_toasts_dismiss') { gone++; feed = { bookings: a.p_ids.includes('n3') ? [late] : [old('n3', 7), late], decisions: [] }; } return rpc0(n, a); };
  allB()[0].click(); assert.equal(dockEl().querySelector('[data-atx]'), null, 'all closed at once'); await tick(80);
  const sent = dis().slice(before).map(c => c[1]);
  assert.deepEqual(sent, [{ p_kind: 'booking', p_ids: ['n1', 'n2'] }, { p_kind: 'decision', p_ids: ['d9'] }, { p_kind: 'booking', p_ids: ['n3'] }], 'what waited is closed, the late one is not');
  assert.equal(card('booking').getAttribute('data-id'), 'late', 'a new booking after the press still shows'); assert.equal(opened.length, 2, 'nothing opened');
  feed = { bookings: [old('m1', 9), old('m2', 8)], decisions: [] }; w.SSMPDDb.client.rpc = rpc0; await w.SSMPDAppToasts.load();
  w.SSMPDDb.client.rpc = (n, a) => n === 'app_toasts_dismiss' ? Promise.resolve({ error: { message: 'offline' } }) : rpc0(n, a);
  allB()[0].click(); await tick(80); assert.equal(allB()[0].textContent, 'قفل الكل (2)', 'not saved: the cards come back'); w.SSMPDDb.client.rpc = rpc0;
  // logout
  w.SSMPDAuth.currentAdmin = null; w.SSMPDAppToasts.check(); assert.equal(dockEl(), null, 'logged out: gone');
  assert.deepEqual(errors, []);
  console.log('PASS app toasts (reception): oldest booking + orange +5, decision card; ✕ / «فتح التفاصيل» dismiss for good and open the booking / decision; +N list with ✕ / search / «افتح» / Esc; Realtime reload (rejected + reason); logout clears.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
