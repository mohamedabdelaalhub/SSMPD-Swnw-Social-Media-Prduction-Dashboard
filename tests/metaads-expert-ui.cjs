// Meta Ads screen — «ستايل سونو الهادي» تصور v2 المعتمد (owner 2026-12-06 «تمام للكل — طبق بالترتيب», mockup docs/ui-references/mockups/calm-metaads-v2.html).
// Real render-metaads.js + render-adsroi.js + every page stylesheet in index order, mocked SSMPDDb, as every role that opens this tab
// (page_manager, approver, general_manager, super_admin) at 1440 and 390. Presses every button: back arrow (far right), period, tabs,
// «فلترة» → sheet (account / campaign with typed search / specialty / objective in Arabic / status / date chip) → chips ✕, «تصفير الفلاتر»,
// «اعرض N إعلان», ✕ / scrim / Esc, «كل الأرقام (10)», «أفضل 3» / «محتاج انتباه» (500 ج rule), «كل الإعلانات» (search, sort, pages /
// «عرض 10 كمان»), «تفاصيل الإعلان» (19 fields + linked content) → ✕, specialty «كل الأرقام», (super admin) «حفظ» of the Meta read token,
// and checks the same reads / RPC go out once. SHOTS=<dir> also saves screenshots (super_admin).
// Tabs v2 (owner 2026-12-06 «موافق على الاتنين، كمّل», mockup calm-metaads-tabs-v2.html): «أداء الكرييتف» = «أفضل 3 تصاميم» / «محتاج انتباه»
// (500 ج.م rule) / «كل التصاميم» (search, sort, pages / «عرض 10 كمان») → details (12 fields + linked content) → ✕; «العائد على الصرف» = calm
// hero (period + page), «حدود الصرف», «ملخص الحالة», «أعلى 5 حملات», «كل الحملات» (search, sort, pages) → campaign details → ✕.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'ads-roi', 'metaads-expert', 'dashboard-theme', 'dashboard-glass', 'swnw-calm']; // same order as index.html
const N = 23;

async function open(browser, width, role, dpr) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: dpr || 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://mx.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#EEF0F3"><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://mx.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(([role, N]) => {
    window.calls = [];
    const rec = (n, a) => { calls.push(n + (a && a.length ? ':' + JSON.stringify(a) : '')); };
    const ad = i => {
      const spend = i === 21 ? 300 : 9000 - i * 350, leads = i === 20 || i === 21 ? 0 : 30 - i;
      return { ad_id: 'ad' + i, campaign_id: 'c' + (i % 3), account_name: 'Swnw Clinics', campaign_name: ['علاج طبيعي — رسايل — نوفمبر', 'أسنان — ليدز — نوفمبر', 'جلدية — وعي — نوفمبر'][i % 3],
        adset_name: 'حدائق الأهرام 25–55 سنة', ad_name: 'إعلان ' + (i + 1), creative_title: 'CG-' + i, specialty: ['علاج طبيعي', 'أسنان', 'جلدية'][i % 3], objective: i % 2 ? 'LEAD_GENERATION' : 'OUTCOME_ENGAGEMENT',
        status: i === 4 ? 'PAUSED' : 'ACTIVE', start_date: i < 3 ? '2026-11-10' : i === 22 ? '2026-12-01' : '2026-10-01', spend, reach: 38410 - i * 1000, impressions: 96220, clicks: 1702, ctr: 0.0177, cpc: 2.86, cpm: 50.51,
        msg_conv: 47 - i, cost_per_msg_conv: 103, leads, cost_per_lead: leads ? spend / leads : null };
    };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDBackNav = { back: () => { window.navBack = (window.navBack || 0) + 1; return true; } };
    window.SSMPDGotoContent = id => { window.gotoContent = id; };
    window.SSMPDDb = {
      listMetaAdPerformance: async () => { rec('listMetaAdPerformance'); return Array.from({ length: N }, (_, i) => ad(i)); },
      listMetaSpecialtyPerformance: async () => { rec('listMetaSpecialtyPerformance'); return [{ specialty: 'أسنان', objective: 'OUTCOME_ENGAGEMENT', ads: 3, spend: 3210, msg_conv: 22, leads: 14, weighted_cost_per_msg_conv: 146, weighted_cost_per_lead: 229, ctr_pct: 1.4, cpc: 3, cpm: 40 }]; },
      listMetaCreativePerformance: async () => { rec('listMetaCreativePerformance'); return [{ creative_group_id: 'CG-PT-HOOK', specialty: 'علاج طبيعي', hook_type: 'سؤال', content_angle: 'ألم', creative_type: 'ريل', runs: 2, spend: 4860, results: 47, msg_conv: 47, leads: 19, weighted_cost_per_result: 103 }]
        .concat(Array.from({ length: 13 }, (_, k) => { const i = k + 1, spend = i === 13 ? 300 : 3000 - i * 150, results = i === 5 || i === 12 || i === 13 ? 0 : 10 + i * 3;
          return { creative_group_id: 'CG-' + (101 + i), specialty: ['علاج طبيعي', 'أسنان', 'جلدية'][i % 3], hook_type: ['سؤال', 'رقم صادم', 'قبل وبعد', 'قصة مريض', 'عرض'][i % 5], content_angle: ['السعر', 'النتيجة', 'الخوف'][i % 3],
            creative_type: ['فيديو', 'صورة', 'كاروسيل'][i % 3], runs: i % 5 + 1, spend, results, msg_conv: Math.round(results * 0.6), leads: results - Math.round(results * 0.6), weighted_cost_per_result: results ? Math.round(spend / results * 100) / 100 : null }; })); },
      listMetaLeadAttribution: async () => { rec('listMetaLeadAttribution'); return [{ customer_name: 'عميل', received_at: '2026-11-20', matched_meta_ad_id: 'ad0', matched_ad_name: 'إعلان 1', matched_campaign_name: 'علاج طبيعي — رسايل — نوفمبر', matched_specialty: 'علاج طبيعي' }, { customer_name: 'عميل 2', received_at: '2026-11-21' }]; },
      listContentMetaPerformance: async () => { rec('listContentMetaPerformance'); return [{ meta_ad_id: 'ad0', content_id: 'p1', content_title: '5 تمارين لآلام الضهر في البيت' }, { creative_group_id: 'CG-PT-HOOK', content_id: 'p2', content_title: 'ريل الضهر' }]; },
      adsRoiByCampaign: async (from, to) => { rec('adsRoiByCampaign', [from == null ? 'all' : 'range']); return [
        { campaign_id: 'A', campaign_name: 'SONO | PHY1 | علاج طبيعي', brand: 'sono', spend: 12000, msg_started: 131, form_leads: 0, attributed_leads: 131, booked_leads: 30, attended_leads: 25, revenue: 70000, cost_per_booking: 400, roas: 5.8 },
        { campaign_id: 'B', campaign_name: 'DINA | DEN1 | أسنان', brand: 'dr_dina', spend: 6420, msg_started: 0, form_leads: 81, attributed_leads: 81, booked_leads: 11, attended_leads: 8, revenue: 26500, cost_per_booking: 584, roas: 4.1 }]
        .concat(Array.from({ length: 10 }, (_, k) => ({ campaign_id: 'Z' + k, campaign_name: 'SONO | TS' + k + ' | تجربة ' + (k + 1), brand: 'sono', spend: 0, msg_started: 0, form_leads: 0, attributed_leads: 0, booked_leads: 0, attended_leads: 0, revenue: 0, cost_per_booking: null, roas: null }))); },
      adsActualLimitsStatus: async () => { rec('adsActualLimitsStatus'); return [{ label: 'سونو — يومي', brand: 'sono', amount: 600, spent: 420, pct: 70 }]; },
      adsRoiTargets: async () => { rec('adsRoiTargets'); return [{ code: 'PHY1', target: 120 }]; },
      saveMetaAdsToken: async v => { rec('saveMetaAdsToken', [v.length]); return true; }
    };
  }, [role, N]);
  await page.addScriptTag({ path: 'assets/js/content/render-adsroi.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-metaads.js' });
  await page.evaluate(() => SSMPDRenderMetaAds.render(document.querySelector('main')));
  await page.waitForSelector('.mx-flow');
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);
const meta = page => page.locator('#ma-tools .mxc-meta').textContent();
const count = async page => Number((await meta(page)).match(/^(\d+) إعلان/)[1]);
const names = loc => loc.locator('.t b').allTextContents();
const visibleIn = async (page, sel) => page.locator(sel).evaluateAll(els => els.filter(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.left >= -1 && r.right <= innerWidth + 1; }).length);

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'approver', 'general_manager', 'super_admin']) for (const width of [1440, 390]) {
      const phone = width <= 720, tag = role + '@' + width, su = role === 'super_admin', shots = process.env.SHOTS && su;
      const { page, errors } = await open(browser, width, role, shots ? 2 : 1);
      const shot = async name => { if (shots) { await page.mouse.move(0, 0); await page.waitForTimeout(80); await page.screenshot({ path: path.join(process.env.SHOTS, 'calm-metaads-built-' + name + '-' + (phone ? 'mobile' : 'desktop') + '.png'), fullPage: name === 'main' || name === 'all' }); } };
      const shot2 = async name => { if (shots) { await page.mouse.move(0, 0); await page.waitForTimeout(80); await page.screenshot({ path: path.join(process.env.SHOTS, 'calm-metaads-tabs-built-' + name + '-' + (phone ? 'mobile' : 'desktop') + '.png'), fullPage: !/detail/.test(name) }); } };
      // Same reads as before, once each.
      const first = await calls(page);
      for (const n of ['listMetaAdPerformance', 'listMetaSpecialtyPerformance', 'listMetaCreativePerformance', 'listMetaLeadAttribution', 'listContentMetaPerformance', 'adsRoiByCampaign:["range"]', 'adsActualLimitsStatus', 'adsRoiTargets'])
        assert.equal(first.filter(c => c === n).length, 1, n + ' once ' + tag);
      // Header card: title + back arrow at the far right (owner 2026-11-30).
      assert.equal(await page.locator('#ma-head-title').innerText(), 'إعلانات Meta Ads');
      const head = await page.locator('.mxc-head').boundingBox(), back = await page.locator('[data-ma-page-back]').boundingBox();
      assert(head.x + head.width - (back.x + back.width) < 40, 'back arrow far right ' + tag);
      // ROI hero card: same totals, English digits; all four periods fully visible (2×2 on phones).
      const flow = await page.locator('.mx-flow').innerText();
      assert.match(flow, /الصرف\s*18,420\s*ج\.م/); assert.match(flow, /من 12 حملة/); assert.match(flow, /الليدز\s*212/); assert.match(flow, /131 ماسنجر · 81 فورم/);
      assert.match(flow, /الحجوزات\s*41/); assert.match(flow, /19% من الليدز · حضر 33/); assert.match(flow, /الإيراد\s*96,500/); assert.match(flow, /5\.2×/); assert.match(flow, /كل 1 ج\.م رجّع 5\.2 ج\.م/); assert.match(flow, /الإيراد\s*96,500\s*ج\.م/); assert.match(flow, /تكلفة الحجز 449\.27 ج\.م/); assert(!/\d\s*ج(?!\.م)/.test(flow), "money in the top line is always ج.م");
      assert.equal(await visibleIn(page, '[data-ma-period]'), 4, 'all four periods visible ' + tag);
      assert(!/[٠-٩]/.test(await page.locator('.mx-shell').innerText()), 'English digits only ' + tag);
      await page.locator('[data-ma-period="all"]').click();
      await page.waitForFunction(() => calls.includes('adsRoiByCampaign:["all"]'));
      await page.waitForSelector('[data-ma-period="all"].on');
      await page.locator('[data-ma-period="28"]').click(); await page.waitForSelector('[data-ma-period="28"].on');
      // Tabs: 7 for the super admin, 6 otherwise.
      const tabs = await page.locator('[data-ma-tab]').evaluateAll(b => b.map(x => x.getAttribute('data-ma-tab')));
      assert.deepEqual(tabs, ['ads', 'specialty', 'creative', 'leads', 'roi', 'content'].concat(su ? ['token'] : []), 'tabs ' + tag);
      assert.equal(await page.locator('#ma-token').count(), su ? 1 : 0, 'token box only for the super admin');
      assert.match(await page.locator('[data-ma-tab="ads"] .mxc-n').innerText(), new RegExp('^' + N + '$'));
      for (const [key, text] of [['specialty', 'الأداء حسب التخصص'], ['creative', 'أداء الكرييتف (حسب Creative Group)'], ['leads', 'إسناد الليدز لإعلانات Meta'], ['roi', ''], ['content', 'الربط بالمحتوى']]) {
        await page.locator(`[data-ma-tab="${key}"]`).click();
        assert(await page.locator(`[data-ma-pane="${key}"]`).isVisible(), key + ' pane visible');
        assert(await page.locator('[data-ma-pane="ads"]').isHidden(), 'ads pane hidden on ' + key);
        assert(await page.locator('#ma-tools').isHidden(), 'filter tools only on the ads tab');
        if (key === 'roi') { await page.waitForSelector('#ma-roi .roi-tab'); assert.equal(await page.locator('#ma-roi .roi-tab h2').innerText(), 'العائد على الصرف', 'ROI card carries its own title'); continue; }
        assert.match(await page.locator(`[data-ma-pane="${key}"] .mxc-pane-h`).innerText(), new RegExp('^' + text.replace(/[()]/g, '.') + '$'));
      }
      // Specialty card: 3 numbers + «كل الأرقام» opens the other 7.
      await page.locator('[data-ma-tab="specialty"]').click();
      const sp = page.locator('[data-ma-pane="specialty"] .mxc-sp');
      assert.match(await sp.innerText(), /رسايل · 3 إعلان/, 'objective in Arabic');
      await sp.locator('summary').click(); assert.match(await sp.innerText(), /تكلفة الألف ظهور \(CPM\)\s*40 ج.م/);
      // ───── «أداء الكرييتف» (tabs v2) ─────
      await page.locator('[data-ma-tab="creative"]').click();
      const crPane = page.locator('[data-ma-pane="creative"]');
      assert.equal(await crPane.locator('table').count(), 0, 'no long table on the tab');
      assert.deepEqual(await names(page.locator('#ma-cr-best')), ['CG-112', 'CG-111', 'CG-110'], '«أفضل 3 تصاميم» = lowest cost per result');
      assert.deepEqual(await names(page.locator('#ma-cr-worst')), ['CG-106', 'CG-113', 'CG-102'], '500 ج.م rule: no results above 500 first (CG-114 spent 300 so it is not listed), then the highest cost per result');
      assert.match(await page.locator('#ma-cr-worst .mxc-row').first().innerText(), /مفيش نتايج[\s\S]*صرف 2,250 ج\.م/);
      assert.match(await page.locator('#ma-cr-best .mxc-row').first().innerText(), /31\.40 ج\.م/);
      assert.match(await crPane.locator('[data-ma-cr-all]').innerText(), /كل التصاميم \(14\)/);
      await noOverflow(page, tag + ' creative');
      await shot2('creative-main');
      // Card row → details (12 fields) → ✕.
      await page.locator('#ma-cr-best [data-ma-cr-open]').first().click();
      const crp = page.locator('#ma-ad-panel');
      assert(await crp.isVisible(), 'creative details open ' + tag); assert.match(await crp.locator('h3').innerText(), /CG-112/);
      assert.equal(await crp.getAttribute('aria-label'), 'تفاصيل التصميم');
      await crp.locator('[data-ma-panel-close]').click(); assert(await crp.isHidden(), '✕ closes the creative details');
      // «كل التصاميم»: 10 per page / «عرض 10 كمان», sort, typed search, details with linked content.
      await crPane.locator('[data-ma-cr-all]').click();
      assert.equal(await page.locator('#ma-head-title').innerText(), 'كل التصاميم');
      assert.match(await page.locator('#ma-head-sub').innerText(), /14 تصميم/);
      assert(await page.locator('#ma-roi-strip').isHidden() && await crPane.isHidden(), 'full view replaces the main screen');
      const crRows = () => page.locator('#ma-cr-table [data-ma-cr]');
      assert.equal(await crRows().count(), 10, '10 per page ' + tag);
      assert.equal((await crRows().first().locator('.t b').innerText()), 'CG-PT-HOOK', 'highest spend first');
      if (phone) {
        assert.equal(await page.locator('#ma-cr-table .mxc-pages').count(), 0);
        await page.locator('[data-ma-crmore]').click(); assert.equal(await crRows().count(), 14); assert.equal(await page.locator('[data-ma-crmore]').count(), 0);
      } else {
        await page.locator('[data-ma-crpage="2"]:not([aria-label])').click(); assert.equal(await crRows().count(), 4); assert.match(await page.locator('#ma-cr-table .mxc-pager .info').innerText(), /عرض 11–14 من 14/);
        await page.locator('#ma-cr-table [aria-label="الصفحة السابقة"]').click(); assert.equal(await crRows().count(), 10);
      }
      await page.locator('[data-ma-crsort="cpr"]').click(); assert.equal(await crRows().first().locator('.t b').innerText(), 'CG-112', 'lowest cost per result first');
      await page.locator('[data-ma-crsort="runs"]').click(); assert.equal(await crRows().first().locator('.t b').innerText(), 'CG-105', 'most runs first');
      await page.locator('[data-ma-crsort="spend"]').click();
      await page.locator('#ma-cr-q').fill('قصه'); assert.equal(await crRows().count(), 3, 'typed search on the hook (ة/ه ignored)');
      await page.locator('#ma-cr-q').fill('ززز'); assert.match(await page.locator('#ma-cr-table').innerText(), /مفيش تصميم بالاسم ده/);
      await page.locator('#ma-cr-q').fill('cg-pt'); assert.equal(await crRows().count(), 1, 'search by Creative Group');
      await noOverflow(page, tag + ' creative all');
      await page.locator('#ma-cr-q').fill('');
      await shot2('creative-all');
      await crRows().first().click();
      assert(await crp.isVisible());
      assert.deepEqual(await crp.locator('.mx-facts dt').allTextContents(), ['Creative Group', 'التخصص', 'Hook', 'الزاوية', 'النوع', 'مرّات التشغيل', 'الإنفاق', 'النتائج', 'محادثات', 'Leads', 'تكلفة النتيجة', 'المحتوى المرتبط'], 'all 12 columns');
      assert.deepEqual(await crp.locator('.mxc-grp h4').allInnerTexts(), ['التصميم', 'الأداء', 'المحتوى المرتبط']);
      assert.match(await crp.innerText(), /4,860 ج\.م/); assert.match(await crp.innerText(), /103 ج\.م/);
      await noOverflow(page, tag + ' creative details');
      await shot2('creative-detail');
      await crp.locator('[data-goto-content]').click(); assert.equal(await page.evaluate(() => window.gotoContent), 'p2', 'linked content opens');
      await page.keyboard.press('Escape'); assert(await crp.isHidden(), 'Esc closes');
      await crRows().nth(1).click(); await page.locator('#ma-scrim').click({ position: { x: width - 5, y: 5 } }); assert(await crp.isHidden(), 'outside click closes');
      await page.locator('[data-ma-page-back]').click();
      assert.equal(await page.locator('#ma-head-title').innerText(), 'إعلانات Meta Ads', 'back → the creative tab');
      assert(await crPane.isVisible(), 'creative tab still selected');
      // Leads: no technical column name.
      await page.locator('[data-ma-tab="leads"]').click();
      assert(!/meta_ad_id/.test(await page.locator('[data-ma-pane="leads"]').innerText()), 'no column name in the leads note');
      // ───── «العائد على الصرف» (tabs v2): same RPC rows, calm cards ─────
      await page.locator('[data-ma-tab="roi"]').click();
      const roi = page.locator('#ma-roi');
      assert.equal(await roi.locator('.roi-kpi').count(), 5); assert.equal(await roi.locator('.roi-kpi.hero').count(), 1);
      const roiTxt = await roi.locator('.roi-tab').innerText();
      assert.match(roiTxt, /الصرف\s*18,420 ج\.م/); assert.match(roiTxt, /من 12 حملة/); assert.match(roiTxt, /131 ماسنجر · 81 فورم/); assert.match(roiTxt, /19% من الليدز · حضر 33/);
      assert.match(roiTxt, /تكلفة الحجز\s*449\.27 ج\.م/); assert.match(roiTxt, /تكلفة الحضور 558\.18 ج\.م/); assert.match(roiTxt, /5\.2×/); assert.match(roiTxt, /إيراد 96,500 ج\.م/);
      assert.equal(await visibleIn(page, '#ma-roi [data-roi-period]'), 4, 'all four periods visible ' + tag);
      assert(await page.locator('#ma-roi-strip').isHidden(), 'top line hidden on the ROI tab (same numbers in its card)');
      assert.match(await roi.locator('.roi-limits').innerText(), /سونو — يومي[\s\S]*آمن[\s\S]*420 من 600 ج\.م/);
      assert.match(await roi.locator('.roi-status').innerText(), /PHY1[\s\S]*فوق الهدف[\s\S]*زيادة 280 ج\.م لكل حجز/);
      assert.equal(await roi.locator('.roi-top [data-ma-camp]').count(), 5, '«أعلى 5 حملات»');
      assert.match(await roi.locator('.roi-top [data-ma-camp]').first().innerText(), /PHY1[\s\S]*12,000 ج\.م[\s\S]*5\.8×/);
      assert.match(await roi.locator('[data-ma-roi-all]').innerText(), /كل الحملات \(12\)/);
      await noOverflow(page, tag + ' roi');
      await shot2('roi-main');
      await roi.locator('[data-roi-brand="dr_dina"]').click(); await page.waitForTimeout(50);
      assert.match(await page.locator('.mx-flow').innerText(), /الصرف\s*6,420/, 'top card follows the page filter');
      assert.equal(await roi.locator('.roi-top [data-ma-camp]').count(), 1, 'page filter keeps only د. دينا campaigns');
      await roi.locator('[data-roi-brand=""]').click(); await page.waitForTimeout(50);
      await roi.locator('[data-roi-period="28"]').click(); await page.waitForSelector('#ma-roi [data-roi-period="28"].on');
      // Top-5 row → campaign details → ✕.
      await roi.locator('.roi-top [data-ma-camp]').first().click();
      const cpp = page.locator('#ma-ad-panel');
      assert(await cpp.isVisible(), 'campaign details open ' + tag); assert.equal(await cpp.getAttribute('aria-label'), 'تفاصيل الحملة');
      await cpp.locator('[data-ma-panel-close]').click(); assert(await cpp.isHidden(), '✕ closes the campaign details');
      // «كل الحملات»: pages / «عرض 10 كمان», sort, typed search.
      await roi.locator('[data-ma-roi-all]').click();
      assert.equal(await page.locator('#ma-head-title').innerText(), 'كل الحملات');
      assert.match(await page.locator('#ma-head-sub').innerText(), /12 حملة · آخر 28 يوم · الكل/);
      const cRows = () => page.locator('#ma-camp-table [data-ma-camp]');
      assert.equal(await cRows().count(), 10, '10 per page ' + tag);
      assert.match(await cRows().first().innerText(), /PHY1/, 'highest spend first');
      if (phone) {
        await page.locator('[data-ma-campmore]').click(); assert.equal(await cRows().count(), 12);
      } else {
        await page.locator('[data-ma-camppage="2"]:not([aria-label])').click(); assert.equal(await cRows().count(), 2);
        await page.locator('#ma-camp-table [aria-label="الصفحة السابقة"]').click(); assert.equal(await cRows().count(), 10);
      }
      await page.locator('[data-ma-campsort="cpb"]').click(); assert.match(await cRows().first().innerText(), /PHY1/, 'lowest cost per booking first');
      await page.locator('[data-ma-campsort="roas"]').click(); assert.match(await cRows().first().innerText(), /PHY1/, 'highest return first');
      await page.locator('[data-ma-campsort="spend"]').click();
      await page.locator('#ma-camp-q').fill('اسنان'); assert.equal(await cRows().count(), 1, 'typed search (أ ignored)');
      await page.locator('#ma-camp-q').fill('den1'); assert.equal(await cRows().count(), 1, 'search by code');
      await page.locator('#ma-camp-q').fill('ززز'); assert.match(await page.locator('#ma-camp-table').innerText(), /مفيش حملة بالاسم ده/);
      await page.locator('#ma-camp-q').fill('');
      await noOverflow(page, tag + ' roi all');
      await shot2('roi-all');
      await cRows().nth(1).click();
      assert(await cpp.isVisible());
      assert.deepEqual(await cpp.locator('.mx-facts dt').allTextContents(), ['الحملة', 'الكود', 'الصفحة', 'الصرف', 'ليدز', 'ماسنجر', 'فورم', 'تكلفة الليد', 'حجوزات', 'حضر', 'تكلفة الحضور', 'الإيراد', 'العائد', 'تكلفة الحجز', 'الهدف', 'الحالة']);
      const cTxt = await cpp.innerText();
      assert.match(cTxt, /DEN1/); assert.match(cTxt, /د\. دينا/); assert.match(cTxt, /6,420 ج\.م/); assert.match(cTxt, /مفيش هدف للحملة دي/); assert.match(cTxt, /4\.1×/);
      await noOverflow(page, tag + ' roi details');
      await shot2('roi-detail');
      await page.keyboard.press('Escape'); assert(await cpp.isHidden(), 'Esc closes');
      await cRows().first().click(); assert.match(await cpp.innerText(), /فوق الهدف/);
      await page.locator('#ma-scrim').click({ position: { x: width - 5, y: 5 } }); assert(await cpp.isHidden(), 'outside click closes');
      await page.locator('[data-ma-page-back]').click();
      assert.equal(await page.locator('#ma-head-title').innerText(), 'إعلانات Meta Ads', 'back → the ROI tab');
      assert(await roi.isVisible());
      if (su) {
        await page.locator('[data-ma-tab="token"]').click();
        await page.locator('#ma-token').fill('x'.repeat(40)); await page.locator('#ma-token-save').click();
        await page.waitForFunction(() => calls.includes('saveMetaAdsToken:[40]'));
        await page.waitForFunction(() => /اتحفظ/.test(document.getElementById('ma-token-msg').textContent));
      }
      // Back arrow: another tab → «تفاصيل الإعلانات».
      await page.locator('[data-ma-page-back]').click();
      assert(await page.locator('[data-ma-pane="ads"]').isVisible(), 'back returns to the ads tab'); assert(await page.locator('#ma-roi-strip').isVisible(), 'top line back on the ads tab');
      assert.equal(await page.locator('[data-ma-tab="ads"]').getAttribute('aria-selected'), 'true');
      assert(await page.locator('#ma-tools').isVisible());
      // Numbers: 4 always, «كل الأرقام (10)» opens the other 6 in place.
      assert.deepEqual(await page.locator('#ma-kpis .mxc-kpi-row:not(.six) dt').allInnerTexts(), ['إجمالي الإنفاق', 'تكلفة المحادثة', 'تكلفة الليد', 'النقرات']);
      assert(await page.locator('#ma-kpis-more').isHidden());
      await page.locator('[data-ma-kpis-more]').click();
      assert(await page.locator('#ma-kpis-more').isVisible());
      assert.equal(await page.locator('#ma-kpis .mxc-stat:visible').count(), 10, '10 numbers ' + tag);
      assert.deepEqual(await page.locator('#ma-kpis-more dt').allInnerTexts(), ['الوصول (Reach)', 'الظهور (Impressions)', 'محادثات ماسنجر', 'بيانات تواصل (ليدز)', 'عدد الحملات', 'عدد الإعلانات']);
      assert.equal(await page.locator('#ma-kpis .mxc-stat dd').evaluateAll(ds => ds.filter(d => d.scrollWidth > d.clientWidth + 1).length), 0, 'every number fits ' + tag);
      await page.locator('[data-ma-kpis-more]').click(); assert(await page.locator('#ma-kpis-more').isHidden(), '«أقل» closes');
      // «أفضل 3» = lowest cost per lead; «محتاج انتباه» = no leads above 500 ج first, then highest cost per lead.
      assert.deepEqual(await names(page.locator('#ma-best')), ['إعلان 23', 'إعلان 20', 'إعلان 19']);
      assert.deepEqual(await names(page.locator('#ma-worst')), ['إعلان 21', 'إعلان 1', 'إعلان 2'], '500 ج.م rule: «إعلان 21» spent 2,000 with no leads; «إعلان 22» spent 300 so it is not listed');
      assert.match(await page.locator('#ma-worst .mxc-row').first().innerText(), /مفيش ليدز/);
      await shot('main');
      // «أفضل 3» row → details → ✕.
      await page.locator('#ma-best [data-ma-open]').first().click();
      assert(await page.locator('#ma-ad-panel').isVisible()); assert.match(await page.locator('#ma-ad-panel h3').innerText(), /إعلان 23/);
      await page.locator('[data-ma-panel-close]').click(); assert(await page.locator('#ma-ad-panel').isHidden(), '✕ closes the details');

      // ───── «فلترة» sheet ─────
      assert.equal(await count(page), N);
      await page.locator('#ma-tools [data-ma-filter-open]').click();
      const fs_ = page.locator('#ma-filter-sheet');
      assert(await fs_.isVisible(), 'filter sheet opens ' + tag); await noOverflow(page, tag + ' filter');
      assert(await fs_.locator('[data-ma-sheet-close]').isVisible(), '✕ visible');
      assert.deepEqual(await fs_.locator('#ma-f-objective .mxc-opt').allInnerTexts(), ['الكل', 'ليدز (فورم)', 'رسايل'], 'objectives in Arabic');
      assert.deepEqual(await fs_.locator('#ma-f-status .mxc-opt').allInnerTexts(), ['الكل', 'شغال', 'متوقف']);
      assert.match(await fs_.locator('.mxc-date-chip').innerText(), /أي تاريخ/); assert(!/mm\/dd/i.test(await fs_.innerText()));
      await fs_.locator('[data-ma-sheet-close]').click(); assert(await fs_.isHidden(), '✕ closes the filter sheet');
      await page.locator('#ma-tools [data-ma-filter-open]').click();
      // Campaign: typed search (ignores أ/إ/آ, ة/ه), then pick.
      await page.locator('#ma-f-camp-q').fill('اسنان');
      assert.deepEqual(await page.locator('#ma-f-campaign [data-q]:visible').allTextContents(), ['أسنان — ليدز — نوفمبر8']);
      await page.locator('#ma-f-camp-q').fill('زززز'); assert(await page.locator('[data-ma-camp-none]').isVisible());
      await page.locator('#ma-f-camp-q').fill('اسنان');
      await page.locator('#ma-f-campaign [data-v="أسنان — ليدز — نوفمبر"]').click();
      assert.equal(await count(page), 8); assert.match(await page.locator('[data-ma-tab="ads"] .mxc-n').innerText(), /^8$/, 'tab count follows the filters');
      assert.equal(await page.locator('#ma-f-apply').innerText(), 'اعرض 8 إعلان');
      await page.locator('#ma-f-apply').click(); assert(await fs_.isHidden(), '«اعرض» closes');
      assert.equal(await page.locator('#ma-tools .mxc-chip.act').innerText(), 'الحملة: أسنان — ليدز — نوفمبر');
      await page.locator('#ma-tools [data-ma-chip-x="campaign"]').click(); assert.equal(await count(page), N, 'chip ✕ removes the filter');
      await page.locator('#ma-tools [data-ma-filter-open]').click();
      await page.locator('#ma-f-specialty [data-v="جلدية"]').click(); assert.equal(await count(page), 7);
      await page.locator('#ma-f-specialty [data-v=""]').click();
      await page.locator('#ma-f-objective [data-v="OUTCOME_ENGAGEMENT"]').click(); assert.equal(await count(page), 12);
      await page.locator('#ma-f-objective [data-v=""]').click();
      await page.locator('#ma-f-status [data-v="PAUSED"]').click(); assert.equal(await count(page), 1);
      await page.locator('#ma-f-status [data-v=""]').click();
      await page.locator('#ma-f-account [data-v="Swnw Clinics"]').click(); assert.equal(await count(page), N);
      await page.locator('#ma-f-date').fill('2026-11-01'); await page.locator('#ma-f-date').dispatchEvent('change');
      assert.equal(await count(page), 4); assert.match(await page.locator('#ma-filter-sheet .mxc-date-chip').innerText(), /من 1 نوفمبر 2026/);
      assert.match(await page.locator('#ma-kpis-more').textContent(), /عدد الإعلانات\s*4/);
      await shot('filter');
      await page.locator('#ma-scrim').click({ position: { x: 5, y: 5 } }); assert(await fs_.isHidden(), 'outside click closes');
      assert.equal(await page.locator('#ma-tools .mxc-chip.act').count(), 2, 'account + date chips');
      assert.match(await page.locator('[data-ma-chip-x="fromDate"]').locator('xpath=..').innerText(), /من 1 نوفمبر 2026/);
      await page.locator('#ma-tools [data-ma-reset]').click(); assert.equal(await count(page), N, '«تصفير الفلاتر» brings every ad back');
      await page.locator('#ma-tools [data-ma-filter-open]').click(); await page.keyboard.press('Escape'); assert(await fs_.isHidden(), 'Esc closes');
      await page.locator('#ma-tools [data-ma-filter-open]').click(); await page.locator('#ma-f-status [data-v="PAUSED"]').click();
      await page.locator('#ma-f-reset').click(); assert.equal(await count(page), N, 'sheet «تصفير الفلاتر»'); await page.locator('#ma-f-apply').click();

      // ───── «كل الإعلانات» ─────
      await page.locator('[data-ma-all]').click();
      assert.equal(await page.locator('#ma-head-title').innerText(), 'كل الإعلانات');
      assert(await page.locator('#ma-roi-strip').isHidden() && await page.locator('[data-ma-pane="ads"]').isHidden(), 'full view replaces the main screen');
      const rows = () => page.locator('#ma-ads-table [data-ma-ad]');
      assert.equal(await rows().count(), 10, '10 per page ' + tag);
      assert.deepEqual((await names(page.locator('#ma-ads-table'))).slice(0, 2), ['إعلان 1', 'إعلان 2'], 'highest spend first');
      assert.deepEqual(await page.locator('#ma-ads-table .stc').allInnerTexts().then(t => [...new Set(t)].sort()), ['شغال', 'متوقف'].sort(), 'Arabic status pills');
      if (phone) {
        assert.equal(await page.locator('.mxc-pages').count(), 0);
        await page.locator('[data-ma-more]').click(); assert.equal(await rows().count(), 20);
        await page.locator('[data-ma-more]').click(); assert.equal(await rows().count(), N); assert.equal(await page.locator('[data-ma-more]').count(), 0);
      } else {
        await page.locator('[data-ma-page="3"]').click(); assert.equal(await rows().count(), 3); assert.match(await page.locator('.mxc-pager .info').innerText(), /عرض 21–23 من 23/);
        await page.locator('[aria-label="الصفحة السابقة"]').click(); assert.equal(await rows().count(), 10); assert.match(await page.locator('.mxc-pages .on').innerText(), /^2$/);
        await page.locator('[aria-label="الصفحة التالية"]').click(); assert.equal(await rows().count(), 3);
      }
      await page.locator('[data-ma-sort="cpl"]').click(); assert.equal((await names(page.locator('#ma-ads-table')))[0], 'إعلان 23', 'lowest cost per lead first');
      await page.locator('[data-ma-sort="new"]').click(); assert.equal((await names(page.locator('#ma-ads-table')))[0], 'إعلان 23', 'newest first');
      await page.locator('[data-ma-sort="spend"]').click();
      await page.locator('#ma-all-q').fill('اعلان 2'); assert.equal(await rows().count(), 5, 'typed search (إ ignored)');
      await page.locator('#ma-all-q').fill('جلديه'); assert.equal(await rows().count(), 7, 'search by campaign (ة/ه ignored)');
      await page.locator('#ma-all-q').fill('ززز'); assert.match(await page.locator('#ma-ads-table').innerText(), /مفيش إعلان بالاسم ده/);
      await page.locator('#ma-all-q').fill('');
      await page.locator('#ma-all-tools [data-ma-filter-open]').click(); assert(await fs_.isVisible(), 'filter from the full view');
      await page.locator('#ma-f-specialty [data-v="أسنان"]').click(); await page.locator('#ma-f-apply').click();
      assert.equal(await rows().count(), 8); await page.locator('#ma-all-tools [data-ma-chip-x="specialty"]').click(); assert.equal(await rows().count(), 10);
      await noOverflow(page, tag + ' all');
      await shot('all');
      // Row → «تفاصيل الإعلان»: 19 fields in 4 groups + linked content.
      await rows().first().click();
      const panel = page.locator('#ma-ad-panel');
      assert(await panel.isVisible(), 'details open ' + tag);
      assert.deepEqual(await panel.locator('.mx-facts dt').allTextContents(), ['الحملة', 'المجموعة الإعلانية', 'الإعلان', 'الكرييتف', 'التخصص', 'الهدف', 'الحالة',
        'الإنفاق', 'تكلفة المحادثة', 'تكلفة الليد (CPL)', 'تكلفة النقرة (CPC)', 'تكلفة الألف ظهور (CPM)', 'الوصول', 'الظهور', 'النقرات', 'نسبة النقر (CTR)', 'محادثات', 'ليدز (Leads)', 'المحتوى المرتبط']);
      assert.deepEqual(await panel.locator('.mxc-grp h4').allInnerTexts(), ['الإعلان', 'الصرف والتكلفة', 'الوصول والنتائج', 'المحتوى المرتبط']);
      const txt = await panel.innerText();
      assert.match(txt, /9,000 ج.م/); assert.match(txt, /الهدف\s*رسايل/); assert.match(txt, /شغال/); assert.match(txt, /1.77%/); assert.match(txt, /2.86 ج.م/);
      assert(!/ACTIVE|OUTCOME_/.test(txt), 'no raw Meta values');
      await noOverflow(page, tag + ' details');
      await shot('detail');
      await panel.locator('[data-goto-content]').click(); assert.equal(await page.evaluate(() => window.gotoContent), 'p1', 'linked content opens');
      await panel.locator('[data-ma-panel-close]').click(); assert(await panel.isHidden(), '✕ closes the details');
      await rows().nth(1).focus(); await page.keyboard.press('Enter'); assert(await panel.isVisible(), 'Enter opens');
      await page.keyboard.press('Escape'); assert(await panel.isHidden(), 'Esc closes');
      await rows().first().click(); await page.locator('#ma-scrim').click({ position: { x: width - 5, y: 5 } }); assert(await panel.isHidden(), 'outside click closes');
      // Back arrow (the sheets cover it, they close with their own ✕): full view → main screen → the dashboard's previous screen.
      await page.locator('[data-ma-page-back]').click(); assert.equal(await page.locator('#ma-head-title').innerText(), 'إعلانات Meta Ads', 'then the full view');
      assert(await page.locator('#ma-roi-strip').isVisible());
      await page.locator('[data-ma-page-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1, 'then the dashboard back arrow');
      await noOverflow(page, tag);
      assert(!/[٠-٩]/.test(await page.locator('.mx-shell').innerText()), 'English digits only ' + tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      // No write other than the token save.
      assert.deepEqual((await calls(page)).filter(c => !/^list|^adsRoi|^adsActual|^saveMetaAdsToken/.test(c)), [], 'no new RPC ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS Meta Ads calm v2 UI (page_manager/approver/general_manager/super_admin @1440/390): tabs v2 — creative «أفضل 3 تصاميم» / «محتاج انتباه» (500 ج.م) / «كل التصاميم» (search, 3 sorts, pages / «عرض 10 كمان») → 12-field details + linked content; ROI calm hero (5 numbers, period + page), limits, status, «أعلى 5 حملات», «كل الحملات» (search by name/code, 3 sorts, pages) → campaign details (16 facts) ✕/Esc/outside; back arrow far right (full view → tab → dashboard; sheets close with ✕), ROI hero = same RPC totals + 4 periods visible, 7 tabs (token + «حفظ» only for the super admin), specialty cards + «كل الأرقام», creative linked content, ROI section unchanged, 4 numbers + «كل الأرقام (10)», «أفضل 3» / «محتاج انتباه» (500 ج rule), «فلترة» sheet (typed campaign search, Arabic objectives/statuses, Arabic date chip, chips ✕, تصفير, اعرض N, ✕/scrim/Esc), «كل الإعلانات» (search, 3 sorts, 10 per page / عرض 10 كمان), «تفاصيل الإعلان» 19 fields + linked content (✕/Esc/outside/Enter), same reads once, no new RPC, English digits, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
