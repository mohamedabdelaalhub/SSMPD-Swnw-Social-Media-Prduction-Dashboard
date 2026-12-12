// ci:fast
// Click counts under the usage-ranked buttons (owner 2026-12-04 «عدد الضغطات يظهر لي وللسوبر ادمن، ماشي موافق»), jsdom.
// Real reception-card-top.js builds the card buttons; real usage-counts.js decorates them.
//  * super_admin: ONE ui_usage_counts call with the heatmap keys of every visible usage-ranked button (card top + «⋯ المزيد» + nursing),
//    «N ضغطة» under each (English digits, 0 when never pressed), the buttons themselves unchanged and still clickable.
//  * reception / nursing / general_manager: no request at all and nothing drawn.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const ROOT = path.join(__dirname, '..');
const CARD = fs.readFileSync(path.join(ROOT, 'assets/js/reception/reception-card-top.js'), 'utf8');
const UC = fs.readFileSync(path.join(ROOT, 'assets/js/usage-counts.js'), 'utf8');
const sleep = ms => new Promise(r => setTimeout(r, ms));
function btn(a, t) { return '<button type="button" class="btn" data-rx-action="' + a + '" data-id="ap1">' + t + '</button>'; }
async function run(role) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><article class="rx-tl-card"><footer id="f"></footer></article><div id="nh"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, calls = [];
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role } };
  w.SSMPDRoles = { hasRole: (a, r) => a.role === r };
  w.SSMPDDb = { client: { rpc: (name, args) => { calls.push([name, JSON.parse(JSON.stringify(args))]); return Promise.resolve({ data: { 'rxAction:confirm': 1234, 'rxAction:no_show': 5, 'nhAction:vitals': 77 }, error: null }); } } };
  w.eval(CARD); w.eval(UC);
  const more = '<details class="rx-tl-more"><summary aria-label="إجراءات أخرى">⋯</summary><div>' + btn('confirm', 'تأكيد الحجز') + btn('no_answer', 'لم يرد') + btn('reschedule', 'تعديل الحجز') + btn('no_show', 'لم يحضر') + btn('edit-patient', 'ملف المريض') + '</div></details>';
  const sp = w.SSMPDRxCardTop.split(more, { status: 'booked', confirmed_at: null });
  w.document.getElementById('f').innerHTML = sp.top + sp.more;
  w.document.getElementById('nh').innerHTML = '<button type="button" class="nh-act" data-nd="nh" data-act="vitals" data-nh-action="vitals"><b>العلامات الحيوية</b></button>';
  await sleep(400);
  let clicked = 0; w.document.addEventListener('click', e => { if (e.target.closest('[data-rx-action="confirm"]')) clicked++; });
  w.document.querySelector('.rx-top-btn[data-rx-action="confirm"]').click();
  return { w, calls, clicked };
}
(async () => {
  const sa = await run('super_admin');
  assert.equal(sa.calls.length, 1, 'one request');
  assert.equal(sa.calls[0][0], 'ui_usage_counts');
  assert.deepEqual(sa.calls[0][1].p_elements.sort(), ['nhAction:vitals', 'rxAction:confirm', 'rxAction:edit-patient', 'rxAction:no_answer', 'rxAction:no_show', 'rxAction:reschedule']);
  assert.equal(sa.calls[0][1].p_days, 30);
  const n = sel => { const s = sa.w.document.querySelector(sel + ' [data-uc]'); return s && s.textContent; };
  assert.equal(n('.rx-top-btn[data-rx-action="confirm"]'), '1,234 ضغطة', 'top button count, English digits');
  assert.equal(n('.rx-top-btn[data-rx-action="reschedule"]'), '0 ضغطة', 'never pressed = 0');
  assert.equal(n('.rx-tl-rest [data-rx-action="no_show"]'), '5 ضغطة', 'inside «⋯ المزيد»');
  assert.equal(n('[data-nh-action="vitals"]'), '77 ضغطة', 'nursing button');
  assert.match(sa.w.document.querySelector('[data-uc]').title, /للمالك والسوبر أدمن بس/);
  assert.equal(sa.clicked, 1, 'button still works');
  assert.equal(sa.w.document.querySelectorAll('.rx-top-btn').length, 3, 'same 3 buttons out front');
  for (const role of ['reception', 'nursing', 'general_manager', 'head_nursing']) {
    const o = await run(role);
    assert.equal(o.calls.length, 0, 'no request for ' + role);
    assert.equal(o.w.document.querySelectorAll('[data-uc]').length, 0, 'nothing drawn for ' + role);
    assert.equal(o.clicked, 1);
  }
  console.log('PASS usage counts: super_admin sees «N ضغطة» (one ui_usage_counts call, heatmap keys of card top + «⋯ المزيد» + nursing, 0 when never pressed, English digits, buttons unchanged); reception / nursing / GM / head nursing: no request, nothing shown.');
})().catch(e => { console.error(e); process.exit(1); });
