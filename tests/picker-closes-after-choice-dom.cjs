// ci:fast
// Owner 2026-12-13 (reception meeting, «إضافة خدمة»): after choosing a service the open list stayed open over the rest of the form.
// Now — for the service picker (service-select-search.js) and every other big list (select-search.js) — the open list closes and the
// select shows the choice in its box: click (change) / Enter / one match / leaving the list / Esc. Arrow keys still walk the open list.
// The form still sends the chosen value; the search text and its matches stay.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = () => new Promise(r => setTimeout(r, 80));
(async () => {
  for (const kind of ['service', 'any']) {
    const dom = new JSDOM('<!doctype html><body></body>', { runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, d = w.document;
    w.eval(fs.readFileSync(kind === 'service' ? 'assets/js/reception/service-select-search.js' : 'assets/js/select-search.js', 'utf8'));
    const name = kind === 'service' ? 'service_id' : 'invoice_id', qSel = kind === 'service' ? '[data-sss-q]' : '[data-ss-q]';
    const opts = []; for (let i = 0; i < 40; i++) opts.push('<option value="v' + i + '" data-code="C' + i + '">خدمة تجريبية ' + i + '</option>');
    const form = d.createElement('form'); form.innerHTML = '<label>الاختيار<select name="' + name + '" required><option value="">اختر</option>' + opts.join('') + '</select></label><label>الطبيب<select name="provider_id"><option>د</option></select></label>';
    d.body.appendChild(form); await tick();
    const sel = form.elements[name], q = form.querySelector(qSel); assert.ok(q, kind + ': search box');
    const type = v => { q.value = v; q.dispatchEvent(new w.Event('input')); };
    const key = (el, k) => el.dispatchEvent(new w.KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true }));
    const open = () => sel.hasAttribute('size');
    // several matches → open list
    type('تجريبية 1'); assert.ok(open(), kind + ': several matches → open list');
    // arrow keys walk the open list (change fires) without closing it
    sel.focus(); key(sel, 'ArrowDown'); sel.value = 'v12'; sel.dispatchEvent(new w.Event('change', { bubbles: true }));
    assert.ok(open(), kind + ': arrow keys keep it open');
    // Enter on the open list → closes, shows the choice
    key(sel, 'Enter'); assert.equal(open(), false, kind + ': Enter closes'); assert.equal(sel.value, 'v12');
    assert.match(sel.parentNode.querySelector('small').textContent, /اخترت: خدمة تجريبية 12/);
    // click a row (change without a recent arrow key) → closes
    type('تجريبية 2'); assert.ok(open()); await new Promise(r => setTimeout(r, 350));
    sel.value = 'v21'; sel.dispatchEvent(new w.Event('change', { bubbles: true }));
    assert.equal(open(), false, kind + ': a click on a row closes the list'); assert.equal(sel.value, 'v21');
    assert.equal(new w.FormData(form).get(name), 'v21', kind + ': the form sends the choice');
    assert.equal(q.value, 'تجريبية 2', kind + ': the search text stays');
    // one match → chosen + closed
    type('تجريبية 33'); assert.equal(sel.value, 'v33'); assert.equal(open(), false, kind + ': one match → chosen and closed');
    // leaving the list closes it
    type('تجريبية 3'); assert.ok(open()); sel.value = 'v30'; sel.dispatchEvent(new w.Event('blur')); assert.equal(open(), false, kind + ': leaving the list closes it');
    // Esc on the open list closes it (and does not bubble to close the window)
    type('تجريبية 1'); assert.ok(open()); let bubbled = false; d.addEventListener('keydown', e => { if (e.key === 'Escape') bubbled = true; });
    key(sel, 'Escape'); assert.equal(open(), false, kind + ': Esc closes the list'); assert.equal(bubbled, false, kind + ': Esc stays in the list');
    // clearing the search brings the full list back
    type(''); assert.equal(Array.from(sel.options).filter(o => o.value).length, 40, kind + ': cleared → full list');
  }
  console.log('PASS pickers close after a choice: click / Enter / one match / blur / Esc close the open list and show the choice; arrows keep it open; value sent.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
