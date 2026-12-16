// ci:fast
// «مطابقة رسايل الحجز مع ماسا» on the reception card: assets/js/reception/reception-vezeeta-sms.js, RECEPTION role, LIVE workspace.
//  - the card runs booking_sms_sweep, then lists; a matched SMS is done with «موجود في ماسا ✓» and «افتح الحجز في ماسا» opens the booking;
//  - an unmatched one is new with «مش لاقيه في ماسا — راجعه» and the read summary (patient · doctor · day time), and keeps
//    «احجز في الداشبورد» / «اتسجّلت خلاص» / «مش حجز»; ambiguous / unread chips; ✕ closes. Made-up names / phones only.
//  - «تغيير ميعاد» / «إلغاء»: the note (اتنقل تلقائي ✓ / … راجعه), من … ← إلى … / إلغاء …, «حدّثت الحجز خلاص» / «لغيت الحجز خلاص» / «مش محتاجة», no «احجز».
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = () => new Promise(r => setTimeout(r, 30));
(async () => {
  const dom = new JSDOM('<div class="rx-shell"><header class="rx-header">الاستقبال</header></div>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  const rows = [
    { id: 'm1', source: 'akshef', sender: 'Akshef', body: 'إكشف: لديك حجز جديد: …', received_at: '2026-12-06T08:00:00Z', status: 'done', match_state: 'matched', match_note: 'موجود في ماسا ✓', appointment_id: 'ap1',
      parsed: { kind: 'booking', patient_name: 'سارة تجربة', phone: '01512345678', day: '2026-12-07', time_from: '18:00', time_to: '21:00', doctor: 'عمر خالد احمد' } },
    { id: 'u1', source: 'vezeeta', sender: 'Vezeeta', body: 'حجز جديد: …', received_at: '2026-12-06T09:00:00Z', status: 'new', match_state: 'unmatched',
      parsed: { kind: 'booking', patient_name: 'منى تجربة', phone: '01500000000', day: '2026-12-03', time_from: '20:05', time_to: null, doctor: 'دينا حسنى' } },
    { id: 'a1', source: 'clinidu', sender: 'Clinido', body: 'حجزجديد …', received_at: '2026-12-06T09:30:00Z', status: 'new', match_state: 'ambiguous', parsed: { kind: 'booking', patient_name: 'هدى تجربة', day: '2026-12-03', time_from: '20:00', time_to: '23:59', doctor: 'دينا حسني' } },
    { id: 'x1', source: 'vezeeta', sender: 'Vezeeta', body: 'تم إلغاء الحجز', received_at: '2026-12-06T10:00:00Z', status: 'new', match_state: 'unread', parsed: null },
    { id: 'c1', source: 'vezeeta', sender: 'Vezeeta', body: 'تغير حجز رحاب تجربة من غدا ١١/٢٧ إلى غدا ١١/٢٨ - …', received_at: '2026-11-26T18:00:00Z', status: 'new', kind: 'change', match_state: 'matched',
      match_note: 'تغيير ميعاد من فيزيتا — مقدرتش أنقله لوحدي (اليوم ده مقفول)، راجعه', appointment_id: 'ap2',
      parsed: { kind: 'change', patient_name: 'رحاب تجربة', day: '2026-11-27', old_day: '2026-11-27', new_day: '2026-11-28', doctor: 'أحمد سمير', phone: null } },
    { id: 'c2', source: 'vezeeta', sender: 'Vezeeta', body: 'تغير حجز …', received_at: '2026-11-26T17:00:00Z', status: 'done', kind: 'change', match_state: 'matched',
      match_note: 'اتنقل تلقائي ✓', appointment_id: 'ap3', sms_action: 'moved',
      parsed: { kind: 'change', patient_name: 'نهى تجربة', day: '2026-11-27', old_day: '2026-11-27', new_day: '2026-11-29', doctor: 'أحمد سمير', phone: null } },
    { id: 'k1', source: 'clinidu', sender: 'Clinido', body: 'قام المريض … بإلغاء موعده …', received_at: '2026-12-02T18:00:00Z', status: 'new', kind: 'cancel', match_state: 'ambiguous',
      match_note: 'إلغاء من كلينيدو — فيه أكتر من حجز ممكن، راجعه', parsed: { kind: 'cancel', patient_name: 'رحاب تجربة', day: '2026-12-03', doctor: 'دينا حسني', phone: null } }];
  const calls = [], opened = [];
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push(n); if (n === 'booking_sms_sweep') return Promise.resolve({ data: { ok: true } }); if (n === 'vezeeta_sms_list') return Promise.resolve({ data: rows }); return Promise.resolve({ data: { ok: true } }); } } };
  w.SSMPDAuth = { currentAdmin: { role: 'reception' } }; w.SSMPDRoles = { hasAnyRole: (a, l) => l.includes(a.role) };
  w.SSMPDReception = { openAppointment: (id, day) => { opened.push([id, day]); return Promise.resolve(); } };
  w.eval(fs.readFileSync('assets/js/reception/reception-vezeeta-sms.js', 'utf8'));
  w.SSMPDVezeetaSms.decorate({ data: { workspace: { mode: 'live' } }, workspace: 'ws', host: d.body, book: () => {} }); await tick(); await tick();
  assert.deepEqual(calls.slice(0, 2), ['booking_sms_sweep', 'vezeeta_sms_list'], 'sweep, then list');
  const box = d.getElementById('vezeeta-sms-rx'); assert.match(box.textContent, /حجز جديد \(فيزيتا 2 · كلينيدو 1\) · تغيير ميعاد · إلغاء — راجعه/, 'matched ones are not «new»; a change / cancel is counted apart');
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
  // «تغيير ميعاد» من فيزيتا: the note, the old → new days, its own buttons; never «احجز»; opens the booking on the old day
  box.querySelector('[data-vz-open]').click(); await tick(); box.querySelector('[data-vz-status="all"]').click();
  assert.equal(chip('c1'), 'تغيير ميعاد من فيزيتا — مقدرتش أنقله لوحدي (اليوم ده مقفول)، راجعه'); assert.equal(chip('c2'), 'اتنقل تلقائي ✓');
  assert.equal(chip('k1'), 'إلغاء من كلينيدو — فيه أكتر من حجز ممكن، راجعه');
  assert.equal(box.querySelector('[data-vz-id="k1"] small').textContent, 'رحاب تجربة · د. دينا حسني · إلغاء الخميس، 3 ديسمبر');
  assert.equal(box.querySelector('[data-vz-id="c1"] small').textContent, 'رحاب تجربة · د. أحمد سمير · من الجمعة، 27 نوفمبر ← إلى السبت، 28 نوفمبر');
  box.querySelector('[data-vz-id="c1"]').click();
  assert.equal(box.querySelector('[data-vz-book]'), null, 'a change is not a new booking');
  assert.equal(box.querySelector('[data-vz-set="done"]').textContent, 'حدّثت الحجز خلاص'); assert.equal(box.querySelector('[data-vz-set="ignored"]').textContent, 'مش محتاجة');
  box.querySelector('[data-vz-set="done"]').click(); await tick(); assert.equal(calls[calls.length - 1], 'vezeeta_sms_mark', '«حدّثت الحجز خلاص» marks it');
  assert.ok(box.querySelector('[data-vz-set="new"]'), 'after → «رجّعها جديدة»');
  box.querySelector('[data-vz-appt]').click(); await tick(); assert.deepEqual(opened[1], ['ap2', '2026-11-28'], 'done → the booking on the new day');
  box.querySelector('[data-vz-open]').click(); await tick(); box.querySelector('[data-vz-status="all"]').click(); rows[4].status = 'new'; box.querySelector('[data-vz-status="all"]').click();
  box.querySelector('[data-vz-id="c1"]').click(); box.querySelector('[data-vz-appt]').click(); await tick(); assert.deepEqual(opened[2], ['ap2', '2026-11-27'], 'new → the booking on the old day');
  box.querySelector('[data-vz-open]').click(); await tick(); box.querySelector('[data-vz-status="all"]').click(); box.querySelector('[data-vz-id="k1"]').click();
  assert.equal(box.querySelector('[data-vz-set="done"]').textContent, 'لغيت الحجز خلاص'); assert.equal(box.querySelector('[data-vz-book]'), null);
  box.querySelector('[data-vz-back]').click(); assert.ok(box.querySelector('[data-vz-id="k1"]'), '→ back to the list'); box.querySelector('[data-vz-close]').click();
  console.log('PASS booking sms match card: sweep → list; matched «موجود في ماسا ✓» + «افتح الحجز في ماسا»; unmatched / ambiguous / unread chips; read summary; manual buttons kept; «تغيير ميعاد» note + old → new + «حدّثت الحجز خلاص» / «مش محتاجة»; ✕.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
