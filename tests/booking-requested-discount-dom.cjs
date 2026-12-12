// ci:fast
// «طالب فيزيتا شامل» from the website (owner 2026-12-04): reception (live workspace) sees the badge on the website booking (mirror + parked),
// and «✓ أكدت مع المريض» on such a booking opens a window with «فيزيتا شامل 40%» pre-ticked + the SMS box: ✕ / رجوع close it, an empty SMS
// is refused on screen, with the SMS the existing 'booking_discount' command (vezeeta, 40, the SMS) runs BEFORE 'confirm', unticked = confirm
// only, no appointment yet = box off + confirm only. A booking without the request keeps the one-click confirm. If the database does not
// have the column yet, the list still loads (select without it). Sample data only.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms) => new Promise(r => setTimeout(r, ms || 30));
(async () => {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date());
  const dom = new JSDOM('<div class="rx-shell"><header class="rx-header">الاستقبال</header><main id="host"></main></div>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  const AP = '11111111-1111-1111-1111-111111111111';
  const cb = [
    { id: 'v1', channel: 'other', wa_id: 'web:1', customer_name: 'مريضة أ', phone: '01012345678', doctor_name: 'د. س', appointment_date: today, appointment_time: '10:30', status: 'confirmed', requested_discount: 'vezeeta' },
    { id: 'v2', channel: 'other', wa_id: 'web:2', customer_name: 'مريض ب', phone: '01112345678', doctor_name: 'د. س', appointment_date: '2099-01-02', appointment_time: '12:00', status: 'confirmed', requested_discount: 'vezeeta' },
    { id: 'p3', channel: 'other', wa_id: 'web:3', customer_name: 'مريض ج', phone: '01212345678', doctor_name: 'د. س', appointment_date: '2099-01-02', appointment_time: '13:00', status: 'confirmed', requested_discount: null }];
  const parked = [{ fallback_booking_id: 'f1', source: 'website', status: 'pending', customer_name: 'مريض د', phone: '01512345678', doctor_name: 'د. س', appointment_date: '2099-01-03', appointment_time: '09:00', needed_service: 'كشف', requested_discount: 'vezeeta' }];
  const state = { v1: { id: 'v1', appointment_id: AP, appointment_day: today, last: null }, v2: { id: 'v2', appointment_id: null, last: null }, p3: { id: 'p3', appointment_id: null, last: null } };
  const calls = [], toasts = [], selects = [];
  let refuseNewCol = true, discountFail = false;
  const q = (cols) => ({ select() { return this; }, gte() { return this; }, order() { return this; },
    limit() { return Promise.resolve(refuseNewCol && /requested_discount/.test(cols) ? { error: { message: 'column customer_bookings.requested_discount does not exist' } } : { data: cb }); } });
  w.SSMPDDb = { client: { rpc: async (fn, a) => { calls.push([fn, JSON.parse(JSON.stringify(a))]);
    if (fn === 'clinic_reception_fallback') return { data: { bookings: parked } };
    if (fn === 'clinic_reception_booking_actions' && a.p_action === 'state') return { data: { rows: a.p_payload.ids.map(i => state[i]) } };
    if (fn === 'clinic_reception_command') return discountFail ? { error: { message: 'الرسالة مش «فيزيتا شامل»' } } : { data: { id: a.p_payload.id, discount_kind: 'vezeeta' } };
    if (fn === 'clinic_reception_auto_booking') return { data: { ok: true } };
    return { error: { message: 'unexpected ' + fn } }; },
    from: t => { assert.equal(t, 'customer_bookings'); return { select(cols) { selects.push(cols); return q(cols); } }; }, functions: { invoke: async () => ({ data: { requests: [] } }) } } };
  w.SSMPDAuth = { currentAdmin: { id: 'r1', role: 'reception' } }; w.SSMPDRoles = { hasAnyRole: (a, rs) => rs.includes(a.role) };
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k]) };
  w.SSMPDReception = { openAppointment: async () => true, openDay: async () => true };
  w.eval(fs.readFileSync('assets/js/reception/booking-actions.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/reception/auto-booking-requests.js', 'utf8'));
  const host = d.getElementById('host');
  // 1) database without the column yet: the list still loads (select retried without it), no badge
  w.SSMPDAutoBookings.decorate({ data: { workspace: { mode: 'live' } }, workspace: 'ws1', host }); await tick(60);
  const card = d.getElementById('auto-booking-requests-rx'); card.querySelector('[data-ab-open="website"]').click(); await tick(80);
  assert.ok(/requested_discount/.test(selects[0]) && !/requested_discount/.test(selects[1]), 'retried without requested_discount');
  assert.ok(card.querySelector('[data-ab-cb="v1"]'), 'bookings still shown');
  // 2) column there: badges
  refuseNewCol = false; selects.length = 0; card.querySelector('[data-ab-refresh]').click(); await tick(80);
  assert.equal(selects.length, 1); assert.match(selects[0], /requested_discount/);
  const row = id => card.querySelector('[data-ab-cb="' + id + '"]'), B = (id, k) => row(id).querySelector('[data-ba="' + k + '"]');
  assert.equal(row('v1').querySelector('[data-ab-vz]').textContent, 'طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا');
  assert.ok(row('v2').querySelector('[data-ab-vz]')); assert.equal(row('p3').querySelector('[data-ab-vz]'), null, 'no badge without the request');
  assert.match(card.querySelector('[data-ab-panel]').textContent, /مريض د[\s\S]*طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا/, 'parked booking badge');
  const ab = () => calls.filter(c => c[0] === 'clinic_reception_auto_booking' || c[0] === 'clinic_reception_command');
  const submit = m => m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true }));
  // 3) no request: one-click confirm as before
  B('p3', 'confirm').click(); await tick(); assert.equal(d.querySelector('[data-ba-modal]'), null);
  assert.deepEqual(ab().pop()[1], { p_workspace: 'ws1', p_action: 'confirm', p_payload: { id: 'p3' } });
  // 4) with appointment: window, pre-ticked; ✕ and رجوع close without any call
  let n0 = ab().length; await tick(60);
  B('v1', 'confirm').click(); let m = d.querySelector('[data-ba-modal]');
  assert.ok(m, 'window opens'); assert.equal(m.querySelector('[data-ba-vz-on]').checked, true, 'pre-ticked'); assert.equal(m.querySelector('[data-ba-vz-box]').hidden, false);
  m.querySelector('.ba-x').click(); assert.equal(d.querySelector('[data-ba-modal]'), null, '✕ closes');
  B('v1', 'confirm').click(); m = d.querySelector('[data-ba-modal]'); m.querySelectorAll('[data-ba-close]')[1].click(); assert.equal(d.querySelector('[data-ba-modal]'), null, 'رجوع closes');
  assert.equal(ab().length, n0, 'nothing sent by closing');
  // empty SMS refused on screen
  B('v1', 'confirm').click(); m = d.querySelector('[data-ba-modal]'); submit(m); await tick();
  assert.match(m.querySelector('.ba-err').textContent, /الصق رسالة فيزيتا/); assert.equal(ab().length, n0, 'nothing sent');
  // server refuses the SMS: confirm is NOT sent, window stays
  const SMS = 'Dear Doctor, You received a new Shamel booking for patient 01012345678 at Hadayek El Ahram';
  m.querySelector('[data-ba-vz-proof]').value = SMS; discountFail = true; submit(m); await tick(60);
  assert.match(m.querySelector('.ba-err').textContent, /فيزيتا شامل/); assert.ok(d.querySelector('[data-ba-modal]'));
  assert.deepEqual(ab().slice(n0).map(c => c[0]), ['clinic_reception_command'], 'no confirm after a refused discount');
  // accepted: booking_discount (existing command) first, then confirm
  discountFail = false; n0 = ab().length; submit(m); await tick(80);
  const sent = ab().slice(n0); assert.deepEqual(sent.map(c => c[0]), ['clinic_reception_command', 'clinic_reception_auto_booking']);
  assert.equal(sent[0][1].p_action, 'booking_discount'); assert.equal(sent[0][1].p_workspace, 'ws1'); assert.ok(sent[0][1].p_token);
  assert.deepEqual(sent[0][1].p_payload, { id: AP, discount_kind: 'vezeeta', discount_percent: '40', discount_proof_text: SMS });
  assert.deepEqual(sent[1][1], { p_workspace: 'ws1', p_action: 'confirm', p_payload: { id: 'v1' } });
  assert.equal(d.querySelector('[data-ba-modal]'), null, 'closed after save'); assert.ok(toasts.some(t => /فيزيتا شامل 40%/.test(t[0])));
  // unticked: confirm only (reception removes it)
  await tick(80); n0 = ab().length; B('v1', 'confirm').click(); m = d.querySelector('[data-ba-modal]');
  const on = m.querySelector('[data-ba-vz-on]'); on.checked = false; on.dispatchEvent(new w.Event('change')); assert.equal(m.querySelector('[data-ba-vz-box]').hidden, true);
  submit(m); await tick(80); assert.deepEqual(ab().slice(n0).map(c => [c[0], c[1].p_action]), [['clinic_reception_auto_booking', 'confirm']]);
  // 5) no appointment yet: box off, says where to add it later; confirm only
  await tick(80); n0 = ab().length; B('v2', 'confirm').click(); m = d.querySelector('[data-ba-modal]');
  assert.equal(m.querySelector('[data-ba-vz-on]').disabled, true); assert.equal(m.querySelector('[data-ba-vz-box]').hidden, true); assert.ok(m.querySelector('[data-ba-vz-noap]'));
  submit(m); await tick(80); assert.deepEqual(ab().slice(n0).map(c => [c[0], c[1].p_action, c[1].p_payload.id]), [['clinic_reception_auto_booking', 'confirm', 'v2']]);
  // 6) «الحجوزات الاحتياطية» row shows the request too
  const fbw = new JSDOM('<div id="h"></div>', { runScripts: 'outside-only' }).window;
  const src = fs.readFileSync('assets/js/reception/reception-fallback.js', 'utf8');
  assert.match(src, /b\.requested_discount==='vezeeta'\?'<br><span class="ab-pay ab-vz" data-fb-vz>طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا/);
  fbw.close();
  // 7) help article (rule 6/13): after the last reception_services article
  const hw = new JSDOM('', { runScripts: 'outside-only' }).window; hw.eval(fs.readFileSync('assets/js/dashboard-help-data.js', 'utf8'));
  const arts = hw.SSMPDHelpData.articles, i = arts.findIndex(a => a.id === 'website-booking-vezeeta-request');
  assert.ok(i > 2 && arts[i].tab === 'reception_services' && arts[i - 1].tab === 'reception_services', 'article placed with its tab');
  assert.match(arts[i].meaning, /طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا/);
  console.log('booking-requested-discount-dom: ok');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
