// ci:fast
// «مخزن الصرف» shows whether the supply is there (owner 2026-12-11, mig 20261211400000) — the real reception-store-stock.js in jsdom on
// the exact markup of the three screens («تنفيذ» lines editor, «تنفيذ الكل» session supplies, «مستلزمات الزيارة» → «إضافة مستلزم»):
//   - each store gets «✓ موجود (n)» / «⚠ مش كفاية (n)» / «✗ مش موجود», several supplies «✓ كله موجود» / «✗ ناقص <name>» / «✗ ناقص 2 صنف»;
//   - the line under the list: per supply in the chosen store, and where else it is; follows a changed quantity and a removed line;
//   - the chosen value never changes; only workspace + item ids are sent; if the function fails, the list is exactly as before;
//   - the three screens call the hook (guarded: nothing happens when the file is not loaded).
const { JSDOM } = require('jsdom'), fs = require('fs'), assert = require('node:assert/strict');
const SRC = fs.readFileSync('assets/js/reception/reception-store-stock.js', 'utf8');
for (const [f, hook] of [['assets/js/reception/reception-services.js', 'window.SSMPDStoreStock.execute(r,c)'],
  ['assets/js/reception/reception-execute-all.js', 'w.SSMPDStoreStock.executeAll(root,c)'],
  ['assets/js/reception/reception-visit-supplies.js', 'w.SSMPDStoreStock.visitSupply(root,c,']])
  assert.ok(fs.readFileSync(f, 'utf8').includes(hook), f + ' calls the hook');
assert.equal(JSON.parse(fs.readFileSync('assets/index/reception-store-stock.js.json', 'utf8')).src, 'assets/js/reception/reception-store-stock.js');
const STOCK = [{ item_id: 'GEL', location_id: 'L1', quantity: 90 }, { item_id: 'GEL', location_id: 'L2', quantity: 12 }, { item_id: 'CRM', location_id: 'L2', quantity: 2 }];
const STORES = '<option value="">اختر</option><option value="L1">فرعي مستلزمات تمريض</option><option value="L2">رئيسي أدوية</option><option value="L3">رئيسي أسنان</option>';
function page(html, fail) {
  const dom = new JSDOM('<main>' + html + '</main>', { url: 'https://reception.test', runScripts: 'outside-only' }), w = dom.window, calls = [];
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); if (fail) return Promise.resolve({ data: null, error: { message: 'function does not exist' } });
    return Promise.resolve({ data: STOCK.filter(x => a.p_items.includes(x.item_id)), error: null }); } } };
  w.eval(SRC);
  const q = s => w.document.querySelector(s), opts = s => [...q(s).options].map(o => o.textContent);
  const set = (s, v) => { const el = q(s); el.value = v; el.dispatchEvent(new w.Event('input', { bubbles: true })); el.dispatchEvent(new w.Event('change', { bubbles: true })); };
  return { w, q, opts, set, calls };
}
const wait = async (f, why) => { for (let n = 0; n < 200; n++) { if (f()) return; await new Promise(r => setTimeout(r, 10)); } throw Error('timeout ' + why); };
const C = { workspace: 'WS', data: { items: [{ id: 'GEL', name: 'جل تبريد' }, { id: 'CRM', name: 'كريم مهدئ' }] } };
(async () => {
  // ---- «تنفيذ»: two lines (جل 1, كريم 2)
  {
    const p = page('<form><label>مخزن الصرف<select name="location_id">' + STORES + '</select></label><fieldset><div data-rx-lines>' +
      ['GEL:1', 'CRM:2'].map(x => { const [i, n] = x.split(':'); return '<div class="rx-line-editor"><select data-field="item_id"><option value="GEL">جل تبريد — 10.00</option><option value="CRM">كريم مهدئ — 25.00</option></select><input data-field="quantity" type="number" value="' + n + '"><button type="button">إزالة</button></div>'; }).join('') +
      '</div></fieldset></form>');
    p.q('.rx-line-editor:nth-child(2) [data-field="item_id"]').value = 'CRM';
    p.w.SSMPDStoreStock.execute(p.q('form'), C);
    await wait(() => !p.q('[data-stk-box]').hidden, 'box');
    assert.deepEqual(JSON.parse(JSON.stringify(p.calls[0])), ['clinic_reception_store_stock', { p_workspace: 'WS', p_items: ['GEL', 'CRM'] }], 'only workspace + item ids');
    assert.deepEqual(p.opts('[name="location_id"]'), ['اختر', 'فرعي مستلزمات تمريض — ✗ ناقص كريم مهدئ', 'رئيسي أدوية — ✓ كله موجود', 'رئيسي أسنان — ✗ ناقص 2 صنف']);
    assert.match(p.q('[data-stk-box]').textContent, /المستلزمات موجودة فين.*جل تبريد — موجود في «فرعي مستلزمات تمريض» \(90\)، «رئيسي أدوية» \(12\).*كريم مهدئ — موجود في «رئيسي أدوية» \(2\)/);
    p.set('[name="location_id"]', 'L1');
    assert.equal(p.q('[name="location_id"]').value, 'L1', 'the chosen store stays');
    assert.equal(p.q('[data-stk-box]').getAttribute('data-stk-state'), 'short');
    assert.match(p.q('[data-stk-box]').textContent, /✓ جل تبريد — موجود هنا \(90\)/);
    assert.match(p.q('[data-stk-box]').textContent, /✗ كريم مهدئ — مش موجود هنا — موجود في «رئيسي أدوية» \(2\)/);
    p.set('[name="location_id"]', 'L2');
    assert.equal(p.q('[data-stk-box]').getAttribute('data-stk-state'), 'ok');
    // more cream than there is → «مش كفاية»
    p.set('.rx-line-editor:nth-child(2) [data-field="quantity"]', '5');
    await wait(() => /مش كفاية هنا/.test(p.q('[data-stk-box]').textContent), 'quantity followed');
    assert.match(p.q('[data-stk-box]').textContent, /⚠ كريم مهدئ — مش كفاية هنا: 2 من 5/);
    assert.equal(p.opts('[name="location_id"]')[2], 'رئيسي أدوية — ✗ ناقص كريم مهدئ');
    // the cream line removed («إزالة») → only the gel
    p.q('.rx-line-editor:nth-child(2)').remove();
    await wait(() => /✓ موجود \(12\)/.test(p.opts('[name="location_id"]')[2]), 'removed line followed');
    assert.deepEqual(p.opts('[name="location_id"]'), ['اختر', 'فرعي مستلزمات تمريض — ✓ موجود (90)', 'رئيسي أدوية — ✓ موجود (12)', 'رئيسي أسنان — ✗ مش موجود']);
    // «بدون مستلزمات» (all lines gone) → the list back to plain names, the line hidden
    p.q('[data-rx-lines]').innerHTML = '';
    await wait(() => p.q('[data-stk-box]').hidden, 'no supplies');
    assert.deepEqual(p.opts('[name="location_id"]'), ['اختر', 'فرعي مستلزمات تمريض', 'رئيسي أدوية', 'رئيسي أسنان']);
    assert.equal(p.q('[name="location_id"]').value, 'L2');
  }
  // ---- «تنفيذ الكل»: session supplies
  {
    const p = page('<form><label>مخزن الصرف<select name="location_id">' + STORES + '</select></label><div data-xall-mats><div data-xall-mat="GEL"><span>جل تبريد</span><input data-xall-qtyin value="15"></div></div></form>');
    p.w.SSMPDStoreStock.executeAll(p.q('form'), C);
    await wait(() => !p.q('[data-stk-box]').hidden, 'box');
    assert.deepEqual(p.opts('[name="location_id"]'), ['اختر', 'فرعي مستلزمات تمريض — ✓ موجود (90)', 'رئيسي أدوية — ⚠ مش كفاية (12)', 'رئيسي أسنان — ✗ مش موجود']);
    p.set('[name="location_id"]', 'L3');
    assert.match(p.q('[data-stk-box]').textContent, /✗ جل تبريد — مش موجود هنا — موجود في «فرعي مستلزمات تمريض» \(90\)/);
  }
  // ---- «مستلزمات الزيارة» → «إضافة مستلزم»
  {
    const p = page('<div data-vs-root><fieldset data-vs-add><label>المستلزم<select data-vs-item><option value="">اختار المستلزم</option><option value="CRM">كريم مهدئ — بيتحاسب 25.00 ج</option></select></label><label>المخزن<select data-vs-loc>' + STORES + '</select></label><label>الكمية<input data-vs-qty type="number" value="1"></label></fieldset></div>');
    p.w.SSMPDStoreStock.visitSupply(p.q('[data-vs-root]'), C, [{ id: 'CRM', name: 'كريم مهدئ' }]);
    await new Promise(r => setTimeout(r, 50));
    assert.ok(p.q('[data-stk-box]').hidden, 'no item picked yet → nothing'); assert.equal(p.calls.length, 0);
    p.set('[data-vs-item]', 'CRM');
    await wait(() => !p.q('[data-stk-box]').hidden, 'box');
    assert.deepEqual(p.opts('[data-vs-loc]'), ['اختر', 'فرعي مستلزمات تمريض — ✗ مش موجود', 'رئيسي أدوية — ✓ موجود (2)', 'رئيسي أسنان — ✗ مش موجود']);
    p.set('[data-vs-loc]', 'L2'); assert.match(p.q('[data-stk-box]').textContent, /✓ كريم مهدئ — موجود هنا \(2\)/);
  }
  // ---- the function missing / failing → the list exactly as before
  {
    const p = page('<form><label>مخزن الصرف<select name="location_id">' + STORES + '</select></label><div data-xall-mats><div data-xall-mat="GEL"><input data-xall-qtyin value="1"></div></div></form>', true);
    p.w.SSMPDStoreStock.executeAll(p.q('form'), C);
    await wait(() => p.calls.length, 'asked'); await new Promise(r => setTimeout(r, 30));
    assert.deepEqual(p.opts('[name="location_id"]'), ['اختر', 'فرعي مستلزمات تمريض', 'رئيسي أدوية', 'رئيسي أسنان']); assert.ok(p.q('[data-stk-box]').hidden);
  }
  console.log('PASS reception store stock (DOM): state beside every store, line under the list, follows quantity / removed lines, value kept, ids only, silent on failure, hooked in 3 screens.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
