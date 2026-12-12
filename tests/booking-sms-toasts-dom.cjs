// ci:fast
// «رسايل الحجز» corner cards (mig 20261206500000; owner 2026-12-06 «يغير المعاد … ويبعت اشعار للموظف» / «يلغيه لوحده ويبعت إشعار للموظف»):
// assets/js/app-toasts.js as the RECEPTION role, live feed mocked — a booking moved by a فيزيتا SMS shows «تم تغيير موعد حجز من فيزيتا»
// with «من … ← إلى …», a cancelled one «تم إلغاء حجز من كلينيدو» with «كان …»; the +N list labels them; «فتح التفاصيل» opens the booking;
// ✕ closes for good. Made-up names only.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 30) => new Promise(r => setTimeout(r, ms));
(async () => {
  const dom = new JSDOM('<main></main>', { url: 'https://t.invalid', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, d = w.document;
  const now = Date.now(), iso = m => new Date(now - m * 60000).toISOString();
  const oldT = new Date(now + 26 * 3600000).toISOString(), newT = new Date(now + 50 * 3600000).toISOString();
  const day = t => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(t));
  const feed = { bookings: [
    { id: 'm1', appointment_id: 'ap1', event: 'moved', source_label: 'فيزيتا', patient_name: 'سارة تجربة', provider_name: 'د. دينا حسني', department: 'جلدية', service_name: 'كشف', starts_at: newT, old_starts_at: oldT, day: day(newT), created_at: iso(3) },
    { id: 'c1', appointment_id: 'ap2', event: 'cancelled', source_label: 'كلينيدو', patient_name: 'هدى تجربة', provider_name: 'د. عمر خالد', department: 'باطنة', service_name: 'كشف', starts_at: oldT, old_starts_at: null, day: day(oldT), created_at: iso(2) }],
    decisions: [] };
  const calls = [], opened = [];
  w.SSMPDDb = { client: {
    rpc: (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a || {}))]); if (n === 'app_toasts_feed') return Promise.resolve({ data: JSON.parse(JSON.stringify(feed)) }); if (n === 'app_toasts_dismiss') { feed.bookings = feed.bookings.filter(b => !a.p_ids.includes(b.id)); return Promise.resolve({ data: { ok: true } }); } return Promise.resolve({ error: { message: 'x' } }); },
    channel: name => ({ name, on() { return this; }, subscribe() { return this; } }) } };
  w.SSMPDReception = { openAppointment: (id, dd) => { opened.push([id, dd]); return Promise.resolve(); } };
  w.SSMPDAuth = { currentAdmin: { id: 'u3', role: 'reception' } };
  w.eval(fs.readFileSync('assets/js/app-toasts.js', 'utf8'));
  w.SSMPDAppToasts.check(); await tick(60);
  const card = () => d.getElementById('app-toasts').querySelector('[data-atx="booking"]');
  assert.equal(card().querySelector('.atx-t').textContent, 'تم تغيير موعد حجز من فيزيتا');
  assert.match(card().querySelector('.atx-m').textContent, /^سارة تجربة · د\. دينا حسني — جلدية$/);
  assert.match(card().querySelector('.atx-s').textContent, /^من .+ \d+:\d\d (ص|م) ← إلى .+ \d+:\d\d (ص|م) · كشف/);
  assert.ok(!/[٠-٩]/.test(card().textContent), 'English digits');
  // +1 → the list labels the cancelled one
  card().querySelector('[data-atx-more]').click(); await tick();
  const list = d.querySelector('[data-atx-list="booking"]'); assert.ok(list);
  assert.match(list.querySelector('.atx-src').textContent, /^إلغاء · كلينيدو$/); assert.match(list.querySelector('small').textContent, /^كان /);
  list.querySelector('[data-atx-lx]').click(); await tick(); assert.equal(d.querySelector('[data-atx-list="booking"]'), null, '✕ closes the list');
  // «فتح التفاصيل» opens the moved booking on its NEW day and dismisses it; then the cancelled card shows
  card().querySelector('[data-atx-open]').click(); await tick(60);
  assert.deepEqual(opened[0], ['ap1', day(newT)]);
  assert.ok(calls.some(c => c[0] === 'app_toasts_dismiss' && c[1].p_ids.includes('m1')));
  assert.equal(card().querySelector('.atx-t').textContent, 'تم إلغاء حجز من كلينيدو');
  assert.match(card().querySelector('.atx-s').textContent, /^كان .+ \d+:\d\d (ص|م) · كشف/);
  card().querySelector('[data-atx-x]').click(); await tick(60);
  assert.ok(calls.some(c => c[0] === 'app_toasts_dismiss' && c[1].p_ids.includes('c1')), '✕ dismisses for good');
  console.log('PASS booking sms toasts: «تم تغيير موعد حجز من فيزيتا» من … ← إلى … / «تم إلغاء حجز من كلينيدو» كان …; +N list labels; «فتح التفاصيل» opens the booking on the new day; ✕.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
