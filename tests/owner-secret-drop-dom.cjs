// ci:fast
// «إدخال مفتاح سري» (20261216600000): the real assets/js/owner-secret-drop.js with a mocked server (rule 9: super admin is the only role
// that sees it, in the live workspace). Every button is clicked: the card in «لوحة التحكم» (and re-added after the panel is redrawn),
// ✕ / Esc / the back arrow / a click outside, «حفظ» (bad value → message and NO server call; good FAKE value → one call
// owner_secret_drop(p_name, p_value), «اتحفظ — البصمة: xxxxxxxx», field emptied; server refusal shown). The value is never in the page
// (field emptied at send, on close; never in the message); the field is a password field with autocomplete off and no reveal button.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const sleep = ms => new Promise(r => setTimeout(r, ms));
const SRC = fs.readFileSync('assets/js/owner-secret-drop.js', 'utf8');
const FAKE = 'sk-ant-test-' + 'x'.repeat(90);
function mk(o) {
  const dom = new JSDOM('<body><div id="tab-admin"><div class="aw-workspace"><section class="aw-home"><div class="aw-home-grid"><button class="aw-section-card">المستخدمون</button></div></section></div></div></body>',
    { url: 'https://x.test/', runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, calls = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: o.role, roles: o.roles || [o.role] } };
  w.SSMPDDb = { client: { rpc: (n, a) => { calls.push([n, a]); return Promise.resolve(o.reply ? o.reply(a) : { data: { ok: true, name: a.p_name, fp: '1a2b3c4d', stored_at: '2026-12-16T16:00:00Z' }, error: null }); } } };
  w.eval(SRC);
  return { w, D: w.document, calls };
}
const type = (w, el, v) => { el.value = v; el.dispatchEvent(new w.Event('input', { bubbles: true })); };
(async () => {
  // 1. not a super admin: no card, open() refuses
  for (const role of ['reception', 'general_manager', 'financial_manager']) {
    const { w, D } = mk({ role }); await sleep(20);
    assert.equal(D.querySelector('[data-secret-drop-card]'), null, 'no card for ' + role);
    assert.equal(w.SSMPDSecretDrop.open(), false, 'open refused for ' + role);
    assert.equal(D.querySelector('[data-sd-pop]'), null, 'no window for ' + role);
  }
  // 2. super admin: the card, the window, ✕ / Esc / back / outside
  let t = mk({ role: 'super_admin' }); let { w, D, calls } = t; await sleep(20);
  let card = D.querySelector('.aw-home-grid [data-secret-drop-card]'); assert.ok(card, 'card in the control panel');
  assert.match(card.textContent, /إدخال مفتاح سري/);
  const pop = () => D.querySelector('[data-sd-pop]');
  for (const how of ['close', 'esc', 'back', 'outside']) {
    card.click(); await sleep(5); assert.equal(pop().hidden, false, 'opens (' + how + ')');
    const f = D.querySelector('[data-sd-value]'); type(w, f, FAKE);
    if (how === 'close') D.querySelector('[data-sd-close]').click();
    if (how === 'back') D.querySelector('[data-sd-back]').click();
    if (how === 'outside') pop().dispatchEvent(new w.MouseEvent('click', { bubbles: true }));
    if (how === 'esc') f.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    await sleep(5); assert.equal(pop().hidden, true, 'closed by ' + how); assert.equal(f.value, '', 'field emptied on close (' + how + ')');
  }
  assert.equal(calls.length, 0, 'closing never calls the server');
  // 3. the form: one choice, password field, no reveal
  card.click(); await sleep(5);
  const sel = D.querySelector('[data-sd-name]'); assert.deepEqual([...sel.options].map(o => [o.value, o.textContent]), [['ANTHROPIC_API_KEY', 'مفتاح Anthropic (الذكاء الاصطناعي)'], ['META_APP_SECRET', 'المفتاح السري لتطبيق ميتا (فيسبوك)']]);
  const f = D.querySelector('[data-sd-value]'); assert.equal(f.type, 'password'); assert.equal(f.getAttribute('autocomplete'), 'off');
  assert.equal(D.querySelectorAll('.sd-panel button').length, 3, 'only back, ✕ and «حفظ» (no reveal button)');
  assert.ok(D.querySelector('[data-sd-close]') && D.querySelector('[data-sd-back]'), '✕ and back (rule 10)');
  // 4. bad values: message, no server call
  for (const [v, re] of [['', /الصق المفتاح/], ['sk-xyz-' + 'x'.repeat(90), /sk-ant-/], ['sk-ant-test ' + 'x'.repeat(90), /مسافة/], ['sk-ant-short', /طول المفتاح/]]) {
    type(w, f, v); D.querySelector('[data-sd-save]').click(); await sleep(5);
    assert.match(D.querySelector('[data-sd-msg]').textContent, re, 'message for ' + JSON.stringify(v.slice(0, 12)));
  }
  assert.equal(calls.length, 0, 'bad values never reach the server');
  // 5. good FAKE value: one call, fingerprint, field emptied, value nowhere in the page
  type(w, f, FAKE); D.querySelector('[data-sd-save]').click();
  assert.equal(f.value, '', 'field emptied as soon as it is sent');
  await sleep(10);
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [['owner_secret_drop', { p_name: 'ANTHROPIC_API_KEY', p_value: FAKE }]], 'one call with name + value');
  assert.equal(D.querySelector('[data-sd-msg]').textContent, 'اتحفظ — البصمة: 1a2b3c4d');
  assert.ok(!D.documentElement.outerHTML.includes('sk-ant-test'), 'the value is nowhere in the page');
  // 5b. META_APP_SECRET: the hint changes, only 32 lowercase hex is sent, one call owner_secret_drop('META_APP_SECRET', …)
  const HEX = 'ab12'.repeat(8); calls.length = 0;
  sel.value = 'META_APP_SECRET'; sel.dispatchEvent(new w.Event('change', { bubbles: true }));
  assert.match(D.querySelector('[data-sd-hint]').textContent, /App Settings → Basic → App secret → Show/, 'hint for the Meta secret');
  for (const [v, re] of [['', /الصق المفتاح/], [HEX.slice(0, 31), /32 حرف/], [HEX.toUpperCase(), /32 حرف/], [HEX.slice(0, 31) + ' ', /مسافة/], [FAKE, /32 حرف/]]) {
    type(w, f, v); D.querySelector('[data-sd-save]').click(); await sleep(5);
    assert.match(D.querySelector('[data-sd-msg]').textContent, re, 'meta message for ' + JSON.stringify(v.slice(0, 12)));
  }
  assert.equal(calls.length, 0, 'bad Meta values never reach the server');
  type(w, f, HEX); D.querySelector('[data-sd-save]').click(); await sleep(10);
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [['owner_secret_drop', { p_name: 'META_APP_SECRET', p_value: HEX }]], 'one call for the Meta secret');
  assert.equal(f.value, '', 'field emptied'); assert.ok(!D.documentElement.outerHTML.includes(HEX), 'Meta value nowhere in the page');
  sel.value = 'ANTHROPIC_API_KEY'; sel.dispatchEvent(new w.Event('change', { bubbles: true })); assert.equal(D.querySelector('[data-sd-hint]').hidden, true, 'hint hidden for Anthropic');
  // 6. server refusal shown (value never echoed); Enter also saves
  t = mk({ role: 'super_admin', reply: () => ({ data: null, error: { message: 'إدخال المفاتيح السرية للسوبر أدمن بس ' + FAKE } }) }); ({ w, D, calls } = t); await sleep(20);
  D.querySelector('[data-secret-drop-card]').click(); await sleep(5);
  const f2 = D.querySelector('[data-sd-value]'); type(w, f2, FAKE);
  f2.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); await sleep(10);
  assert.equal(calls.length, 1, 'Enter saves');
  assert.match(D.querySelector('[data-sd-msg]').textContent, /للسوبر أدمن بس/, 'server words shown');
  assert.ok(!D.documentElement.outerHTML.includes('sk-ant-test'), 'value not echoed even if the server echoed it');
  // 7. a reply without a fingerprint is not reported as saved
  t = mk({ role: 'super_admin', reply: () => ({ data: { ok: true }, error: null }) }); ({ w, D } = t); await sleep(20);
  D.querySelector('[data-secret-drop-card]').click(); await sleep(5);
  type(w, D.querySelector('[data-sd-value]'), FAKE); D.querySelector('[data-sd-save]').click(); await sleep(10);
  assert.match(D.querySelector('[data-sd-msg]').textContent, /ما ردّش بالبصمة/);
  // 8. the control panel is redrawn → the card comes back
  D.querySelector('.aw-workspace').innerHTML = '<section class="aw-home"><div class="aw-home-grid"></div></section>';
  await sleep(40);
  assert.ok(D.querySelector('.aw-home-grid [data-secret-drop-card]'), 'card re-added after redraw');
  console.log('owner-secret-drop-dom: ok');
})().catch(e => { console.error(e); process.exit(1); });
