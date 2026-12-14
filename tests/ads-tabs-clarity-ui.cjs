// ci:fast
// «توضيح تابي الإعلانات» (owner 2026-12-13): «وكيل الإعلانات» real screen + content-ads-fresh.js, mocked SSMPDDb, as general_manager (can decide) and page_manager (cannot), 1440 + 390.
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
    window.live = { today: '2026-12-13', ads: [{ ad_id: 'AD1', last_spend_day: '2026-12-13', live: true }, { ad_id: 'AD2', last_spend_day: '2026-07-31', live: false }], campaigns: [{ campaign_id: 'CMP-LIVE', last_spend_day: '2026-12-13', live: true }], money: role === 'general_manager', window_days: 3, structure_updated_at: '2026-07-31T00:00:00Z',
      live_campaigns: [{ campaign_id: 'CMP-NEW', campaign_name: 'ريل تقويم ولا زراعة — ديسمبر', brand: 'sono', ads: 2, last_spend_day: '2026-12-13', spend_window: role === 'general_manager' ? 564 : null, spend_today: role === 'general_manager' ? 120 : null, msg_window: 7, leads_window: 1 }, { campaign_id: 'CMP-LIVE', campaign_name: 'PHY1 حملة', brand: null, ads: 1, last_spend_day: '2026-12-12', spend_window: role === 'general_manager' ? 100 : null, spend_today: 0, msg_window: 1, leads_window: 0 }], last_data_day: '2026-12-13', last_sync_ok: ago(1), last_sync_run: { status: 'success' } };
    const ad = (n, id, st, spend) => ({ campaign_name: 'PHY1 حملة', adset_name: 'مجموعة', ad_name: n, platform_ad_id: id, spend, reach: 100, impressions: 1000, msg_conv: 5, leads: 1, cost_per_msg_conv: 10, cost_per_lead: 50, ctr: 1, cpc: 1, cpm: 1, status: st });
    const fx = {
      plans: [{ id: 'p1', title: 'خطة 1', status: 'pending_approval', brand: 'سونو', specialty: 'علاج', objective: 'MESSAGES', total_budget: 1000, created_at: ago(3) }, { id: 'p2', title: 'خطة 2', status: 'approved', brand: 'سونو', specialty: 'علاج', objective: 'MESSAGES', total_budget: 500, created_at: ago(30) }],
      actions: [{ id: 'a1', status: 'proposed', action_type: 'pause_ad', recommendation_type: 'pause', target_type: 'ad', target_platform_id: '1', proposed_payload: {}, reason: 'تكلفة عالية', created_at: ago(2) }, { id: 'a3', status: 'proposed', action_type: 'pause_ad', recommendation_type: 'pause', target_type: 'ad', target_platform_id: '3', proposed_payload: {}, reason: 'قديمة', created_at: ago(24 * 100) }],
      ads: [ad('إعلان شغّال', 'AD1', 'ACTIVE', 500), ad('إعلان يوليو', 'AD2', 'ACTIVE', 2000), ad('إعلان موقوف', 'AD3', 'PAUSED', 300), Object.assign(ad('إعلان بالحملة', 'NOMATCH', 'ACTIVE', 100), { platform_campaign_id: 'CMP-LIVE' })],
      runs: [{ id: 'r1', status: 'success', started_at: ago(1), campaigns_checked: 3 }],
      esc: [{ id: 'e1', status: 'open', objective: 'LEADS', target_platform_id: '1', reason: 'مفيش benchmark n=5', created_at: ago(24) }, { id: 'e2', status: 'open', objective: 'LEADS', target_platform_id: '2', reason: 'مفيش benchmark n=7', created_at: ago(24 * 40) }, { id: 'e3', status: 'reviewing', objective: 'LEADS', target_platform_id: '3', reason: 'مفيش benchmark n=9', created_at: ago(24 * 90) }, { id: 'e4', status: 'open', objective: 'SALES', target_platform_id: '4', reason: 'سبب تاني', created_at: ago(5) }]
    };
    window.fx = fx;
    window.SSMPDDb = {
      listMediaBuyerPlans: () => Promise.resolve(fx.plans), listMediaBuyerActions: () => Promise.resolve(fx.actions), listMetaAdPerformance: () => Promise.resolve(fx.ads),
      listContentItems: () => Promise.resolve([]), listMediaBuyerWorkerRuns: () => Promise.resolve(fx.runs), listMediaBuyerEscalations: () => Promise.resolve(fx.esc),
      adsLiveState: () => rec('adsLiveState', [], window.live),
      metaAdsSyncNow: () => { window.live = Object.assign({}, window.live, { last_sync_ok: new Date().toISOString() }); return rec('metaAdsSyncNow', [], { ok: true, rows: 120 }); },
      closeOldMediaBuyerEscalations: (d, n) => { fx.esc = fx.esc.filter(e => Date.now() - new Date(e.created_at) < d * 864e5); return rec('closeOldMediaBuyerEscalations', [d, n], { closed: 2 }); },
      closeMediaBuyerEscalations: (ids, n) => { fx.esc = fx.esc.filter(e => !ids.includes(e.id)); return rec('closeMediaBuyerEscalations', [ids.slice().sort(), n], { closed: ids.length }); },
      closeOldMediaBuyerActions: (d, n) => { fx.actions = fx.actions.filter(a => !(a.status === 'proposed' && Date.now() - new Date(a.created_at) > d * 864e5)); return rec('closeOldMediaBuyerActions', [d, n], { closed: 1 }); }
    };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDToast = { show: m => toasts.push(m) };
    window.SSMPDBackNav = { back: () => true };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/content-ads-fresh.js' });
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
      assert.match(await page.locator('.mbv-stat[data-mbx-go="pending"]').innerText(), /2[\s\S]*\+1 توصية قديمة/, 'pending = 1 plan + 1 recent recommendation; 1 old aside');
      assert.match(await page.locator('.mbv-stat[data-mbx-go="esc"]').innerText(), /2[\s\S]*\+2 قديمة/, 'recent 2, old 2');
      await page.locator('.mbv-stat[data-mbx-go="pending"]').click();
      assert.equal(await page.locator('[data-mbx-tab].on').getAttribute('data-mbx-tab'), 'plans'); assert.equal(await page.locator('[data-plan-filter="pending_approval"]').getAttribute('aria-selected'), 'true');
      await page.locator('.mbv-stat[data-mbx-go="esc"]').click();
      assert.equal(await page.locator('[data-mbx-tab].on').getAttribute('data-mbx-tab'), 'esc');
      await page.locator('.mbv-stat[data-mbx-go="budget"]').click(); assert.equal(await page.locator('.mbv-side').count(), 1, 'budget card opens the summary'); await page.locator('[data-mbx-sheet-x]').click();
      // «المطلوب منك دلوقتي»
      const todo = await page.locator('.mbv-todo').innerText();
      assert.match(todo, /1 خطة مستنية اعتمادك/); assert.match(todo, /1 توصية مستنية قرارك/); assert.match(todo, /2 حالة جديدة/); assert.match(todo, /2 حالة قديمة/); assert.match(todo, /1 توصية قديمة/);
      await page.locator('.mbv-todo [data-mbx-go="recs"]').first().click(); assert.equal(await page.locator('[data-mbx-tab].on').getAttribute('data-mbx-tab'), 'recs');
      // escalations: grouped by reason (digits folded) — 3 similar ones + 1 other
      await page.locator('[data-mbx-tab="esc"]').click();
      assert.equal(await page.locator('.mbv-grp').count(), 2, '2 reason groups'); assert.match(await page.locator('.mbx-main .mbv-old-bar').first().innerText(), /4 حالة في 2 سبب[\s\S]*2 منها أقدم/);
      assert.equal(await page.locator('[data-mbx-closegrp]').count(), decides ? 2 : 0, 'close-group only for deciders ' + tag);
      assert.equal(await page.locator('.mbv-grp .mbv-esc').count(), 0, 'rows hidden until «اعرض الحالات»');
      await page.locator('[data-mbx-grp="0"]').click(); assert.equal(await page.locator('.mbv-grp .mbv-esc').count(), 3, 'group of 3 shows its 3');
      assert.equal(await page.locator('[data-mbx-closeold]').count(), decides ? 1 : 0, 'close-old only for deciders ' + tag);
      if (decides) {
        // group close
        await page.locator('[data-mbx-closegrp="0"]').click(); await page.waitForSelector('.mbv-side');
        assert.match(await page.locator('.mbv-side').innerText(), /هيتقفل 3 حالة[\s\S]*مفيش حاجة بتتمسح/);
        await page.locator('.mbv-side [data-mbx-sheet-x]').first().click(); assert.equal(await page.locator('.mbv-side').count(), 0, '✕ closes the group sheet');
        await page.locator('[data-mbx-closegrp="0"]').click(); await page.locator('[data-mbx-closegrp-note]').fill('ab'); await page.locator('[data-mbx-closegrp-go]').click();
        assert.match(await page.locator('[data-mbx-closegrp-msg]').innerText(), /اكتب ملاحظة/); assert.equal((await calls(page)).filter(c => c.startsWith('closeMediaBuyerEscalations')).length, 0, 'note required');
        await page.locator('[data-mbx-closegrp-note]').fill('قفل مجموعة'); await page.locator('[data-mbx-closegrp-go]').click();
        await page.waitForFunction(() => calls.some(c => c.startsWith('closeMediaBuyerEscalations')));
        assert.deepEqual((await calls(page)).filter(c => c.startsWith('closeMediaBuyerEscalations')), ['closeMediaBuyerEscalations:[["e1","e2","e3"],"قفل مجموعة"]']);
        await page.waitForSelector('.mbx-shell'); await page.waitForFunction(() => document.querySelectorAll('.mbv-grp').length === 1);
        // the old-recommendations close
        await page.locator('[data-mbx-tab="recs"]').click(); await page.locator('details.mbv-old summary').click();
        await page.locator('[data-mbx-closeacts]').click(); await page.waitForSelector('.mbv-side');
        await page.locator('[data-mbx-closeacts-go]').click(); await page.waitForFunction(() => calls.some(c => c.startsWith('closeOldMediaBuyerActions')));
        assert.deepEqual((await calls(page)).filter(c => c.startsWith('closeOldMediaBuyerActions')), ['closeOldMediaBuyerActions:[30,"اتقفلت بقرار المالك — أقدم من 30 يوم"]']);
        await page.waitForSelector('.mbx-shell'); await page.waitForFunction(() => !document.querySelector('[data-mbx-closeacts]'));
      } else {
        await page.locator('[data-mbx-tab="recs"]').click(); assert.equal(await page.locator('[data-mbx-closeacts]').count(), 0, 'no close-acts for page_manager');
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
      // «الحملات اللي بتصرف دلوقتي» straight from the spend table: the campaign the structure tables do not know is listed + the warning; money only for the manager
      const lcs = await page.locator('[data-adf-live]').innerText();
      assert.match(lcs, /الحملات اللي بتصرف دلوقتي[\s\S]*ريل تقويم ولا زراعة[\s\S]*2 إعلان بيصرف/); assert.match(lcs, /هيكل الإعلانات[\s\S]*ما اتسحبش للحملات الجديدة/); assert.match(lcs, /2026/);
      assert.equal(/564/.test(lcs), decides, 'spend only for the manager ' + tag); assert.match(lcs, /محادثات/);
      assert.equal(await page.locator('.adf-live-r').count(), 2);
      assert.equal(await page.locator('[data-mbx-ad]').count(), 2, 'the ad that spends + the ad whose CAMPAIGN spends (ad id not matched)'); assert.match(await page.locator('.mbx-main').innerText(), /إعلان شغّال/); assert.doesNotMatch(await page.locator('.mbx-main .mbv-rows').innerText(), /إعلان يوليو/);
      await page.locator('[data-mbx-liveold="1"]').click();
      const old = await page.locator('.mbx-main .mbv-rows').innerText();
      assert.match(old, /إعلان يوليو[\s\S]*شغّال في Meta بس مفيش صرف من 1\d\d يوم/); assert.match(old, /إعلان موقوف/);
      await page.locator('[data-mbx-ad]').first().click(); assert.match(await page.locator('.mbv-side').innerText(), /آخر يوم صرف/); await page.locator('[data-mbx-sheet-x]').click();
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow ' + tag);
      if (process.env.SHOT) { await page.locator('[data-mbx-tab="plans"]').click(); await page.screenshot({ path: process.env.SHOT + '/ads-clarity-mediabuyer-' + width + '.png', fullPage: true }); }
      assert(!errors.length, errors.join('\n'));
      await page.close();
    }
    // safety: when NOT ONE ad of the screen matches the spend table (by ad id or campaign), nothing is classified — the old behaviour, never «everything is old»
    { const { page } = await open(browser, 1440, 'general_manager');
      const r = await page.evaluate(() => { SSMPDAdsFresh.calibrate([{ platform_ad_id: 'X1', platform_campaign_id: 'Y1' }, { platform_ad_id: 'X2' }]); const a = SSMPDAdsFresh.liveOf({ platform_ad_id: 'X1' }); SSMPDAdsFresh.calibrate([{ platform_ad_id: 'AD1' }]); return [a, SSMPDAdsFresh.liveOf({ platform_ad_id: 'AD2' }), SSMPDAdsFresh.liveOf({ platform_ad_id: 'ZZ' })]; });
      assert.equal(r[0].known, false, 'no match at all → unknown'); assert.equal(r[1].live, false); assert.equal(r[2].known && r[2].live, false, 'unmatched ad when others match → not spending'); await page.close(); }
    // nothing waiting → the calm line
    const { page } = await open(browser, 1440, 'general_manager');
    await page.evaluate(() => { fx.plans = []; fx.actions = []; fx.esc = []; SSMPDRenderMediaBuyer.render(document.getElementById('view-container')); });
    await page.waitForSelector('.mbv-todo-ok'); assert.match(await page.locator('.mbv-todo').innerText(), /مفيش حاجة مستنية قرارك/);
    console.log('PASS ads tabs clarity (وكيل الإعلانات, general_manager + page_manager @1440/390): cards open their tabs, «المطلوب منك دلوقتي», recent/old escalations + «قفل الحالات القديمة» (✕, note required, db call), «آخر تحديث»/«تحديث الآن»/stale, live = really spending, July ad under «قديمة أو متوقفة».');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
