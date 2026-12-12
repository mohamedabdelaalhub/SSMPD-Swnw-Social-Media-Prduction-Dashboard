// ci:fast
// «خامات التجميل» card (assets/js/inventory/inventory-beauty-supplies.js, migration 20261209400000, help home-beauty-supplies): mounted by
// personal-home.js into [data-beauty-supplies]; shown only when public.beauty_supplies_card() says doctor; «قرب يخلص» →
// beauty_supplies_report(item,'low'); «خلص» → confirm window with ✕ / رجوع / Esc → «أيوه خلص» → beauty_supplies_report(item,'empty');
// type-to-search (Arabic folded) when the list is long; English digits only; a server refusal shows the message and re-enables.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 15) => new Promise(r => setTimeout(r, ms));
const home = fs.readFileSync('assets/js/personal-home.js', 'utf8'), html = fs.readFileSync('index.html', 'utf8');
assert.ok(home.includes('<div data-beauty-supplies hidden></div>') && home.includes('window.SSMPDBeautySupplies.mountHome(root,admin)'), 'home slot + mount call');
assert.ok(html.indexOf('assets/js/inventory/inventory-beauty-supplies.js?v=') > html.indexOf('assets/js/personal-home.js?v='), 'loads after personal-home.js');
assert.ok(html.includes('assets/css/inventory-beauty-supplies.css?v=') && html.indexOf('assets/css/inventory-beauty-supplies.css?v=') > html.indexOf('assets/css/swnw-calm.css?v='), 'css after swnw-calm');
assert.ok(fs.existsSync('assets/help/articles/home-beauty-supplies.json'), 'help article');
const item = (id, name, remaining, extra) => Object.assign({ id, name, unit: 'ml', pack: 250, pack_unit: 'عبوة', minimum: 50, remaining, supplier: 'lenos', request: null, alert: false }, extra || {});
const LIST = [item('i1', 'GEL CARBOXY 1', 250), item('i2', 'GEL CARBOXY 2', 40), item('i3', 'اكني بيل', 0, { request: { id: 'r3', status: 'pending' }, alert: true }),
  item('i4', 'الجا انزيم', 120), item('i5', 'جيسنر لينوس', 250), item('i6', 'سالسيلك 10', 250), item('i7', 'غسول فوم', 250), item('i8', 'محلول نضارة', 1250.5)];
(async () => {
  const run = async (card, fn) => {
    const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><div id="root"><div data-beauty-supplies hidden></div></div></body></html>', { runScripts: 'outside-only', url: 'https://example.test/' });
    const w = dom.window, d = w.document, calls = [], toasts = []; let refuse = null;
    w.SSMPDToast = { show: (m, k) => toasts.push([m, k]) };
    w.SSMPDDb = { client: { rpc: (name, args) => { calls.push([name, JSON.parse(JSON.stringify(args || {}))]);
      if (name === 'beauty_supplies_card') return Promise.resolve({ data: JSON.parse(JSON.stringify(card)) });
      if (name === 'beauty_supplies_report') { if (refuse) return Promise.resolve({ error: { message: refuse, code: '42501' } });
        return Promise.resolve({ data: { request_id: 'r1', request_created: args.p_action === 'low', alert_created: true, supplier: 'lenos', consumed: args.p_action === 'empty' ? 250 : 0, remaining: 0 } }); }
      return Promise.resolve({ error: { message: 'unexpected ' + name } }); } } };
    w.eval(fs.readFileSync('assets/js/inventory/inventory-beauty-supplies.js', 'utf8'));
    await w.SSMPDBeautySupplies.mountHome(d.getElementById('root'), { id: 'dr', role: 'sono_doctor' }); await tick();
    await fn({ w, d, calls, toasts, slot: d.querySelector('[data-beauty-supplies]'), refuse: (m) => { refuse = m; } });
  };
  // the doctor
  await run({ allowed: true, doctor: true, category: 'خامات التجميل', items: LIST }, async ({ w, d, calls, toasts, slot, refuse }) => {
    assert.equal(slot.hidden, false); assert.ok(slot.querySelector('.bsc.calm'), 'Swnw Calm root');
    assert.equal(slot.querySelectorAll('[data-bsc-row]').length, 8);
    assert.match(slot.querySelector('[data-bsc-row="i1"]').textContent, /250 ml/);
    assert.match(slot.querySelector('[data-bsc-row="i8"]').textContent, /1,250\.5 ml/);
    assert.doesNotMatch(slot.textContent, /[٠-٩]/, 'English digits only');
    assert.match(slot.querySelector('[data-bsc-row="i2"] .calm-status').textContent, /تحت الحد/);
    assert.match(slot.querySelector('[data-bsc-row="i3"] .calm-status').textContent, /خلص/);
    assert.ok(slot.querySelector('[data-bsc-empty="i3"]').disabled, 'nothing left: «خلص» disabled');
    assert.match(slot.querySelector('[data-bsc-row="i3"]').textContent, /فيه طلب شراء مفتوح من lenos/);
    // search (Arabic folding: «الجا» / «انزيم» typed as «إنزيم»)
    const q = slot.querySelector('[data-bsc-q]'); assert.ok(q, 'type-to-search on a long list');
    q.value = 'إنزيم'; q.dispatchEvent(new w.Event('input', { bubbles: true }));
    assert.deepEqual([...slot.querySelectorAll('[data-bsc-row]')].filter(r => !r.hidden).map(r => r.dataset.bscRow), ['i4']);
    q.value = 'zzz'; q.dispatchEvent(new w.Event('input', { bubbles: true })); assert.equal(slot.querySelector('[data-bsc-none]').hidden, false);
    q.value = ''; q.dispatchEvent(new w.Event('input', { bubbles: true })); assert.equal([...slot.querySelectorAll('[data-bsc-row]')].filter(r => !r.hidden).length, 8);
    // «قرب يخلص»
    calls.length = 0; slot.querySelector('[data-bsc-low="i1"]').click(); await tick();
    assert.deepEqual(calls[0], ['beauty_supplies_report', { p_item: 'i1', p_action: 'low' }]);
    assert.equal(calls[1][0], 'beauty_supplies_card', 'refreshes the card');
    assert.match(toasts.pop()[0], /قرب يخلص.*طلب شراء عبوة من lenos/);
    // «خلص» → window with ✕ (closes, nothing sent) / رجوع / Esc / «أيوه خلص»
    calls.length = 0; slot.querySelector('[data-bsc-empty="i1"]').click(); await tick();
    let dlg = d.querySelector('[data-bsc-confirm] [role="dialog"]'); assert.ok(dlg); assert.match(dlg.textContent, /GEL CARBOXY 1/); assert.match(dlg.textContent, /250 ml/);
    dlg.querySelector('.bsc-x[data-bsc-close]').click(); assert.equal(d.querySelector('[data-bsc-confirm]'), null, '✕ closes'); assert.equal(calls.length, 0);
    slot.querySelector('[data-bsc-empty="i1"]').click(); await tick(); d.querySelector('.bsc-dacts [data-bsc-close]').click(); assert.equal(d.querySelector('[data-bsc-confirm]'), null, 'رجوع closes');
    slot.querySelector('[data-bsc-empty="i1"]').click(); await tick(); d.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert.equal(d.querySelector('[data-bsc-confirm]'), null, 'Esc closes');
    assert.equal(calls.length, 0);
    slot.querySelector('[data-bsc-empty="i1"]').click(); await tick(); d.querySelector('[data-bsc-yes]').click(); await tick();
    assert.deepEqual(calls[0], ['beauty_supplies_report', { p_item: 'i1', p_action: 'empty' }]);
    assert.equal(d.querySelector('[data-bsc-confirm]'), null, 'closes after saving');
    assert.match(toasts.pop()[0], /خلص \(250 ml استهلاك\)/);
    // refusal
    refuse('خامات التجميل للدكتورة المسؤولة أو مسؤول المخزن بس'); const b = slot.querySelector('[data-bsc-low="i4"]'); b.click(); await tick();
    assert.deepEqual(toasts.pop(), ['خامات التجميل للدكتورة المسؤولة أو مسؤول المخزن بس', 'error']); assert.equal(b.disabled, false);
  });
  // a short list: no search box
  await run({ allowed: true, doctor: true, items: LIST.slice(0, 3) }, async ({ slot }) => { assert.equal(slot.hidden, false); assert.equal(slot.querySelector('[data-bsc-q]'), null); });
  // inventory staff (allowed, not the doctor) and everyone else: no card
  for (const c of [{ allowed: true, doctor: false, items: LIST }, { allowed: false, doctor: false, items: [] }])
    await run(c, async ({ slot }) => { assert.equal(slot.hidden, true); assert.equal(slot.innerHTML, ''); });
  console.log('PASS beauty supplies card DOM: doctor only, ml left + status, «قرب يخلص» → report low, «خلص» → window (✕ / رجوع / Esc) → report empty, search, refusal, English digits.');
})().catch(e => { console.error(e); process.exit(1); });
