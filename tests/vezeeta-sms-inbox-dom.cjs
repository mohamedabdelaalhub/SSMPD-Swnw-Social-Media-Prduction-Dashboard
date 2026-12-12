// ci:fast
// «رسايل فيزيتا» card (owner 2026-12-06): assets/js/reception/reception-vezeeta-sms.js as the RECEPTION role on the LIVE workspace.
//  - nothing on a trial workspace or for other roles;
//  - a new SMS → «حجز فيزيتا جديد — راجعه» with the count, right under the reception header;
//  - «راجع» → the list (✕, search by typing, chips with counts), a row → the SMS in full, → back, ✕ closes, Esc;
//  - «اتسجّلت خلاص» / «مش حجز» / «رجّعها جديدة» call vezeeta_sms_mark with the right status; «احجز في الداشبورد» opens «حجز / تسجيل»;
//  - the text is escaped; English digits only; no SMS → «رسايل فيزيتا — مفيش جديد».
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = () => new Promise(r => setTimeout(r, 30));
(async () => {
  const dom = new JSDOM('<div class="rx-shell"><header class="rx-header">الاستقبال</header><main id="host"></main></div>', { url: 'https://t.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document;
  let rows = [
    { id: 's1', sender: 'Vezeeta', body: 'رسالة تجريبية <b>1</b>: حجز كشف مع د. تجربة الساعة 6:30 م', received_at: '2026-12-06T08:10:00Z', status: 'new' },
    { id: 's2', sender: 'Vezeeta', body: 'رسالة تجريبية 2: إلغاء حجز مع د. أمل', received_at: '2026-12-06T07:00:00Z', status: 'new' },
    { id: 's3', sender: 'Vezeeta', body: 'رسالة تجريبية 3: حجز متابعة', received_at: '2026-12-05T12:00:00Z', status: 'done', reviewed_by_name: 'زينة' }];
  const calls = [], booked = [];
  w.SSMPDDb = { client: { rpc: (name, args) => { calls.push([name, JSON.parse(JSON.stringify(args))]); if (name === 'vezeeta_sms_list') return Promise.resolve({ data: rows }); if (name === 'vezeeta_sms_mark') return Promise.resolve({ data: { ok: true } }); return Promise.resolve({ error: { message: 'x' } }); } } };
  w.SSMPDAuth = { currentAdmin: { role: 'reception' } }; w.SSMPDRoles = { hasAnyRole: (a, rs) => rs.includes(a.role) };
  w.eval(fs.readFileSync('assets/js/reception/reception-vezeeta-sms.js', 'utf8'));
  const host = d.getElementById('host'), ctx = { data: { workspace: { mode: 'live' } }, workspace: 'ws1', host, book: () => booked.push(1) };
  w.SSMPDVezeetaSms.decorate({ data: { workspace: { mode: 'trial' } }, workspace: 'ws0', host }); assert(!d.getElementById('vezeeta-sms-rx'), 'nothing on a trial workspace');
  w.SSMPDAuth.currentAdmin = { role: 'designer' }; w.SSMPDVezeetaSms.decorate(ctx); assert(!d.getElementById('vezeeta-sms-rx'), 'nothing for other roles');
  w.SSMPDAuth.currentAdmin = { role: 'reception' };
  w.SSMPDVezeetaSms.decorate(ctx); await tick(); await tick();
  const box = d.getElementById('vezeeta-sms-rx'); assert(box && box.previousElementSibling.classList.contains('rx-header'), 'card right under the header');
  assert.equal(JSON.stringify(calls.find(c => c[0] === 'vezeeta_sms_list')), JSON.stringify(['vezeeta_sms_list', { p_workspace: 'ws1', p_status: null, p_limit: 300 }]));
  assert.equal(calls[0][0], 'booking_sms_sweep', 'the match sweep runs first (20261206500000)');
  const card = box.querySelector('.vz-card'); assert(card.classList.contains('is-new')); assert.match(card.textContent, /2حجز جديد من فيزيتا — راجعه/);
  box.querySelector('[data-vz-open]').click(); await tick();
  const pop = () => box.querySelector('.vz-pop');
  assert(pop() && pop().querySelector('h3').textContent === 'رسايل الحجز' && pop().querySelector('[data-vz-close]'), 'list with ✕ (rule 10)');
  assert.equal(box.querySelectorAll('.vz-item').length, 2, 'opens on «جديد»');
  assert.equal(box.querySelector('[data-vz-status="all"]').textContent, 'الكل 3');
  box.querySelector('[data-vz-status="all"]').click(); assert.equal(box.querySelectorAll('.vz-item').length, 3);
  const q = box.querySelector('[data-vz-q]'); q.value = 'الغاء'; q.dispatchEvent(new w.Event('input', { bubbles: true }));
  assert.equal(box.querySelectorAll('.vz-item').length, 1, 'type-to-search ignores أ/ا (rule 12)');
  assert(!/[٠-٩]/.test(box.textContent), 'English digits only');
  q.value = ''; box.querySelector('[data-vz-q]').value = ''; box.querySelector('[data-vz-q]').dispatchEvent(new w.Event('input', { bubbles: true }));
  box.querySelector('[data-vz-id="s1"]').click();
  assert.equal(pop().querySelector('h3').textContent, 'رسالة فيزيتا'); const smsBox = pop().querySelector('[data-vz-sms]');
  assert(smsBox.textContent.includes('<b>1</b>') && !smsBox.querySelector('b'), 'the SMS is shown as text (escaped)');
  assert(pop().querySelector('[data-vz-back]'), '→ back'); pop().querySelector('[data-vz-back]').click(); assert(pop() && pop().querySelector('[data-vz-q]'), 'back to the list');
  box.querySelector('[data-vz-id="s1"]').click(); pop().querySelector('[data-vz-set="done"]').click(); await tick(); await tick();
  assert.equal(JSON.stringify(calls.filter(c => c[0] === 'vezeeta_sms_mark')[0]), JSON.stringify(['vezeeta_sms_mark', { p_workspace: 'ws1', p_id: 's1', p_status: 'done', p_note: null }]));
  assert(pop().querySelector('.vz-badge.vz-done') && pop().querySelector('[data-vz-set="new"]'), '«اتسجّلت» + «رجّعها جديدة»');
  pop().querySelector('[data-vz-set="new"]').click(); await tick(); await tick();
  assert.equal(calls.filter(c => c[0] === 'vezeeta_sms_mark')[1][1].p_status, 'new');
  pop().querySelector('[data-vz-set="ignored"]').click(); await tick(); await tick();
  assert.equal(calls.filter(c => c[0] === 'vezeeta_sms_mark')[2][1].p_status, 'ignored', '«مش حجز»');
  pop().querySelector('[data-vz-set="new"]').click(); await tick(); await tick();
  pop().querySelector('[data-vz-book]').click(); assert.deepEqual(booked, [1], '«احجز في الداشبورد» opens the booking window'); assert(!pop(), 'and the SMS window closes');
  box.querySelector('[data-vz-open]').click(); await tick(); assert(pop());
  d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert(!pop(), 'Esc closes');
  box.querySelector('[data-vz-open]').click(); await tick(); box.querySelector('[data-vz-close]').click(); assert(!pop(), '✕ closes');
  // nothing new
  rows = rows.map(r => ({ ...r, status: 'done' })); await w.SSMPDVezeetaSms.refresh(box);
  assert(!box.querySelector('.vz-card').classList.contains('is-new')); assert.match(box.querySelector('.vz-card').textContent, /رسايل الحجز \(فيزيتا · اكشف · كلينيدو\)مفيش جديدعرض الكل/);
  console.log('PASS vezeeta sms card (reception, live): «حجز فيزيتا جديد — راجعه» + count, list with ✕ / search / chips, SMS in full (escaped) with → back, mark done / ignored / new, «احجز في الداشبورد», Esc, nothing new; trial / other roles see nothing.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
