// Meta Ads screen redesign (owner 2026-11-29 «طبّق», mockup docs/ui-references/mockups/social-metaads-expert.html on claude/social-expert).
// Real render-metaads.js + render-adsroi.js + every page stylesheet in index order, mocked SSMPDDb, as two real roles that open this tab
// (page_manager, super_admin) at 1440 and 390. Presses every tab, filter, period, «تصفير الفلاتر», row → «تفاصيل الإعلان» → ✕, the back arrow,
// the content link and (super admin) «حفظ» of the Meta read token, and checks the same reads / RPC go out.
// SHOTS=<dir> also saves screenshots.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('playwright');
const CSS = ['styles', 'ui-motion', 'select-search', 'ads-roi', 'metaads-expert', 'dashboard-theme', 'dashboard-glass', 'swnw-calm']; // same order as index.html

async function open(browser, width, role, dpr) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: dpr || 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://mx.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#F4F7FD"><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://mx.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(role => {
    window.calls = [];
    const rec = (n, a) => { calls.push(n + (a && a.length ? ':' + JSON.stringify(a) : '')); };
    const ad = (i, o) => Object.assign({ ad_id: 'ad' + i, campaign_id: 'c' + (i % 3), account_name: 'Swnw Clinics', campaign_name: ['علاج طبيعي — رسايل — نوفمبر', 'أسنان — ليدز — نوفمبر', 'جلدية — وعي — نوفمبر'][i % 3],
      adset_name: 'حدائق الأهرام 25–55 سنة', ad_name: 'إعلان ' + (i + 1), creative_title: 'CG-' + i, specialty: ['علاج طبيعي', 'أسنان', 'جلدية'][i % 3], objective: i % 2 ? 'LEAD_GENERATION' : 'MESSAGES',
      status: i === 4 ? 'PAUSED' : 'ACTIVE', start_date: i < 3 ? '2026-11-10' : '2026-10-01', spend: 4860 - i * 400, reach: 38410 - i * 1000, impressions: 96220, clicks: 1702, ctr: 0.0177, cpc: 2.86, cpm: 50.51,
      msg_conv: 47 - i, cost_per_msg_conv: 103, leads: 19 - i, cost_per_lead: 256 }, o || {});
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDBackNav = { back: () => { window.navBack = (window.navBack || 0) + 1; return true; } };
    window.SSMPDGotoContent = id => { window.gotoContent = id; };
    window.SSMPDDb = {
      listMetaAdPerformance: async () => { rec('listMetaAdPerformance'); return Array.from({ length: 6 }, (_, i) => ad(i)); },
      listMetaSpecialtyPerformance: async () => { rec('listMetaSpecialtyPerformance'); return [{ specialty: 'أسنان', objective: 'MESSAGES', ads: 3, spend: 3210, msg_conv: 22, leads: 14, weighted_cost_per_msg_conv: 146, weighted_cost_per_lead: 229, ctr_pct: 1.4, cpc: 3, cpm: 40 }]; },
      listMetaCreativePerformance: async () => { rec('listMetaCreativePerformance'); return [{ creative_group_id: 'CG-PT-HOOK', specialty: 'علاج طبيعي', hook_type: 'سؤال', content_angle: 'ألم', creative_type: 'ريل', runs: 2, spend: 4860, results: 47, msg_conv: 47, leads: 19, weighted_cost_per_result: 103 }]; },
      listMetaLeadAttribution: async () => { rec('listMetaLeadAttribution'); return [{ customer_name: 'عميل', received_at: '2026-11-20', matched_meta_ad_id: 'ad0', matched_ad_name: 'إعلان 1', matched_campaign_name: 'علاج طبيعي — رسايل — نوفمبر', matched_specialty: 'علاج طبيعي' }, { customer_name: 'عميل 2', received_at: '2026-11-21' }]; },
      listContentMetaPerformance: async () => { rec('listContentMetaPerformance'); return [{ meta_ad_id: 'ad0', content_id: 'p1', content_title: '5 تمارين لآلام الضهر في البيت' }]; },
      adsRoiByCampaign: async (from, to) => { rec('adsRoiByCampaign', [from == null ? 'all' : 'range']); return [
        { campaign_id: 'A', campaign_name: 'SONO | PHY1 | علاج طبيعي', brand: 'sono', spend: 12000, msg_started: 131, form_leads: 0, attributed_leads: 131, booked_leads: 30, attended_leads: 25, revenue: 70000, cost_per_booking: 400, roas: 5.8 },
        { campaign_id: 'B', campaign_name: 'DINA | DEN1 | أسنان', brand: 'dr_dina', spend: 6420, msg_started: 0, form_leads: 81, attributed_leads: 81, booked_leads: 11, attended_leads: 8, revenue: 26500, cost_per_booking: 584, roas: 4.1 }]; },
      adsActualLimitsStatus: async () => { rec('adsActualLimitsStatus'); return [{ label: 'سونو — يومي', brand: 'sono', amount: 600, spent: 420, pct: 70 }]; },
      adsRoiTargets: async () => { rec('adsRoiTargets'); return [{ code: 'PHY1', target: 120 }]; },
      saveMetaAdsToken: async v => { rec('saveMetaAdsToken', [v.length]); return true; }
    };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/render-adsroi.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-metaads.js' });
  await page.evaluate(() => SSMPDRenderMetaAds.render(document.querySelector('main')));
  await page.waitForSelector('.mx-flow');
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);
const rows = page => page.locator('#ma-ads-table [data-ma-ad]').count();

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'super_admin']) for (const width of [1440, 390]) {
      const phone = width <= 760, tag = role + '@' + width, su = role === 'super_admin';
      const { page, errors } = await open(browser, width, role, process.env.SHOTS ? 2 : 1);
      // Same reads as before, once each.
      const first = await calls(page);
      for (const n of ['listMetaAdPerformance', 'listMetaSpecialtyPerformance', 'listMetaCreativePerformance', 'listMetaLeadAttribution', 'listContentMetaPerformance', 'adsRoiByCampaign:["range"]', 'adsActualLimitsStatus', 'adsRoiTargets'])
        assert.equal(first.filter(c => c === n).length, 1, n + ' once ' + tag);
      // Top bar + back arrow at the far left.
      assert.match(await page.locator('.mx-bar h2').innerText(), /إعلانات Meta Ads/);
      const bar = await page.locator('.mx-bar').boundingBox(), back = await page.locator('[data-ma-page-back]').boundingBox();
      assert(back.x - bar.x < 48, 'back arrow far left ' + tag);
      // Return-on-spend line: same totals as the «العائد على الصرف» section, English digits.
      const flow = await page.locator('.mx-flow').innerText();
      assert.match(flow, /الصرف\s*18,420/); assert.match(flow, /من 2 حملة/); assert.match(flow, /الليدز\s*212/); assert.match(flow, /131 ماسنجر · 81 فورم/);
      assert.match(flow, /الحجوزات\s*41/); assert.match(flow, /19% من الليدز · حضر 33/); assert.match(flow, /إيراد\s*96,500/); assert.match(flow, /5\.2/);
      assert(!/[٠-٩]/.test(await page.locator('.mx-shell').innerText()), 'English digits only ' + tag);
      // Period choice → same RPC with the new range; the section's own pills stay too.
      await page.locator('[data-ma-period="all"]').click();
      await page.waitForFunction(() => calls.includes('adsRoiByCampaign:["all"]'));
      await page.waitForSelector('[data-ma-period="all"].on');
      await page.locator('[data-ma-period="28"]').click(); await page.waitForSelector('[data-ma-period="28"].on');
      // Tabs: 7 for the super admin, 6 otherwise («ربط قراءة Meta» hidden).
      const tabs = await page.locator('[data-ma-tab]').evaluateAll(b => b.map(x => x.getAttribute('data-ma-tab')));
      assert.deepEqual(tabs, ['ads', 'specialty', 'creative', 'leads', 'roi', 'content'].concat(su ? ['token'] : []), 'tabs ' + tag);
      assert.equal(await page.locator('#ma-token').count(), su ? 1 : 0, 'token box only for the super admin');
      for (const [key, text] of [['specialty', 'الأداء حسب التخصص'], ['creative', 'أداء الكرييتف (حسب Creative Group)'], ['leads', 'إسناد الليدز لإعلانات Meta'], ['roi', 'العائد على الصرف'], ['content', 'الربط بالمحتوى']]) {
        await page.locator(`[data-ma-tab="${key}"]`).click();
        assert(await page.locator(`[data-ma-pane="${key}"]`).isVisible(), key + ' pane visible');
        assert(await page.locator('[data-ma-pane="ads"]').isHidden(), 'ads pane hidden on ' + key);
        assert.match(await page.locator(`[data-ma-pane="${key}"]`).innerText(), new RegExp(text.replace(/[()]/g, '.')));
      }
      // «العائد على الصرف» section unchanged: its own period + page pills still work.
      await page.locator('[data-ma-tab="roi"]').click();
      assert.equal(await page.locator('#ma-roi .roi-kpi').count(), 5);
      await page.locator('#ma-roi [data-roi-brand="dr_dina"]').click(); await page.waitForTimeout(50);
      assert.match(await page.locator('.mx-flow').innerText(), /الصرف\s*6,420/, 'top line follows the page filter');
      await page.locator('#ma-roi [data-roi-brand=""]').click();
      if (su) {
        await page.locator('[data-ma-tab="token"]').click();
        await page.locator('#ma-token').fill('x'.repeat(40)); await page.locator('#ma-token-save').click();
        await page.waitForFunction(() => calls.includes('saveMetaAdsToken:[40]'));
        await page.waitForFunction(() => /اتحفظ/.test(document.getElementById('ma-token-msg').textContent));
      }
      // Back arrow: another tab → «تفاصيل الإعلانات».
      await page.locator('[data-ma-page-back]').click();
      assert(await page.locator('[data-ma-pane="ads"]').isVisible(), 'back returns to the ads tab');
      assert.equal(await page.locator('[data-ma-tab="ads"]').getAttribute('aria-selected'), 'true');
      // 10 numbers in 4 groups.
      assert.deepEqual(await page.locator('.mx-lg-group h4').allInnerTexts(), ['الصرف', 'الوصول', 'النتائج', 'الحجم']);
      assert.equal(await page.locator('#ma-kpis .kpi-card').count(), 10);
      assert.equal(await page.locator('#ma-kpis .kpi-card').evaluateAll(cs => cs.filter(c => { const v = c.querySelector('.value'), a = v.getBoundingClientRect(), b = c.getBoundingClientRect(); return v.scrollWidth > v.clientWidth + 1 || a.right > b.right + 1 || a.left < b.left - 1; }).length), 0, 'every number fits its box ' + tag);
      // Table: 9 columns, 6 rows; filters + typed search on the campaign list.
      if (!phone) assert.equal(await page.locator('#ma-ads-table thead th').count(), 9);
      assert.equal(await rows(page), 6);
      await page.locator('#ma-f-campaign').selectOption('أسنان — ليدز — نوفمبر'); assert.equal(await rows(page), 2);
      assert.match(await page.locator('[data-ma-tab="ads"] .mx-count').innerText(), /^2$/, 'tab count follows the filters');
      await page.locator('#ma-f-campaign').selectOption('');
      await page.locator('#ma-f-specialty').selectOption('جلدية'); assert.equal(await rows(page), 2); await page.locator('#ma-f-specialty').selectOption('');
      await page.locator('#ma-f-objective').selectOption('MESSAGES'); assert.equal(await rows(page), 3); await page.locator('#ma-f-objective').selectOption('');
      await page.locator('#ma-f-status').selectOption('PAUSED'); assert.equal(await rows(page), 1); await page.locator('#ma-f-status').selectOption('');
      await page.locator('#ma-f-account').selectOption('Swnw Clinics'); assert.equal(await rows(page), 6);
      await page.locator('#ma-f-date').fill('2026-11-01'); await page.locator('#ma-f-date').dispatchEvent('change'); assert.equal(await rows(page), 3);
      assert.match(await page.locator('#ma-kpis').innerText(), /عدد الإعلانات\s*3/);
      await page.locator('#ma-f-reset').click(); await page.waitForSelector('.mx-flow');
      assert.equal(await rows(page), 6, 'تصفير الفلاتر brings every ad back');
      assert.equal(await page.locator('#ma-f-date').inputValue(), '');
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'metaads-' + (phone ? 'mobile' : 'desktop') + '-list-' + role + '.png') });
      // Row → «تفاصيل الإعلان» with every field + linked content → ✕.
      await page.locator('#ma-ads-table [data-ma-ad="0"]').click();
      const panel = page.locator('#ma-ad-panel');
      assert(await panel.isVisible(), 'panel opens ' + tag);
      const facts = await panel.locator('.mx-facts dt').allInnerTexts();
      assert.deepEqual(facts, ['الحملة', 'المجموعة الإعلانية', 'الإعلان', 'الكرييتف', 'التخصص', 'الهدف', 'الإنفاق', 'الوصول', 'الظهور', 'النقرات', 'CTR', 'CPC', 'CPM', 'محادثات', 'تكلفة المحادثة', 'Leads', 'CPL', 'الحالة', 'المحتوى المرتبط']);
      assert.match(await panel.innerText(), /4,860/);
      await panel.locator('[data-goto-content]').click(); assert.equal(await page.evaluate(() => window.gotoContent), 'p1', 'linked content opens');
      await noOverflow(page, tag + ' panel');
      if (process.env.SHOTS) { await page.evaluate(() => scrollTo(0, 0)); await page.waitForTimeout(100); }
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'metaads-' + (phone ? 'mobile' : 'desktop') + '-' + role + '.png') });
      await panel.locator('[data-ma-panel-close]').click(); assert(await panel.isHidden(), '✕ closes the panel');
      // Keyboard: Enter opens; the back arrow closes the panel first, then goes to the dashboard's previous screen.
      await page.locator('#ma-ads-table [data-ma-ad="1"]').focus(); await page.keyboard.press('Enter'); assert(await panel.isVisible());
      await page.locator('[data-ma-page-back]').click(); assert(await panel.isHidden(), 'back closes the panel first');
      await page.locator('[data-ma-page-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1, 'then the dashboard back arrow');
      await noOverflow(page, tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS Meta Ads expert UI (page_manager + super_admin @1440/390): top bar + back arrow far left (panel → tab → dashboard), return-on-spend line = same RPC totals + period switch, 7 tabs (token tab + «حفظ» only for the super admin), ROI section unchanged, 10 numbers in 4 groups, 9-column table, 6 filters + تصفير الفلاتر, row/Enter → «تفاصيل الإعلان» with all 19 fields + linked content → ✕, same reads once, English digits, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
