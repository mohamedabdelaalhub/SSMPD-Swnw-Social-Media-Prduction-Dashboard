// ci:fast
// «طلب تعديل» in a real browser: the real shell (app.js renderShell) with every stylesheet of index.html (+ ours) at phones 360/390/430
// and desktop 1280, for an employee and the owner: the pencil button sits in the top bar without covering any other control and nothing
// scrolls sideways; the form and the managers' list fit the screen with ✕ always visible (rule 10); ✕ closes. SHOTS=1 → scratch PNGs.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), SHOTS = process.env.SHOTS || '';
function cssList() {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const list = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  if (!list.includes('assets/css/modification-request.css')) list.push('assets/css/modification-request.css');
  return list;
}
const ITEMS = Array.from({ length: 12 }, (_, i) => ({ id: 'r' + i, number: 100 + i, created_by_name: 'موظف رقم ' + i, screen: 'reception_services', screen_label: 'خدمات العيادات الخارجية',
  branch_name: 'سونو — حدائق الأهرام', body: 'زرار الحفظ في الشاشة دي مش بيعمل حاجة لما أدوس عليه، والصفحة بتفضل زي ما هي من غير أي رسالة '.repeat(i % 3 + 1), image_path: i % 2 ? 'me/x.png' : null,
  status: ['new', 'in_progress', 'done', 'rejected'][i % 4], status_note: i % 4 === 3 ? 'مش في نطاق الداشبورد' : '', mail_status: i === 1 ? 'failed' : 'sent', mail_error: i === 1 ? 'EMAIL_NOT_CONFIGURED' : null,
  created_at: '2026-12-15T10:0' + (i % 10) + ':00Z', history: [] }));
async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 860 }, deviceScaleFactor: 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://mr.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    const f = path.join(ROOT, u.pathname);
    if (fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://mr.test/');
  for (const c of cssList()) await page.addStyleTag({ url: '/' + c });
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'me',name:'محمد عبدالعال',role:${JSON.stringify(role)},active:true}};window.SSMPD_CONFIG={centerName:'سونو'};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='<p>صفحة</p>',mountNotifications:()=>{var b=document.getElementById('notif-bell-btn');b.hidden=false;}};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      client:{rpc:(n)=>Promise.resolve({data:n==='modification_request_mine'?{is_manager:${role === 'super_admin'},used_today:1,daily_limit:10,items:[]}:{counts:{all:12,new:3,in_progress:3,done:3,rejected:3,mail_failed:1},items:${JSON.stringify(ITEMS)}},error:null})}};` });
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => __header.shell());
  await page.evaluate(() => { const b = document.getElementById('brand-section-name'); b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">خدمات العيادات الخارجية</span>'; });
  for (const f of ['navigation-ui', 'back-nav', 'system-diagnostics-launcher', 'modification-request']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.waitForSelector('#modreq-btn', { state: 'attached' });
  await page.waitForTimeout(120);
  return { page, errors };
}
const box = (page, sel) => page.locator(sel).first().boundingBox();
const hit = (a, b) => a && b && a.x < b.x + b.width - 0.5 && b.x < a.x + a.width - 0.5 && a.y < b.y + b.height - 0.5 && b.y < a.y + a.height - 0.5;
const noSideways = page => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1);
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [360, 390, 430, 1280]) for (const role of ['reception', 'super_admin']) {
      const { page, errors } = await open(browser, width, role), tag = width + '/' + role;
      assert(await page.locator('#modreq-btn').isVisible(), tag + ' pencil visible');
      assert(await noSideways(page), tag + ' no sideways scroll');
      const me = await box(page, '#modreq-btn');
      assert(me.x >= 0 && me.x + me.width <= width + 0.5, tag + ' inside the screen');
      for (const sel of ['#back-nav-btn', '#global-search-toggle', '#notif-bell-btn', '#user-menu-btn', '#dashboard-help-toggle', '#brand-section-name .brand-section', '.header-account']) {
        if (!(await page.locator(sel).count()) || !(await page.locator(sel).first().isVisible())) continue;
        assert.equal(hit(me, await box(page, sel)), false, tag + ' pencil vs ' + sel);
      }
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'mr-header-' + width + '-' + role + '.png'), clip: { x: 0, y: 0, width, height: 160 } });
      await page.click('#modreq-btn');
      await page.waitForSelector('[data-mr-panel] [data-mr-body]');
      const pb = await box(page, '[data-mr-panel]'), x = await box(page, '[data-mr-panel] [data-mr-close]');
      assert(pb.x >= 0 && pb.x + pb.width <= width + 0.5, tag + ' form fits');
      assert(x && x.y >= 0 && x.x >= 0 && x.x + x.width <= width + 0.5, tag + ' ✕ on screen');
      assert(await page.locator('[data-mr-panel] .mr-warn').isVisible(), tag + ' patient-data warning visible');
      assert.equal(await page.locator('[data-mr-panel]').evaluate(e => e.scrollWidth <= e.clientWidth + 1), true, tag + ' form no sideways');
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'mr-form-' + width + '-' + role + '.png') });
      if (role === 'super_admin') {
        await page.click('[data-mr-go="all"]');
        await page.waitForSelector('[data-mr-item]');
        assert.equal(await page.locator('[data-mr-item]').count(), 12);
        assert(await page.locator('[data-mr-q]').isVisible(), tag + ' search on 12 items');
        assert.equal(await page.locator('[data-mr-panel]').evaluate(e => e.scrollWidth <= e.clientWidth + 1), true, tag + ' list no sideways');
        for (const sel of ['[data-mr-back]', '[data-mr-close]']) { const b = await box(page, '[data-mr-panel] ' + sel); assert(b && b.x >= 0 && b.x + b.width <= width + 0.5, tag + ' ' + sel); }
        assert.doesNotMatch(await page.locator('[data-mr-panel]').innerText(), /[٠-٩]/, tag + ' English digits');
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'mr-all-' + width + '.png') });
      }
      await page.click('[data-mr-panel] [data-mr-close]');
      assert.equal(await page.locator('[data-mr-pop]').isVisible(), false, tag + ' ✕ closes');
      assert.deepEqual(errors, [], tag + ' no page errors');
      await page.close();
    }
    console.log('PASS modification request UI: pencil in the top bar at 360/390/430/1280 for staff and owner, covers nothing, no sideways scroll; form + managers list fit with ✕ / → visible; ✕ closes');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
