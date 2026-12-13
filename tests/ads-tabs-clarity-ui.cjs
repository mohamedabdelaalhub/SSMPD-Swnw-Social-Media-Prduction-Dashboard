// ci:fast
// «توضيح تابي الإعلانات» (owner 2026-12-13): «وكيل الإعلانات» real screen + ads-fresh.js, mocked SSMPDDb, as general_manager (can decide) and page_manager (cannot), 1440 + 390.
//  • the big number cards OPEN what they count (بانتظار اعتمادك → الخطط المستنية؛ حالات تحتاج مراجعة → تاب الحالات؛ ميزانية → الملخص)
//  • «المطلوب منك دلوقتي»: a row per decision with the button that opens it; nothing → «مفيش حاجة مستنية قرارك»
//  • escalations: recent ones listed, older than 14 days folded; «قفل الحالات القديمة» (deciders only) → sheet with ✕ / رجوع, note required, calls closeOldMediaBuyerEscalations(14, note)
//  • «آخر تحديث» bar + «تحديث الآن» (calls metaAdsSyncNow once, then reloads); stale (> 12 h) turns orange
//  • «المراقبة الحية»: only ACTIVE ads that really spent in the last 3 days by default; a July ad that Meta still calls ACTIVE is under «قديمة أو متوقفة» with «شغّال في Meta بس مفيش صرف من N يوم»
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert', 'mediabuyer-expert'];
async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://adc.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.clock.install({ time: new Date('2026-12-13T12:00:00+02:00') });
  await page.goto('https://adc.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.addScriptTag({ path: 'assets/js/roles.js' });
  await page.evaluate(role => {
    window.calls = []; window.toasts = [];
    const ago = h => new Date(Date.now() - h * 3600000).toISOString(), rec = (n, a, r) => { calls.push(n + ':' + JSON.stringify(a)); return Promise.resolve(r); };
    window.live = { today: '2026-12-13', ads: [{ ad_id: 'AD1', last_spend_day: '2026-12-13', live: true }, { ad_id: 'AD2', last_spend_day: '2026-07-31', live: false }], last_data_day: '2026-12-13', last_sync_ok: ago(1), last_sync_run: { status: 'success' } };
    const ad = (n, id, st, spend) => ({ campaign_name: 'PHY1 حملة', adset_name: 'مجموعة', ad_name: n, platform_ad_id: id, spend, reach: 100, impressions: 1000, msg_conv: 5, leads: 1, cost_per_msg_conv: 10, cost_per_lead: 50, ctr: 1, cpc: 1, cpm: 1, status: st });
    const fx = {
      plans: [{ id: 'p1', title: 'خطة 1', status: 'pending_approval', brand: 'سونو', specialty: 'علاج', objective: 'MESSAGES', total_budget: 1000, created_at: ago(3) }, { id: 'p2', title: 'خطة 2', status: 'approved', brand: 'سونو', specialty: 'علاج', objective: 'MESSAGES', total_budget: 500, created_at: ago(30) }],
      actions: [{ id: 'a1', status: 'proposed', action_type: 'pause_ad', recommendation_type: 'pause', target_type: 'ad', target_platform_id: '1', proposed_payload: {}, reason: 'تكلفة عالية', created_at: ago(2) }],
      ads: [ad('إعلان شغّال', 'AD1', 'ACTIVE', 500), ad('إعلان يوليو', 'AD2', 'ACTIVE', 2000), ad('إعلان موقوف', 'AD3', 'PAUSED', 300)],
      runs: [{ id: 'r1', status: 'success', started_at: ago(1), campaigns_checked: 3 }],
      esc: [{ id: 'e1', status: 'open', objective: 'LEADS', target_platform_id: '1', reason: 'جديدة', created_at: ago(24) }, { id: 'e2', status: 'open', objective: 'LEADS', target_platform_id: '2', reason: 'قديمة 1', created_at: ago(24 * 40) }, { id: 'e3', status: 'reviewing', objective: 'LEADS', target_platform_id: '3', reason: 'قديمة 2', created_at: ago(24 * 90) }]
    };
    window.fx = fx;
    window.SSMPDDb = {
      listMediaBuyerPlans: () => Promise.resolve(fx.plans), listMediaBuyerActions: () => Promise.resolve(fx.actions), listMetaAdPerformance: () => Promise.resolve(fx.ads),
      listContentItems: () => Promise.resolve([]), listMediaBuyerWorkerRuns: () => Promise.resolve(fx.runs), listMediaBuyerEscalations: () => Promise.resolve(fx.esc),
      adsLiveState: () => rec('adsLiveState', [], window.live),
      metaAdsSyncNow: () => { window.live = Object.assign({}, window.live, { last_sync_ok: new Date().toISOString() }); return rec('metaAdsSyncNow', [], { ok: true, rows: 120 }); },
      closeOldMediaBuyerEscalations: (d, n) => { fx.esc = fx.esc.filter(e => Date.now() - new Date(e.created_at) < d * 864e5); return rec('closeOldMediaBuyerEscalations', [d, n], { closed: 2 }); }
    };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDToast = { show: m => toasts.push(m) };
    window.SSMPDBackNav = { back: () => true };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/ads-fresh.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-mediabuyer.js' });
  await page.evaluate(() => SSMPDRenderMediaBuyer.render(document.getElementById('view-container')));
  await page.waitForSelector('.mbx-shell');
  await page.waitForSelector('[data-adf-bar]');
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const [width, role] of [[1440, 'general_manager'], [390, 'general_manager'], [1440, 'page_manager']]) {
      const decides = role === 'general_manager', tag = role + '@' + width;
      const { page, errors } = await open(browser, width, role);
      // the cards open what they count
      assert.match(await page.locator('.mbv-stat[data-mbx-go="pending"]').innerText(), /2/, 'pending = 1 plan + 1 recommendation');
      assert.match(await page.locator('.mbv-stat[data-mbx-go="esc"]').innerText(), /1[\s\S]*\+2 قديمة/, 'recent 1, old 2');
      await page.locator('.mbv-stat[data-mbx-go="pending"]').click();
      assert.equal(await page.locator('[data-mbx-tab].on').getAttribute('data-mbx-tab'), 'plans'); assert.equal(await page.locator('[data-plan-filter="pending_approval"]').getAttribute('aria-selected'), 'true');
      await page.locator('.mbv-stat[data-mbx-go="esc"]').click();
      assert.equal(await page.locator('[data-mbx-tab].on').getAttribute('data-mbx-tab'), 'esc');
      await page.locator('.mbv-stat[data-mbx-go="budget"]').click(); assert.equal(await page.locator('.mbv-side').count(), 1, 'budget card opens the summary'); await page.locator('[data-mbx-sheet-x]').click();
      // «المطلوب منك دلوقتي»
      const todo = await page.locator('.mbv-todo').innerText();
      assert.match(todo, /1 خطة مستنية اعتمادك/); assert.match(todo, /1 توصية مستنية قرارك/); assert.match(todo, /1 حالة جديدة/); assert.match(todo, /2 حالة قديمة/);
      await page.locator('.mbv-todo [data-mbx-go="recs"]').click(); assert.equal(await page.locator('[data-mbx-tab].on').getAttribute('data-mbx-tab'), 'recs');
      // escalations: recent listed, old folded
      await page.locator('[data-mbx-tab="esc"]').click();
      assert.equal(await page.locator('.mbv-rows > .mbv-esc').count() >= 1, true); assert.match(await page.locator('.mbx-main').innerText(), /جديدة/);
      assert.equal(await page.locator('details.mbv-old').count(), 1); assert.match(await page.locator('details.mbv-old summary').innerText(), /حالات قديمة \(2\)/);
      assert.equal(await page.locator('[data-mbx-closeold]').count(), decides ? 1 : 0, 'close-old only for deciders ' + tag);
      if (decides) {
        await page.locator('details.mbv-old summary').click();
        await page.locator('[data-mbx-closeold]').click(); await page.waitForSelector('.mbv-side');
        assert.match(await page.locator('.mbv-side').innerText(), /هيتقفل 2 حالة[\s\S]*مفيش حاجة بتتمسح/);
        await page.locator('.mbv-side [data-mbx-sheet-x]').first().click(); assert.equal(await page.locator('.mbv-side').count(), 0, '✕ closes the sheet');
        await page.locator('details.mbv-old summary').click(); await page.locator('[data-mbx-closeold]').click();
        await page.locator('[data-mbx-closeold-note]').fill('ab'); await page.locator('[data-mbx-closeold-go]').click();
        assert.match(await page.locator('[data-mbx-closeold-msg]').innerText(), /اكتب ملاحظة/); assert.equal((await calls(page)).filter(c => c.startsWith('closeOld')).length, 0, 'note required');
        await page.locator('[data-mbx-closeold-note]').fill('اتقفلت بقرار المالك'); await page.locator('[data-mbx-closeold-go]').click();
        await page.waitForFunction(() => calls.some(c => c.startsWith('closeOld')));
        assert.deepEqual((await calls(page)).filter(c => c.startsWith('closeOld')), ['closeOldMediaBuyerEscalations:[14,"اتقفلت بقرار المالك"]']);
        await page.waitForSelector('.mbx-shell'); await page.waitForFunction(() => !document.querySelector('details.mbv-old'));
        assert.match(await page.locator('.mbv-todo').innerText(), /1 حالة جديدة/);
      }
      // «آخر تحديث» + «تحديث الآن»
      assert.match(await page.locator('[data-adf-bar]').innerText(), /آخر سحب من Meta/); assert.equal(await page.locator('[data-adf-bar].stale').count(), 0, 'fresh');
      const n0 = (await calls(page)).length;
      await page.locator('[data-adf-refresh]').click(); await page.waitForFunction(() => calls.some(c => c.startsWith('metaAdsSyncNow')));
      await page.waitForFunction(n => calls.length > n + 1, n0);
      assert.equal((await calls(page)).filter(c => c.startsWith('metaAdsSyncNow')).length, 1);
      await page.waitForSelector('.mbx-shell');
      // stale bar turns orange
      await page.evaluate(() => { live.last_sync_ok = new Date(Date.now() - 30 * 3600000).toISOString(); return SSMPDAdsFresh.load(); });
      await page.waitForSelector('[data-adf-bar].stale'); assert.match(await page.locator('[data-adf-bar]').innerText(), /الأرقام قديمة/);
      // live monitoring
      await page.locator('[data-mbx-tab="live"]').click();
      assert.equal(await page.locator('[data-mbx-ad]').count(), 1, 'only the ad that really spends'); assert.match(await page.locator('.mbx-main').innerText(), /إعلان شغّال/); assert.doesNotMatch(await page.locator('.mbx-main .mbv-rows').innerText(), /إعلان يوليو/);
      await page.locator('[data-mbx-liveold="1"]').click();
      const old = await page.locator('.mbx-main .mbv-rows').innerText();
      assert.match(old, /إعلان يوليو[\s\S]*شغّال في Meta بس مفيش صرف من 1\d\d يوم/); assert.match(old, /إعلان موقوف/);
      await page.locator('[data-mbx-ad]').first().click(); assert.match(await page.locator('.mbv-side').innerText(), /آخر يوم صرف/); await page.locator('[data-mbx-sheet-x]').click();
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow ' + tag);
      if (process.env.SHOT) { await page.locator('[data-mbx-tab="plans"]').click(); await page.screenshot({ path: process.env.SHOT + '/ads-clarity-mediabuyer-' + width + '.png', fullPage: true }); }
      assert(!errors.length, errors.join('\n'));
      await page.close();
    }
    // nothing waiting → the calm line
    const { page } = await open(browser, 1440, 'general_manager');
    await page.evaluate(() => { fx.plans = []; fx.actions = []; fx.esc = []; SSMPDRenderMediaBuyer.render(document.getElementById('view-container')); });
    await page.waitForSelector('.mbv-todo-ok'); assert.match(await page.locator('.mbv-todo').innerText(), /مفيش حاجة مستنية قرارك/);
    console.log('PASS ads tabs clarity (وكيل الإعلانات, general_manager + page_manager @1440/390): cards open their tabs, «المطلوب منك دلوقتي», recent/old escalations + «قفل الحالات القديمة» (✕, note required, db call), «آخر تحديث»/«تحديث الآن»/stale, live = really spending, July ad under «قديمة أو متوقفة».');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
