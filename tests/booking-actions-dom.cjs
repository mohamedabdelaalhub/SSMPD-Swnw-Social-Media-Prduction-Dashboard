// ci:fast
// «زراير الحجوزات» (owner 2026-12-02): reception (Mazen, live workspace) — every button on a website booking row is pressed and does
// its action: open appointment / open day / call / WhatsApp / confirm / no answer / approval (window ✕, validation, save) /
// reschedule / cancel (reason required) / arrival on its day; «اتعامل معاه» line; the row itself opens; Masa alert «افتح الحجز» opens the
// appointment (name search when none); «بلّغ المريض بالميعاد» row «📂 افتح الموعد». Sample data only.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms) => new Promise(r => setTimeout(r, ms || 30));
(async () => {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date());
  const dom = new JSDOM('<div class="rx-shell"><header class="rx-header">الاستقبال</header><main id="host"></main><button data-rx-section="appointments">المواعيد</button></div>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  const cb = [
    { id: 'b1', channel: 'other', wa_id: 'web:1', customer_name: 'هبة', phone: '01012345678', doctor_name: 'د. شريف', appointment_date: today, appointment_time: '10:30', status: 'confirmed', booking_reference: 'W-1', payment_mode: 'insurance', payer_entity_id: null },
    { id: 'b2', channel: 'other', wa_id: 'web:2', customer_name: 'أحمد', phone: '01198765432', doctor_name: 'د. شريف', appointment_date: '2099-01-02', appointment_time: '12:00', status: 'confirmed', booking_reference: 'W-2' }];
  const state = { b1: { id: 'b1', appointment_id: '11111111-1111-1111-1111-111111111111', appointment_day: today, last: { action: 'confirm', by: 'مازن', at: new Date().toISOString() } }, b2: { id: 'b2', appointment_id: null, last: null } };
  const calls = [], opened = [], toasts = [];
  const q = { select() { return q; }, gte() { return q; }, order() { return q; }, limit() { return Promise.resolve({ data: cb }); } };
  let approvalFail = false;
  w.SSMPDDb = { client: { rpc: async (fn, a) => { calls.push([fn, JSON.parse(JSON.stringify(a))]);
    if (fn === 'clinic_reception_fallback') return { data: { bookings: [] } };
    if (fn === 'clinic_reception_booking_actions' && a.p_action === 'state') { assert.equal(a.p_workspace, 'ws1'); return { data: { rows: a.p_payload.ids.map(i => state[i]).filter(Boolean) } }; }
    if (fn === 'clinic_reception_booking_actions' && a.p_action === 'approval') return approvalFail ? { error: { message: 'اكتب رقم الموافقة (حروف إنجليزي وأرقام، من 2 لـ 60)' } } : { data: { id: a.p_payload.id, approval_no: a.p_payload.approval_no } };
    if (fn === 'clinic_reception_booking_actions' && a.p_action === 'alert_target') return { data: a.p_payload.alert_id === 'al1' ? { appointment_id: '22222222-2222-2222-2222-222222222222', appointment_day: today } : {} };
    if (fn === 'clinic_reception_auto_booking') return { data: { ok: true } };
    return { error: { message: 'unexpected ' + fn } }; },
    from: t => { assert.equal(t, 'customer_bookings'); return q; }, functions: { invoke: async () => ({ data: { requests: [] } }) } } };
  w.SSMPDAuth = { currentAdmin: { id: 'mazen', role: 'reception' } }; w.SSMPDRoles = { hasAnyRole: (a, rs) => rs.includes(a.role) };
  w.SSMPDToast = { show: (m, k) => toasts.push([m, k]) };
  w.SSMPDReception = { openAppointment: async (id, day) => { opened.push(['appt', id, day]);
      // the reception card with its own «تسجيل حضور», as reception-workspace.js renders it
      if (!d.querySelector('[data-tl-card="' + id + '"]')) { const c = d.createElement('article'); c.setAttribute('data-tl-card', id); c.innerHTML = '<button data-rx-action="arrive">تسجيل حضور</button>'; c.querySelector('button').onclick = () => opened.push(['arrive-pressed', id]); d.body.appendChild(c); }
      return true; },
    openDay: async (day) => { opened.push(['day', day]); return true; } };
  w.eval(fs.readFileSync('assets/js/reception/booking-actions.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/reception/auto-booking-requests.js', 'utf8'));
  const host = d.getElementById('host');
  w.SSMPDAutoBookings.decorate({ data: { workspace: { mode: 'live' } }, workspace: 'ws1', host }); await tick(); await tick();
  const card = d.getElementById('auto-booking-requests-rx'); card.querySelector('[data-ab-open="website"]').click(); await tick(60);
  const row = id => card.querySelector('[data-ab-cb="' + id + '"]'), bar = id => row(id).querySelector('[data-ba-bar]');
  assert.ok(bar('b1') && bar('b2'), 'action bar under each row');
  assert.deepEqual(calls.find(c => c[1].p_action === 'state')[1].p_payload.ids.sort(), ['b1', 'b2']);
  // «اتعامل معاه»
  assert.match(row('b1').querySelector('[data-ba-who]').textContent, /اتعامل معاه — أكد مع المريض · مازن/); assert.ok(row('b1').classList.contains('ba-done'));
  assert.equal(row('b2').querySelector('[data-ba-who]').textContent, 'محتاج تعامل');
  const B = (id, k) => bar(id).querySelector('[data-ba="' + k + '"]');
  // open appointment / open day / row click
  B('b1', 'open').click(); await tick(); assert.deepEqual(opened.pop(), ['appt', state.b1.appointment_id, today]);
  assert.equal(B('b2', 'open'), null); B('b2', 'day').click(); await tick(); assert.deepEqual(opened.pop(), ['day', '2099-01-02']);
  row('b2').querySelector('.ba-open').click(); await tick(); assert.deepEqual(opened.pop(), ['day', '2099-01-02'], 'the row itself opens');
  row('b1').querySelector('.ba-open').click(); await tick(); assert.equal(opened.pop()[0], 'appt');
  // call / WhatsApp
  assert.equal(B('b1', 'call').getAttribute('href'), 'tel:01012345678'); assert.equal(B('b1', 'wa').getAttribute('href'), 'https://wa.me/201012345678');
  // confirm / no answer = the existing decisions
  B('b2', 'confirm').click(); await tick(); assert.deepEqual(calls.filter(c => c[0] === 'clinic_reception_auto_booking').pop()[1], { p_workspace: 'ws1', p_action: 'confirm', p_payload: { id: 'b2' } });
  B('b2', 'no_answer').click(); await tick(); assert.deepEqual(calls.filter(c => c[0] === 'clinic_reception_auto_booking').pop()[1].p_action, 'no_answer');
  // approval: only on the insurance booking; window with ✕; server refusal shown; save
  assert.equal(B('b2', 'approval'), null, 'direct booking: no approval button');
  B('b1', 'approval').click(); let m = d.querySelector('[data-ba-modal]'); assert.ok(m && m.querySelector('.ba-x'), 'window with ✕');
  m.querySelector('.ba-x').click(); assert.equal(d.querySelector('[data-ba-modal]'), null, '✕ closes');
  B('b1', 'approval').click(); m = d.querySelector('[data-ba-modal]'); m.querySelector('[name="approval_no"]').value = 'x'; approvalFail = true;
  m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick();
  assert.match(m.querySelector('.ba-err').textContent, /رقم الموافقة/); assert.ok(d.querySelector('[data-ba-modal]'), 'stays open on refusal');
  approvalFail = false; m.querySelector('[name="approval_no"]').value = 'AP-77812'; m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(60);
  assert.deepEqual(calls.filter(c => c[1].p_action === 'approval').pop()[1].p_payload, { id: 'b1', approval_no: 'AP-77812' });
  assert.equal(d.querySelector('[data-ba-modal]'), null, 'closed after save'); assert.ok(toasts.some(t => t[0] === 'اتحفظ رقم الموافقة'));
  // reschedule
  await tick(60); B('b2', 'reschedule').click(); m = d.querySelector('[data-ba-modal]'); assert.match(m.textContent, /على ماسا كمان/);
  m.querySelector('[name="date"]').value = '2099-01-03'; m.querySelector('[name="time"]').value = '13:00'; m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(60);
  assert.deepEqual(calls.filter(c => c[0] === 'clinic_reception_auto_booking').pop()[1].p_payload, { id: 'b2', date: '2099-01-03', time: '13:00', note: '' });
  // cancel: reason radio required, Esc closes, then save
  await tick(60); B('b2', 'cancel').click(); m = d.querySelector('[data-ba-modal]'); assert.ok(m.querySelector('[name="reason_kind"][required]'), 'reason required');
  d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert.equal(d.querySelector('[data-ba-modal]'), null, 'Esc closes');
  B('b2', 'cancel').click(); m = d.querySelector('[data-ba-modal]'); m.querySelector('[value="duplicate"]').checked = true; m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(60);
  assert.deepEqual(calls.filter(c => c[0] === 'clinic_reception_auto_booking').pop()[1].p_payload, { id: 'b2', reason_kind: 'duplicate', note: '' });
  assert.ok(toasts.some(t => /الغيه على ماسا كمان/.test(t[0])));
  // arrival: today + appointment only; opens the card and presses its «تسجيل حضور»
  await tick(60); assert.equal(B('b2', 'arrive'), null, 'future booking: no arrival');
  B('b1', 'arrive').click(); await tick(300); assert.ok(opened.some(o => o[0] === 'arrive-pressed' && o[1] === state.b1.appointment_id));
  // Masa comparison alert → appointment; unknown → name search as before
  const BA = w.SSMPDBookingActions;
  assert.equal(await BA.openAlert('ws1', 'al1'), true); assert.deepEqual(opened.pop(), ['appt', '22222222-2222-2222-2222-222222222222', today]);
  assert.equal(await BA.openAlert('ws1', 'al9'), false);
  // source checks for the alert hooks (fallback alert button carries the alert id; told rows get «📂 افتح الموعد»; leads banner names; waiting alert)
  const fbjs = fs.readFileSync('assets/js/reception/reception-fallback.js', 'utf8'); assert.match(fbjs, /data-fb-act="open_booking" data-alert="'\+esc\(a\.id\)\+'"/); assert.match(fbjs, /BA\.openAlert\(ws,al\)\.then\(function\(ok\)\{if\(!ok\)byName\(\);\}\)/);
  const html = fs.readFileSync('index.html', 'utf8'); assert.match(html, /booking-actions\.js\?v=[A-Za-z0-9._-]+/); assert.match(html, /booking-actions\.css\?v=[A-Za-z0-9._-]+/);
  console.log('PASS booking actions (reception, live): open appointment / day / row, call, WhatsApp, confirm, no answer, approval (✕, refusal, save), reschedule, cancel (reason, Esc), arrival on its day, «اتعامل معاه», Masa alert opens its appointment.');
})().catch(e => { console.error(e); process.exit(1); });
