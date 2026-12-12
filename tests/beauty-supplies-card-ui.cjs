// «خامات التجميل» in the browser (Playwright, real personal-home.js + inventory-beauty-supplies.js + Swnw Calm CSS, RPCs mocked like
// public.beauty_supplies_card / beauty_supplies_report of 20261209400000 — the real ones are proven in beauty-supplies-card-sql.cjs
// and the live dry-run tests/beauty-supplies-card-live-rollback.sql). At 1280 and 390, as Dr. Khuloud (sono_doctor): the card is on
// her home, «قرب يخلص» and «خلص» (window with ✕, then «أيوه خلص») call the right RPC and the card refreshes; no sideways scroll, English
// digits. As reception (a non-doctor) the home has no card and nothing is called besides the read.
// BSC_SHOTS=<dir> saves screenshots (deviceScaleFactor 2); BSC_PREVIEW=<file> writes a standalone preview for layout-check.cjs.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const ITEMS = [['GEL CARBOXY 1', 250], ['GEL CARBOXY 2', 250], ['اكني بيل', 250], ['الجا انزيم', 120], ['جيسنر لينوس', 250], ['سالسيلك 10', 40],
  ['غسول فوم', 250], ['محلول نضارة', 250], ['مون لايت', 0], ['ميزو هير البوستر', 250]].map(([name, remaining], i) => ({ id: 'i' + (i + 1), name, unit: 'ml', pack: 250, pack_unit: 'عبوة', minimum: 50, remaining, supplier: 'lenos', request: remaining < 50 ? { id: 'r' + i, status: 'pending' } : null, alert: remaining < 50 }));
const mock = (admin, base) => `<script>window.calls=[];window.toasts=[];window.SSMPDToast={show:(m,k)=>toasts.push([m,k])};
window.SSMPDAuth={currentAdmin:${JSON.stringify(admin)}};
window.SSMPDRoles={hasRole:(a,r)=>a.role===r,hasAnyRole:(a,rs)=>rs.includes(a.role),canSeeTab:(a,t)=>['patients','tasks'].includes(t),label:r=>r,labelAll:()=>${JSON.stringify(admin.role)}};
window.items=${JSON.stringify(ITEMS)};
window.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a]);const dr=SSMPDAuth.currentAdmin.role==='sono_doctor';
 if(n==='beauty_supplies_card')return {data:dr?{allowed:true,doctor:true,category:'خامات التجميل',items:structuredClone(items)}:{allowed:false,doctor:false,items:[]}};
 if(n==='beauty_supplies_report'){if(!dr)return {error:{code:'42501',message:'خامات التجميل للدكتورة المسؤولة أو مسؤول المخزن بس'}};const it=items.find(x=>x.id===a.p_item);let used=0;
   if(a.p_action==='empty'){used=it.remaining;it.remaining=0;}const made=!it.request;if(made)it.request={id:'new-'+it.id,status:'pending'};it.alert=true;
   return {data:{request_id:it.request.id,request_created:made,alert_created:true,supplier:'lenos',consumed:used,remaining:it.remaining}};}
 if(n==='personal_home_inbox')return {data:{notices:[],unread:0}};if(n==='personal_home_rating_queue')return {data:[]};
 if(n==='operations_home_snapshot'||n==='personal_home_snapshot')return {data:{generated_at:new Date().toISOString(),tasks:{open:0,late:0,review:0,team_open:0,team_late:0,blocked:0,mine:[],reviews:[],team:[]},content:null,supplies:[]}};
 return {data:null};}}};</script>`;
const page = (admin, base) => `<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
${['styles', 'dashboard-theme', 'personal-home', 'swnw-calm', 'inventory-beauty-supplies'].map(f => `<link rel="stylesheet" href="${base}assets/css/${f}.css">`).join('')}</head>
<body><main id="view-container"></main>${mock(admin, base)}<script src="${base}assets/js/latin-digits.js"></script><script src="${base}assets/js/personal-home.js"></script><script src="${base}assets/js/inventory/inventory-beauty-supplies.js"></script>
<script>SSMPDPersonalHome.render(document.getElementById('view-container'));</script></body></html>`;
const DR = { id: '350078a9-50c6-48cf-878b-b7bbc8d4f979', name: 'د. خلود شلتوت', role: 'sono_doctor' }, REC = { id: 'rec', name: 'موظفة استقبال', role: 'reception' };
if (process.env.BSC_PREVIEW) fs.writeFileSync(process.env.BSC_PREVIEW, page(DR, 'file://' + root + '/'));
const SHOTS = process.env.BSC_SHOTS || null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
async function open(browser, width, admin) {
  const p = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [];
  p.on('pageerror', e => errors.push(e.message));
  await p.route('https://bsc.test/**', r => { const u = new URL(r.request().url()); return u.pathname === '/' ? r.fulfill({ contentType: 'text/html', body: page(admin, '/') }) : r.fulfill({ path: path.join(root, u.pathname) }); });
  await p.goto('https://bsc.test/'); return { p, errors };
}
(async () => {
  const exe = fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      // Dr. Khuloud
      const { p, errors } = await open(browser, width, DR);
      await p.locator('[data-bsc] [data-bsc-row]').first().waitFor();
      assert.equal(await p.locator('[data-bsc-row]').count(), 10);
      assert.equal(await p.locator('[data-bsc-q]').count(), 1, 'search on 10 items');
      assert.match(await p.locator('[data-bsc-row="i4"]').innerText(), /120 ml/);
      assert.ok(await p.locator('[data-bsc-empty="i9"]').isDisabled(), 'nothing left → «خلص» disabled');
      assert(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no sideways scroll ' + width);
      assert.doesNotMatch(await p.locator('[data-bsc]').innerText(), /[٠-٩]/);
      if (SHOTS) await p.locator('[data-bsc]').screenshot({ path: path.join(SHOTS, `beauty-supplies-card-${width}.png`) });
      await p.locator('[data-bsc-q]').fill('إنزيم'); assert.equal(await p.locator('[data-bsc-row]:visible').count(), 1); await p.locator('[data-bsc-q]').fill('');
      // «قرب يخلص»
      await p.evaluate(() => { calls.length = 0; }); await p.locator('[data-bsc-low="i1"]').click();
      await p.waitForFunction(() => calls.some(c => c[0] === 'beauty_supplies_card'));
      assert.deepEqual(await p.evaluate(() => calls[0]), ['beauty_supplies_report', { p_item: 'i1', p_action: 'low' }]);
      await p.locator('[data-bsc-row="i1"] .bsc-note').waitFor(); assert.match(await p.locator('[data-bsc-row="i1"]').innerText(), /اتطلب/);
      assert.match((await p.evaluate(() => toasts.at(-1)))[0], /طلب شراء عبوة من lenos/);
      // «خلص»: window with ✕ (closes, nothing sent), then «أيوه خلص»
      await p.evaluate(() => { calls.length = 0; }); await p.locator('[data-bsc-empty="i2"]').click();
      const dlg = p.locator('[data-bsc-confirm] [role="dialog"]'); await dlg.waitFor();
      assert(await p.locator('.bsc-x').isVisible(), '✕ visible'); if (SHOTS) await p.screenshot({ path: path.join(SHOTS, `beauty-supplies-confirm-${width}.png`) });
      const xb = await p.locator('.bsc-x').boundingBox(), db = await dlg.boundingBox(); assert(xb.x >= db.x - 1 && xb.x + xb.width <= db.x + db.width + 1, '✕ inside the window');
      await p.locator('.bsc-x').click(); assert.equal(await p.locator('[data-bsc-confirm]').count(), 0); assert.equal(await p.evaluate(() => calls.length), 0);
      await p.locator('[data-bsc-empty="i2"]').click(); await p.locator('[data-bsc-yes]').click();
      await p.waitForFunction(() => calls.some(c => c[0] === 'beauty_supplies_card'));
      assert.deepEqual(await p.evaluate(() => calls[0]), ['beauty_supplies_report', { p_item: 'i2', p_action: 'empty' }]);
      await p.waitForFunction(() => /0 ml/.test(document.querySelector('[data-bsc-row="i2"] .bsc-ml')?.textContent || ''));
      assert.ok(await p.locator('[data-bsc-empty="i2"]').isDisabled());
      assert.match((await p.evaluate(() => toasts.at(-1)))[0], /خلص \(250 ml استهلاك\)/);
      assert(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
      assert.deepEqual(errors, []); await p.close();
      // a non-doctor
      const r = await open(browser, width, REC); await r.p.locator('.personal-home').waitFor(); await r.p.waitForTimeout(150);
      assert.equal(await r.p.locator('[data-bsc]').count(), 0, 'no card for reception'); assert.equal(await r.p.locator('[data-beauty-supplies]').isHidden(), true);
      const bc = await r.p.evaluate(() => calls.filter(c => c[0].startsWith('beauty_')).map(c => c[0])); assert.ok(bc.length >= 1 && bc.every(n => n === 'beauty_supplies_card'), 'only the read: ' + bc);
      assert.deepEqual(r.errors, []); await r.p.close();
    }
    console.log('PASS beauty supplies card UI: 1280 / 390, Dr. Khuloud (sono_doctor) sees 10 items, search, «قرب يخلص» → report low, «خلص» → window ✕ / «أيوه خلص» → report empty, refresh, no sideways scroll, English digits; reception sees no card.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
