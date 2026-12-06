// ci:fast
// «مطابقة رسايل الحجز مع ماسا» on the reception card: assets/js/reception/reception-vezeeta-sms.js, RECEPTION role, LIVE workspace.
//  - the card runs booking_sms_sweep, then lists; a matched SMS is done with «موجود في ماسا ✓» and «افتح الحجز في ماسا» opens the booking;
//  - an unmatched one is new with «مش لاقيه في ماسا — راجعه» and the read summary (patient · doctor · day time), and keeps
//    «احجز في الداشبورد» / «اتسجّلت خلاص» / «مش حجز»; ambiguous / unread chips; ✕ closes. Made-up names / phones only.
const { JSDOM } = require('jsdom'), fs = require('fs'), assert = require('node:assert/strict');
const tick = () => new Promise(r => setTimeout(r, 30));
(async () => {
  const dom = new JSDOM('<div class="rx-shell"><header class="rx-header">الاستقبال</header></div>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  const rows = [
    { id: 'm1', source: 'akshef', sender: 'Akshef', body: 'إكشف: لديك حجز جديد: …', received_at: '2026-12-06T08:00:00Z', status: 'done', match_state: 'matched', match_note: 'موجود في ماسا ✓', appointment_id: 'ap1',
      parsed: { kind: 'booking', patient_name: 'سارة تجربة', phone: '01512345678', day: '2026-12-07', time_from: '18:00', time_to: '21:00', doctor: 'عمر خالد احمد' } },
    { id: 'u1', source: 'vezeeta', sender: 'Vezeeta', body: 'حجز جديد: …', received_at: '2026-12-06T09:00:00Z', status: 'new', match_state: 'unmatched',
      parsed: { kind: 'booking', patient_name: 'منى تجربة', phone: '01500000000', day: '2026-12-03', time_from: '20:05', time_to: null, doctor: 'دينا حسنى' } },
    { id: 'a1', source: 'clinidu', sender: 'Clinido', body: 'حجزجديد …', received_at: '2026-12-06T09:30:00Z', status: 'new', match_state: 'ambiguous', parsed: { kind: 'booking', patient_name: 'هدى تجربة', day: '2026-12-03', time_from: '20:00', time_to: '23:59', doctor: 'دينا حسني' } },
    { id: 'x1', source: 'vezeeta', sender: 'Vezeeta', body: 'تم إلغاء الحجز', received_at: '2026-12-06T10:00:00Z', status: 'new', match_state: 'unread', parsed: null }];
  const calls = [], opened = [];
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push(n); if (n === 'booking_sms_sweep') return Promise.resolve({ data: { ok: true } }); if (n === 'vezeeta_sms_list') return Promise.resolve({ data: rows }); return Promise.resolve({ data: { ok: true } }); } } };
  w.SSMPDAuth = { currentAdmin: { role: 'reception' } }; w.SSMPDRoles = { hasAnyRole: (a, l) => l.includes(a.role) };
  w.SSMPDReception = { openAppointment: (id, day) => { opened.push([id, day]); return Promise.resolve(); } };
  w.eval(fs.readFileSync('assets/js/reception/reception-vezeeta-sms.js', 'utf8'));
  w.SSMPDVezeetaSms.decorate({ data: { workspace: { mode: 'live' } }, workspace: 'ws', host: d.body, book: () => {} }); await tick(); await tick();
  assert.deepEqual(calls.slice(0, 2), ['booking_sms_sweep', 'vezeeta_sms_list'], 'sweep, then list');
  const box = d.getElementById('vezeeta-sms-rx'); assert.match(box.textContent, /حجز جديد \(فيزيتا 2 · كلينيدو 1\) — راجعه/, 'matched ones are not «new»');
  box.querySelector('[data-vz-open]').click(); await tick();
  box.querySelector('[data-vz-status="all"]').click();
  const chip = id => box.querySelector(`[data-vz-id="${id}"] [data-vz-ms]`).textContent;
  assert.equal(chip('m1'), 'موجود في ماسا ✓'); assert.equal(chip('u1'), 'مش لاقيه في ماسا — راجعه'); assert.equal(chip('a1'), 'أكتر من حجز ممكن — اختار'); assert.equal(chip('x1'), 'مش مقروءة');
  assert.match(box.querySelector('[data-vz-id="u1"] small').textContent, /^منى تجربة · د\. دينا حسنى · الخميس، 3 ديسمبر 8:05 م$/);
  assert.match(box.querySelector('[data-vz-id="m1"] small').textContent, /سارة تجربة · د\. عمر خالد احمد · الاثنين، 7 ديسمبر 6:00 م – 9:00 م/);
  assert.ok(!/[٠-٩]/.test(box.textContent), 'English digits');
  // matched → open the booking
  box.querySelector('[data-vz-id="m1"]').click();
  assert.match(box.querySelector('[data-vz-parsed]').textContent, /موجود في ماسا ✓/);
  box.querySelector('[data-vz-appt]').click(); await tick(); assert.deepEqual(opened, [['ap1', '2026-12-07']], '«افتح الحجز في ماسا»');
  // unmatched keeps the manual buttons
  box.querySelector('[data-vz-open]').click(); await tick(); box.querySelector('[data-vz-status="all"]').click(); box.querySelector('[data-vz-id="u1"]').click();
  assert.ok(box.querySelector('[data-vz-book]') && box.querySelector('[data-vz-set="done"]') && box.querySelector('[data-vz-set="ignored"]'), 'manual buttons kept (rule 11)');
  assert.equal(box.querySelector('[data-vz-appt]'), null, 'no «افتح الحجز» without a match');
  box.querySelector('[data-vz-close]').click(); assert.equal(box.querySelector('.vz-pop'), null, '✕');
  console.log('PASS booking sms match card: sweep → list; matched «موجود في ماسا ✓» + «افتح الحجز في ماسا»; unmatched / ambiguous / unread chips; read summary; manual buttons kept; ✕.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
