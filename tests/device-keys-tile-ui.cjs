// ci:fast
// «مفاتيح الأجهزة» in «لوحة التحكم» (owner 2026-12-06 «مش لاقي»): the REAL render-admin.js + management/admin-workspace.js +
// assets/js/reception/reception-vezeeta-key.js with every stylesheet of index.html, in a real browser, as the SUPER ADMIN:
//  - the home of «لوحة التحكم» shows a tile «مفاتيح الأجهزة» (it used to sit hidden inside the «تحكّم Claude» panel);
//  - the tile opens its own panel with «اعرض المفتاح»; «الرجوع للوحة التحكم» goes home; another tile hides it again;
//  - 390 and 1280: the tile is visible, no horizontal scroll;
//  - a reception account sees no tile.
const assert = require('node:assert/strict'), fs = require('fs'), { chromium } = require('./helpers/page-playwright.cjs');
const css = [...fs.readFileSync('index.html', 'utf8').matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
const JS = ['roles', 'render-admin', 'management/admin-workspace', 'reception/reception-vezeeta-key'].map(f => 'assets/js/' + f + '.js');
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const [width, role] of [[390, 'super_admin'], [1280, 'super_admin'], [390, 'reception']]) {
      const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('https://admin.test/', r => r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><main id="view-container"><div id="c"></div></main></body></html>' }));
      await page.goto('https://admin.test/'); for (const f of css) await page.addStyleTag({ content: fs.readFileSync(f, 'utf8') });
      await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'a1',name:'المالك',email:'o@x.test',role:'${role}',active:true}};
        window.SSMPDToast={show(){}};
        window.SSMPDDb={listAdmins:async()=>[{id:'a1',name:'المالك',email:'o@x.test',role:'super_admin',active:true,user_id:'u1',extra_roles:[]},{id:'a2',name:'نهى',email:'n@x.test',role:'reception',active:true,user_id:'u2',extra_roles:[]}],
          getAppSettings:async()=>({}),listBrandLogos:async()=>[],getBrandLogoUrl:()=>'',listLoginSessions:async()=>[],listUsageActivity:async()=>[],listContentItems:async()=>[]};` });
      for (const f of JS) await page.addScriptTag({ content: fs.readFileSync(f, 'utf8') });
      await page.evaluate(() => window.SSMPDRenderAdmin.render(document.getElementById('c')));
      await page.waitForSelector('.aw-workspace'); await page.waitForTimeout(500);
      const tile = page.locator('.aw-home-grid [data-admin-view="device-keys"]');
      if (role !== 'super_admin') { assert.equal(await tile.count(), 0, 'reception: no tile'); await page.close(); continue; }
      assert.equal(await tile.count(), 1, width + ': one tile «مفاتيح الأجهزة» on the home'); assert.ok(await tile.isVisible());
      assert.match(await tile.innerText(), /مفاتيح الأجهزة/);
      assert.equal(await page.locator('[data-admin-panel="claude"] #admin-device-keys').count(), 0, 'not hidden inside «تحكّم Claude»');
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), width + ': no horizontal scroll');
      await tile.click();
      const panel = page.locator('[data-admin-panel="device-keys"]');
      assert.ok(await panel.isVisible(), 'the tile opens its panel'); assert.ok(await page.locator('.aw-home').isHidden(), 'home hidden');
      assert.ok(await panel.locator('[data-dk-open]').isVisible(), '«اعرض المفتاح» visible');
      await panel.locator('[data-dk-open]').click(); assert.ok(await page.locator('[data-dk-pop]').isVisible(), 'the confirm window opens');
      await page.locator('[data-dk-pop] [data-dk-x]').click(); assert.equal(await page.locator('[data-dk-pop]').count(), 0, '✕');
      await panel.locator('[data-dk-home]').click(); assert.ok(await page.locator('.aw-home').isVisible(), '«الرجوع للوحة التحكم»'); assert.ok(await panel.isHidden());
      await tile.click(); await page.locator('.aw-home').evaluate(h => h.hidden = false); // another tile of the workspace:
      await page.locator('.aw-home-grid [data-admin-view="users"]').click(); assert.ok(await panel.isHidden(), 'another tile hides ours');
      assert.deepEqual(errors, []);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS device keys tile: «مفاتيح الأجهزة» on the home of «لوحة التحكم» (390 / 1280, no scroll), opens its panel with «اعرض المفتاح», back home, another tile hides it; reception sees no tile.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
