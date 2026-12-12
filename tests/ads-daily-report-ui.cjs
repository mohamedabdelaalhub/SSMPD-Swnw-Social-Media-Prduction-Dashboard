// «التقرير اليومي للإعلانات» (owner 2026-12-09, mockup docs/ui-references/mockups/ads-daily-report.html «موافق، ابدأ»).
// Real content-ads-daily-report.js inside the REAL «إعلانات ميتا» (render-metaads.js + render-adsroi.js) and «وكيل الإعلانات» (render-mediabuyer.js)
// with every page stylesheet, mocked SSMPDDb, as every role that opens those tabs (page_manager, approver, general_manager, super_admin)
// at 1440 and 390. Presses every button: the card «افتح التقرير» on both screens, «النهارده لحد دلوقتي» / «امبارح», the date field,
// «الكل / سونو / د. دينا», every «؟» and its ✕, an ad row (details), «عرض الكل» → typed search, every sort, «عرض 10 كمان», → back,
// ✕ / scrim / Esc. Money (spend / costs) never shows for page_manager / approver (the server sends money_hidden = true).
// The single read (ads_daily_report) goes out once per day picked. SHOTS=<dir> saves screenshots.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'ads-roi', 'metaads-expert', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert', 'mediabuyer-expert', 'ads-daily-report'];
const ROLES = ['page_manager', 'approver', 'general_manager', 'super_admin'], MONEY = ['general_manager', 'super_admin'];

async function open(browser, width, role, screen, dpr) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: dpr || 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://adr.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#EEF0F3"><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://adr.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(([role, money]) => {
    window.calls = [];
    const today = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' });
    const m = (o) => { if (money) return o; const c = Object.assign({}, o); ['spend', 'cost_per_msg', 'cost_per_lead', 'cost_per_booking', 'cost_per_attended'].forEach(k => delete c[k]); return c; };
    const met = (s, msg, bk, att, ld) => m({ spend: s, impressions: 18420, clicks: 312, msg_started: msg, form_leads: 0, leads: ld, booked: bk, attended: att,
      cost_per_msg: msg ? +(s / msg).toFixed(2) : null, cost_per_lead: ld ? +(s / ld).toFixed(2) : null, cost_per_booking: bk ? +(s / bk).toFixed(2) : null, cost_per_attended: att ? +(s / att).toFixed(2) : null });
    const ads = Array.from({ length: 14 }, (_, i) => {
      const a = { ad_id: 'ad' + i, ad_name: i === 0 ? 'ريل تقويم ولا زراعة — بوست أصلي' : i === 1 ? 'ريل التأمين والتعاقدات — واتساب' : 'إعلان تجربة ' + (i + 1),
        campaign_id: 'c' + i, campaign_name: i === 2 ? 'SONO | LZF1-F | ليزر كانديلا' : 'واتساب — ديسمبر 2026', brand: i % 4 === 3 ? 'dr_dina' : 'sono',
        status: i === 2 ? 'CAMPAIGN_PAUSED' : i === 3 ? 'DISAPPROVED' : i === 4 ? 'IN_PROCESS' : 'ACTIVE',
        spend: i === 2 ? 0 : 111.6 - i * 6, prev_spend: i === 2 ? 60 : 100, impressions: 9000 - i * 300, msg_started: i === 1 ? 0 : 17 - i, form_leads: 0,
        results: i === 1 ? 0 : 17 - i, result_kind: 'chat', cost_per_result: i === 1 || i === 2 ? null : +((111.6 - i * 6) / (17 - i)).toFixed(2), stopped: i === 2, started: i === 5 };
      if (!money) { delete a.spend; delete a.prev_spend; delete a.cost_per_result; }
      return a;
    });
    const alerts = [
      Object.assign({ kind: 'no_results', ad_name: 'ريل التأمين والتعاقدات — واتساب', campaign_name: 'واتساب', brand: 'sono' }, money ? { spend: 36.27 } : {}),
      { kind: 'rejected', ad_name: 'إعلان تجربة 4', campaign_name: 'أسنان', brand: 'dr_dina', status: 'DISAPPROVED' },
      Object.assign({ kind: 'over_target', code: 'LZF1-F', campaign_name: 'SONO | LZF1-F | ليزر كانديلا', brand: 'sono', booked: 1 }, money ? { cost_per_booking: 133.44, target_cost: 45 } : {})];
    window.SSMPDDb = {
      adsDailyReport: async (day, targets) => { calls.push('adsDailyReport:' + day + ':' + Object.keys(targets || {}).join(',')); return {
        day, today, last_sync_at: new Date(Date.now() - 3 * 36e5).toISOString(), money_hidden: !money,
        brands: [{ brand: 'all', day: met(147.87, 21, 4, 2, 19), prev: met(178.51, 24, 3, 2, 22), avg7: met(118.52, 14, 2.6, 1.4, 12.1) },
                 { brand: 'sono', day: met(147.87, 21, 4, 2, 19), prev: met(178.51, 24, 3, 2, 22), avg7: met(100, 12, 2, 1, 10) },
                 { brand: 'dr_dina', day: met(0, 0, 0, 0, 0), prev: met(0, 0, 0, 0, 0), avg7: met(18.52, 2, 0.6, 0.4, 2.1) }],
        ads, alerts }; },
      // the screens' own reads (unchanged)
      listMetaAdPerformance: async () => [], listMetaSpecialtyPerformance: async () => [], listMetaCreativePerformance: async () => [], listMetaLeadAttribution: async () => [],
      listContentMetaPerformance: async () => [], adsRoiByCampaign: async () => [], adsActualLimitsStatus: async () => [], adsRoiTargets: async () => [{ code: 'PHY1', target: 120 }],
      listMediaBuyerPlans: async () => [], listMediaBuyerActions: async () => [], listContentItems: async () => [], listMediaBuyerWorkerRuns: async () => [], listMediaBuyerEscalations: async () => []
    };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDToast = { show: () => {} };
    window.SSMPDBackNav = { back: () => true };
  }, [role, MONEY.includes(role)]);
  await page.addScriptTag({ path: 'assets/js/roles.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-adsroi.js' });
  await page.addScriptTag({ path: 'assets/js/content/content-ads-daily-report.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-metaads.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-mediabuyer.js' });
  if (screen === 'mediabuyer') await page.evaluate(() => SSMPDRenderMediaBuyer.render(document.getElementById('view-container')));
  else await page.evaluate(() => SSMPDRenderMetaAds.render(document.getElementById('view-container')));
  await page.waitForSelector('.adr-card [data-adr-open]');
  await page.waitForFunction(() => /تنبيهات/.test(document.querySelector('.adr-card').textContent));
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);
const sheetText = page => page.locator('.adr-sheet').innerText();
const MONEY_RE = /ج\.م/;

(async () => {
  const browser = await chromium.launch();
  try {
    for (const screen of ['metaads', 'mediabuyer']) for (const role of ROLES) for (const width of [1440, 390]) {
      const tag = screen + '/' + role + '@' + width, money = MONEY.includes(role);
      const { page, errors } = await open(browser, width, role, screen);
      // the card: one read only, money only for money roles
      const card = await page.locator('.adr-card').innerText();
      assert.match(card, /التقرير اليومي للإعلانات/, tag);
      assert.equal(MONEY_RE.test(card), money, 'card money ' + tag + ': ' + card);
      assert.deepEqual((await calls(page)).filter(c => c.startsWith('adsDailyReport')).length, 1, 'one read ' + tag);
      assert.match((await calls(page))[0], /:PHY1|:LZF1-F/, 'targets sent ' + tag);
      // open → the sheet
      await page.click('[data-adr-open]');
      await page.waitForSelector('.adr-sheet .adr-kpis');
      let t = await sheetText(page);
      assert.match(t, /امبارح/); assert.match(t, /آخر تحديث من Meta/); assert.match(t, /أداء كل إعلان/); assert.match(t, /تنبيهات/); assert.match(t, /كل الأرقام/);
      assert.equal(MONEY_RE.test(t), money, 'sheet money ' + tag);
      assert.equal(await page.locator('.adr-kpi').count(), 4);
      assert.deepEqual(await page.locator('.adr-kpi .adr-lbl').evaluateAll(n => n.map(x => x.textContent.replace('؟', '').trim())),
        money ? ['الصرف', 'المحادثات', 'حجوزات', 'تكلفة الحجز'] : ['المحادثات', 'حجوزات', 'حضور', 'ليدز اتسجلت'], tag);
      if (!money) assert.match(t, /الفلوس مخفية حسب الصلاحية/);
      assert.equal(await page.locator('.adr-alert').count(), 3, 'three alerts ' + tag);
      assert.match(t, /صرف امبارح ووقف النهارده/, 'stopped flag');
      await noOverflow(page, tag + ' sheet');
      // every «؟» opens its explanation, its ✕ closes it
      const infos = await page.locator('.adr-kpi [data-adr-info]').count();
      for (let i = 0; i < infos; i++) {
        await page.locator('.adr-kpi [data-adr-info]').nth(i).click();
        await page.waitForSelector('.adr-pop');
        assert.match(await page.locator('.adr-pop').innerText(), /جاي منين/);
        await page.click('[data-adr-info-x]');
        assert.equal(await page.locator('.adr-pop').count(), 0);
      }
      await page.locator('.adr-allnums [data-adr-info]').first().click();
      assert.equal(await page.locator('.adr-pop').count(), 1);
      await page.keyboard.press('Escape'); assert.equal(await page.locator('.adr-pop').count(), 0, 'Esc closes the explanation first');
      assert.equal(await page.locator('.adr-sheet').count(), 1);
      // page switch
      await page.click('[data-adr-brand="dr_dina"]');
      assert.equal(await page.locator('[data-adr-brand="dr_dina"].on').count(), 1);
      assert.equal(await page.locator('.adr-alert').count(), 1, 'only د. دينا alerts');
      await page.click('[data-adr-brand="sono"]'); assert.equal(await page.locator('.adr-alert').count(), 2);
      await page.click('[data-adr-brand="all"]');
      // ad row → details → again closes
      await page.locator('[data-adr-ad]').first().click();
      assert.equal(await page.locator('.adr-ad-d').count(), 1);
      assert.equal(/صرف اليوم اللي قبله/.test(await page.locator('.adr-ad-d').innerText()), money);
      await page.locator('[data-adr-ad]').first().click();
      assert.equal(await page.locator('.adr-ad-d').count(), 0);
      // «عرض الكل» → search, sorts, more, back
      await page.click('[data-adr-all]');
      await page.waitForSelector('[data-adr-q]');
      assert.equal(await page.locator('#adr-all-rows [data-adr-ad]').count(), 10, '10 per page');
      await page.click('[data-adr-more]');
      assert.equal(await page.locator('#adr-all-rows [data-adr-ad]').count(), 14);
      await page.locator('[data-adr-q]').pressSequentially('التأمين');
      assert.equal(await page.locator('#adr-all-rows [data-adr-ad]').count(), 1, 'typed search');
      await page.locator('[data-adr-q]').fill(''); await page.locator('[data-adr-q]').dispatchEvent('input');
      const sorts = await page.locator('[data-adr-sort]').count();
      assert.equal(sorts, money ? 3 : 2, 'no cost sort without money');
      for (let i = 0; i < sorts; i++) { await page.locator('[data-adr-sort]').nth(i).click(); assert.equal(await page.locator('[data-adr-sort].on').count(), 1); }
      await page.click('[data-adr-sort="results"]');
      assert.equal(await page.locator('#adr-all-rows [data-adr-ad] b').first().textContent(), 'ريل تقويم ولا زراعة — بوست أصلي');
      await noOverflow(page, tag + ' all');
      // back arrow sits on the far right (owner 2026-11-30), ✕ on the other side
      const bx = await page.locator('[data-adr-back]').boundingBox(), cx = await page.locator('[data-adr-close]').boundingBox();
      assert(bx.x > cx.x, 'back arrow right of ✕');
      await page.click('[data-adr-back]');
      await page.waitForSelector('.adr-kpis');
      // the day: «النهارده لحد دلوقتي», then the date field, then «امبارح»
      await page.click('[data-adr-day]:first-child');
      await page.waitForFunction(() => calls.filter(c => c.startsWith('adsDailyReport')).length === 2);
      assert.match(await sheetText(page), /النهارده/);
      assert.match(await page.locator('.adr-fresh').innerText(), /أرقام النهارده لحد وقت التحديث ده بس/, 'stale note when the sync is > 2 h old');
      await page.locator('[data-adr-date]').fill('2026-12-01');
      await page.waitForFunction(() => calls.some(c => c.startsWith('adsDailyReport:2026-12-01')));
      await page.waitForSelector('[data-adr-day]:last-child');
      await page.click('[data-adr-day]:last-child');
      const yday = await page.evaluate(() => { const t = new Date(new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }) + 'T00:00:00Z'); t.setUTCDate(t.getUTCDate() - 1); return t.toISOString().slice(0, 10); });
      await page.waitForFunction(y => calls[calls.length - 1].startsWith('adsDailyReport:' + y), yday);
      const nReads = (await calls(page)).filter(c => c.startsWith('adsDailyReport')).length;
      // close: ✕, then scrim, then Esc
      await page.click('[data-adr-close]'); assert.equal(await page.locator('.adr-sheet').count(), 0, '✕ closes');
      await page.click('[data-adr-open]'); await page.waitForSelector('.adr-kpis');
      await page.mouse.click(5, width > 800 ? 890 : 5); assert.equal(await page.locator('.adr-sheet').count(), 0, 'scrim closes');
      await page.click('[data-adr-open]'); await page.waitForSelector('.adr-kpis');
      await page.keyboard.press('Escape'); assert.equal(await page.locator('.adr-sheet').count(), 0, 'Esc closes');
      assert.equal((await calls(page)).filter(c => c.startsWith('adsDailyReport')).length, nReads, 'reopening does not reload');
      // English digits only
      await page.click('[data-adr-open]'); await page.waitForSelector('.adr-kpis');
      assert(!/[٠-٩]/.test(await sheetText(page) + await page.locator('.adr-card').innerText()), 'English digits ' + tag);
      if (process.env.SHOTS && (role === 'general_manager' || role === 'page_manager')) {
        const dir = process.env.SHOTS; fs.mkdirSync(dir, { recursive: true });
        const p2 = await open(browser, width, role, screen, 2);
        const n = screen + '-' + (role === 'page_manager' ? 'pm-' : '') + (width > 800 ? 'desktop' : 'mobile');
        await p2.page.screenshot({ path: path.join(dir, 'adr-card-' + n + '.png') });
        await p2.page.click('[data-adr-open]'); await p2.page.waitForSelector('.adr-kpis');
        if (width < 800) await p2.page.addStyleTag({ content: '.adr-root{position:static}.adr-root .adr-sheet{position:static;max-height:none}.adr-root .adr-scrim{display:none}#view-container{display:none}' });
        await p2.page.screenshot({ path: path.join(dir, 'adr-sheet-' + n + '.png'), fullPage: width < 800 });
        await p2.page.close();
      }
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
    // the server function not applied yet: the card says so, the screen keeps working
    {
      const { page } = await open(browser, 1440, 'general_manager', 'metaads').catch(() => ({}));
      if (page) {
        await page.evaluate(() => { SSMPDAdsDaily._reset(); SSMPDDb.adsDailyReport = async () => { throw new Error('Could not find the function public.ads_daily_report in the schema cache'); }; SSMPDRenderMetaAds.render(document.getElementById('view-container')); });
        await page.waitForFunction(() => /لسه مش مفعّل على السيرفر/.test((document.querySelector('.adr-card') || {}).textContent || ''));
        assert.equal(await page.locator('.mx-shell').count(), 1);
        await page.click('[data-adr-open]'); assert.match(await sheetText(page), /لسه مش مفعّل على السيرفر/);
        await page.click('[data-adr-close]'); await page.close();
      }
    }
    console.log('ads-daily-report-ui: OK');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
