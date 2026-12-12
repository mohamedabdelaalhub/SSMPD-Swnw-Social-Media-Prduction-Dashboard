// ci:fast
// «مفاتيح الأجهزة» → «مفتاح موبايل فيزيتا» (owner 2026-12-06 «اعمل كارت مفتاح فيزيتا»): assets/js/reception/reception-vezeeta-key.js on top of the
// admin screen, as the SUPER ADMIN (base role). Clicks every button:
//  - the card shows under «المستخدمون والصلاحيات» for a super admin only (not reception, not a super admin by an extra role);
//  - «اعرض المفتاح» → the confirm window: «اعرض» stays off until «أنا هحطه على موبايل المركز دلوقتي»; «رجوع» / ✕ / Esc close it;
//  - «اعرض» → vezeeta-sms-key → the Headers line + Webhook URL with «انسخ» (clipboard), a QR of the Headers line drawn in the page,
//    a 60-second countdown, then it hides by itself and the key is gone from the page; ✕ hides it at once;
//  - the 4th time («اتعرض 3 مرات النهارده») shows the reason and no key.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 20) => new Promise(r => setTimeout(r, ms));
(async () => {
  const dom = new JSDOM('<main id="c"></main>', { url: 'https://t.invalid', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, d = w.document, errors = [];
  w.addEventListener('error', e => errors.push(e.message));
  const KEY = '{"X-Vezeeta-Sms-Secret":"' + 'a1'.repeat(24) + '"}', copied = [], qrs = [], calls = [];
  w.navigator.clipboard = { writeText: t => { copied.push(t); return Promise.resolve(); } };
  w.QRCode = function (el, o) { qrs.push(o.text); el.appendChild(d.createElement('canvas')); }; w.QRCode.CorrectLevel = { M: 0 };
  let answer = { data: { ok: true, headers_line: KEY, webhook_url: 'https://api.swnwclinics.com/functions/v1/vezeeta-sms-ingest', left_today: 2, seconds: 60 } };
  w.SSMPDDb = { client: { functions: { invoke: (n, o) => { calls.push(n); return Promise.resolve(answer); } } } };
  w.SSMPDRenderAdmin = { render: c => { setTimeout(() => { c.innerHTML = '<h2>المستخدمون والصلاحيات</h2><div id="admin-design-budget"></div><div id="admin-claude-controls"></div><div class="section" id="admin-add-user"></div>'; }, 5); } };
  w.eval(fs.readFileSync('assets/js/reception/reception-vezeeta-key.js', 'utf8'));
  const c = d.getElementById('c'), card = () => c.querySelector('#admin-device-keys'), pop = () => d.querySelector('[data-dk-pop]');
  for (const a of [{ role: 'reception' }, { role: 'general_manager', extra_roles: ['super_admin'] }]) {
    w.SSMPDAuth = { currentAdmin: a }; c.innerHTML = ''; w.SSMPDRenderAdmin.render(c); await tick(400);
    assert.equal(card(), null, 'no card for ' + a.role);
  }
  w.SSMPDAuth = { currentAdmin: { id: 'u1', role: 'super_admin', active: true } }; c.innerHTML = ''; w.SSMPDRenderAdmin.render(c); await tick(200);
  assert.ok(card(), 'the card for the super admin'); assert.equal(card().nextElementSibling.id, 'admin-add-user', 'without the workspace: above «إضافة مستخدم»');
  assert.match(card().textContent, /مفاتيح الأجهزة.*مفتاح موبايل فيزيتا/);
  // confirm window: ✕ / رجوع / Esc
  const open = () => card().querySelector('[data-dk-open]').click();
  open(); assert.ok(pop() && pop().querySelector('[data-dk-x]'), 'confirm window with ✕ (rule 10)'); pop().querySelector('[data-dk-x]').click(); assert.equal(pop(), null);
  open(); pop().querySelector('[data-dk-cancel]').click(); assert.equal(pop(), null, '«رجوع»');
  open(); d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); assert.equal(pop(), null, 'Esc');
  assert.equal(calls.length, 0, 'nothing fetched yet');
  open(); const go = pop().querySelector('[data-dk-go]'); assert.equal(go.disabled, true, '«اعرض» waits for the checkbox');
  const sure = pop().querySelector('[data-dk-sure]'); sure.checked = true; sure.dispatchEvent(new w.Event('change')); assert.equal(go.disabled, false);
  go.click(); await tick(60);
  assert.deepEqual(calls, ['vezeeta-sms-key']);
  assert.equal(pop().querySelector('[data-dk-headers]').textContent, KEY); assert.match(pop().querySelector('[data-dk-url]').textContent, /vezeeta-sms-ingest$/);
  assert.deepEqual(qrs, [KEY], 'QR of the Headers line, drawn in the page'); assert.ok(pop().querySelector('[data-dk-qr] canvas'));
  pop().querySelector('[data-dk-copy="headers"]').click(); pop().querySelector('[data-dk-copy="url"]').click(); await tick();
  assert.deepEqual(copied, [KEY, 'https://api.swnwclinics.com/functions/v1/vezeeta-sms-ingest'], '«انسخ» ×2');
  assert.match(pop().querySelector('[data-dk-left]').textContent, /هيستخبى بعد (60|59) ثانية · فاضل لك النهارده 2 عرض/);
  assert.ok(!/[٠-٩]/.test(pop().textContent), 'English digits');
  pop().querySelector('[data-dk-x]').click(); assert.equal(pop(), null, '✕ hides the key'); assert.ok(!d.body.innerHTML.includes('a1a1a1'), 'the key is gone from the page');
  // the 60 seconds run out by themselves
  open(); const s2 = pop().querySelector('[data-dk-sure]'); s2.checked = true; s2.dispatchEvent(new w.Event('change')); pop().querySelector('[data-dk-go]').click(); await tick(60);
  assert.ok(pop().querySelector('[data-dk-headers]'));
  const realNow = Date.now; w.Date.now = Date.now = () => realNow() + 61000; await tick(1100); w.Date.now = Date.now = realNow;
  assert.equal(pop(), null, 'hidden after 60 seconds'); assert.ok(!d.body.innerHTML.includes('a1a1a1'));
  // the limit
  answer = { data: null, error: { context: { json: async () => ({ ok: false, error: 'اتعرض 3 مرات النهارده — جرّب بكرة' }) } } };
  open(); const s3 = pop().querySelector('[data-dk-sure]'); s3.checked = true; s3.dispatchEvent(new w.Event('change')); pop().querySelector('[data-dk-go]').click(); await tick(60);
  assert.equal(pop().querySelector('[data-dk-err]').textContent, 'اتعرض 3 مرات النهارده — جرّب بكرة'); assert.equal(pop().querySelector('[data-dk-headers]'), null);
  pop().querySelector('[data-dk-x]').click();
  assert.deepEqual(errors, []);
  console.log('PASS device keys (super admin): card only for the base super admin; confirm (checkbox, رجوع / ✕ / Esc); Headers + URL with «انسخ», QR in the page, 60 s then hidden, ✕ hides; limit message.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
