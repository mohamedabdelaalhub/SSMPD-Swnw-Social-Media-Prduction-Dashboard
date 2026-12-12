// ci:fast
// «العائد على الصرف» — فصل الأرقام المالية (owner 2026-12-06 «موافق، وصلّح الفلوس في تاب العائد كمان»).
// Real render-metaads.js + render-adsroi.js + the page stylesheets, mocked SSMPDDb, at 1440 and 390:
//   page_manager / designer / approver (money hidden — via public.money_scope() = 'none', or the ads_safe_rows flag) see the counts
//   (leads, messenger, form, bookings, attended) but «—» for spend, revenue, cost per booking / lead / attended and ROAS, a «بتظهر لمدير
//   المركز والحسابات بس» note instead of «حدود الصرف», «ملخص الحالة» and the booking target, «أعلى 5 حملات في الحجوزات», and in
//   «كل الحملات» only the count sorts («الأكتر حجوزات» / «الأكتر ليدز»). The mock deliberately returns money for every role, so the
//   test proves the screen never paints it for these roles.
//   general_manager / super_admin (money_scope() = 'all') see every amount as before (nothing removed — rule 11).
// Every button pressed: tab, period, page switch, top-5 row → details → ✕, «كل الحملات» → sorts → typed search → row → ✕ → back arrow.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'ads-roi', 'metaads-expert', 'dashboard-theme', 'dashboard-glass', 'swnw-calm'];
const MONEY = /\d[\d,.]*\s*(?:<small>)?\s*ج\.م|\d(?:\.\d)?×/; // an amount in EGP or a ROAS figure

async function open(browser, width, role, how, dpr) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: dpr || 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://roi.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#EEF0F3"><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://roi.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(([role, how]) => {
    window.calls = [];
    const rec = n => calls.push(n);
    const scope = how === 'all' ? 'all' : 'none';
    if (how === 'flag') window.SSMPDAdsMoneyHidden = true; // what ads_safe_rows tells the screens for a counts-only role
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDBackNav = { back: () => { window.navBack = (window.navBack || 0) + 1; return true; } };
    const ad = i => ({ ad_id: 'ad' + i, campaign_id: 'c' + i, account_name: 'Swnw Clinics', campaign_name: 'حملة ' + i, adset_name: 'جمهور', ad_name: 'إعلان ' + (i + 1), specialty: 'أسنان',
      objective: 'OUTCOME_ENGAGEMENT', status: 'ACTIVE', start_date: '2026-11-01', spend: null, reach: 1000, impressions: 3000, clicks: 40, msg_conv: 5, leads: 3 });
    window.SSMPDDb = {
      moneyScope: async () => { rec('moneyScope'); return scope; },
      listMetaAdPerformance: async () => { rec('listMetaAdPerformance'); return [ad(0), ad(1), ad(2)]; },
      listMetaSpecialtyPerformance: async () => [], listMetaCreativePerformance: async () => [], listMetaLeadAttribution: async () => [], listContentMetaPerformance: async () => [],
      adsRoiByCampaign: async (from) => { rec('adsRoiByCampaign'); return [
        { campaign_id: 'A', campaign_name: 'SONO | PHY1 | علاج طبيعي', brand: 'sono', spend: 12000, msg_started: 131, form_leads: 0, attributed_leads: 131, booked_leads: 30, attended_leads: 25, revenue: 70000, cost_per_lead: 91.6, cost_per_booking: 400, cost_per_attended: 480, roas: 5.8 },
        { campaign_id: 'B', campaign_name: 'DINA | DEN1 | أسنان', brand: 'dr_dina', spend: 16420, msg_started: 0, form_leads: 81, attributed_leads: 81, booked_leads: 11, attended_leads: 8, revenue: 26500, cost_per_lead: 202.7, cost_per_booking: 1492.73, cost_per_attended: 2052.5, roas: 1.6 }]
        .concat(Array.from({ length: 10 }, (_, k) => ({ campaign_id: 'Z' + k, campaign_name: 'SONO | TS' + k + ' | تجربة ' + (k + 1), brand: 'sono', spend: 0, msg_started: 0, form_leads: 0,
          attributed_leads: 0, booked_leads: 0, attended_leads: 0, revenue: 0, cost_per_lead: null, cost_per_booking: null, cost_per_attended: null, roas: null }))); },
      adsActualLimitsStatus: async () => { rec('adsActualLimitsStatus'); return [{ label: 'سونو — يومي', brand: 'sono', amount: 600, spent: 420, pct: 70 }]; },
      adsRoiTargets: async () => { rec('adsRoiTargets'); return [{ code: 'PHY1', target: 120 }]; }
    };
  }, [role, how]);
  await page.addScriptTag({ path: 'assets/js/content/render-adsroi.js' });
  await page.addScriptTag({ path: 'assets/js/content/render-metaads.js' });
  await page.evaluate(() => SSMPDRenderMetaAds.render(document.querySelector('main')));
  await page.waitForSelector('.mx-flow');
  return { page, errors };
}
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  const shotsDir = process.env.SHOTS;
  try {
    for (const [role, how] of [['page_manager', 'scope'], ['designer', 'scope'], ['approver', 'flag'], ['general_manager', 'all'], ['super_admin', 'all']]) for (const width of [1440, 390]) {
      const hidden = how !== 'all', phone = width <= 720, tag = role + '@' + width;
      const shots = shotsDir && (role === 'page_manager' || role === 'super_admin');
      const { page, errors } = await open(browser, width, role, how, shots ? 2 : 1);
      const shot = async name => { if (shots) { await page.mouse.move(0, 0); await page.waitForTimeout(80); await page.screenshot({ path: path.join(shotsDir, 'adsroi-money-scope-' + (hidden ? 'hidden' : 'visible') + '-' + name + '-' + (phone ? 'mobile' : 'desktop') + '.png'), fullPage: true }); } };
      // Top line (above the tabs): counts stay, money only for money roles.
      const flow = await page.locator('#ma-roi-strip').innerText();
      assert.match(flow, /الليدز\s*212/, 'leads count ' + tag); assert.match(flow, /الحجوزات\s*41/, 'bookings count ' + tag);
      if (hidden) assert(!MONEY.test(flow), 'no money in the top line ' + tag + ': ' + flow);
      else { assert.match(flow, /الصرف\s*28,420\s*ج\.م/); assert.match(flow, /كل 1 ج\.م رجّع 3\.4 ج\.م/); }
      // The ROI tab.
      await page.locator('[data-ma-tab="roi"]').click();
      const roi = page.locator('#ma-roi');
      await page.waitForSelector('#ma-roi .roi-tab');
      const txt = await roi.innerText();
      assert.match(txt, /الليدز\s*212/); assert.match(txt, /131 ماسنجر · 81 فورم/); assert.match(txt, /الحجوزات\s*41/); assert.match(txt, /حضر 33/);
      if (hidden) {
        assert(!MONEY.test(txt), 'no money anywhere in the ROI tab ' + tag + ': ' + txt.match(MONEY));
        assert.match(await roi.locator('.roi-kpi').first().innerText(), /الصرف\s*—/);
        assert.match(await roi.locator('.roi-kpi.roas').innerText(), /العائد على الصرف\s*—/);
        assert.match(await roi.locator('.roi-limits').innerText(), /بتظهر لمدير المركز والحسابات بس/, 'limits hidden ' + tag);
        assert.match(await roi.locator('.roi-status').innerText(), /بتظهر لمدير المركز والحسابات بس/, 'targets hidden ' + tag);
        assert.match(await roi.locator('.roi-top h3').innerText(), /أعلى 5 حملات في الحجوزات/);
      } else {
        assert.match(txt, /الصرف\s*28,420 ج\.م/); assert.match(txt, /3\.4×/); assert.match(txt, /إيراد 96,500 ج\.م/);
        assert.match(await roi.locator('.roi-limits').innerText(), /420 من 600 ج\.م/);
        assert.match(await roi.locator('.roi-status').innerText(), /PHY1[\s\S]*فوق الهدف/);
        assert.match(await roi.locator('.roi-top h3').innerText(), /أعلى 5 حملات في العائد/);
      }
      assert.match(await roi.locator('.roi-top [data-ma-camp]').first().innerText(), /PHY1/, 'PHY1 first (most bookings / highest return) ' + tag);
      await noOverflow(page, tag + ' roi');
      await shot('main');
      // Period + page switch still work.
      await roi.locator('[data-roi-period="28"]').click(); await page.waitForSelector('#ma-roi [data-roi-period="28"].on');
      await roi.locator('[data-roi-brand="dr_dina"]').click(); await page.waitForTimeout(50);
      assert.equal(await roi.locator('.roi-top [data-ma-camp]').count(), 1, 'page filter ' + tag);
      await roi.locator('[data-roi-brand=""]').click(); await page.waitForTimeout(50);
      // Campaign details.
      await roi.locator('.roi-top [data-ma-camp]').first().click();
      const panel = page.locator('#ma-ad-panel');
      assert(await panel.isVisible(), 'details open ' + tag);
      const det = await panel.innerText();
      assert.match(det, /حجوزات\s*30/); assert.match(det, /حضر\s*25/);
      if (hidden) { assert(!MONEY.test(det), 'no money in the details ' + tag); assert.match(det, /بتظهر لمدير المركز والحسابات بس/); }
      else { assert.match(det, /12,000 ج\.م/); assert.match(det, /الهدف\s*120 ج\.م/); }
      await shot('detail');
      await panel.locator('[data-ma-panel-close]').click(); assert(await panel.isHidden(), '✕ closes ' + tag);
      // «كل الحملات»: sorts per role, typed search.
      await roi.locator('[data-ma-roi-all]').click();
      const sorts = await page.locator('[data-ma-campsort]').evaluateAll(b => b.map(x => x.getAttribute('data-ma-campsort')));
      assert.deepEqual(sorts, hidden ? ['booked', 'leads'] : ['spend', 'cpb', 'roas'], 'sorts ' + tag);
      const cRows = () => page.locator('#ma-camp-table [data-ma-camp]');
      if (hidden) {
        assert(!MONEY.test(await page.locator('#ma-camp-table').innerText()), 'no money in «كل الحملات» ' + tag);
        assert.match(await cRows().first().innerText(), /PHY1/, 'most bookings first');
        await page.locator('[data-ma-campsort="leads"]').click(); assert.match(await cRows().first().innerText(), /PHY1/, 'most leads first');
        await page.locator('[data-ma-campsort="booked"]').click(); assert.equal(await page.locator('[data-ma-campsort="booked"]').getAttribute('aria-pressed'), 'true');
      } else {
        assert.match(await cRows().first().innerText(), /DEN1/, 'highest spend first');
        await page.locator('[data-ma-campsort="roas"]').click(); assert.match(await cRows().first().innerText(), /PHY1/);
        await page.locator('[data-ma-campsort="spend"]').click();
      }
      await page.locator('#ma-camp-q').fill('اسنان'); assert.equal(await cRows().count(), 1, 'typed search ' + tag);
      await page.locator('#ma-camp-q').fill('');
      await cRows().first().click(); assert(await panel.isVisible());
      await page.keyboard.press('Escape'); assert(await panel.isHidden(), 'Esc closes ' + tag);
      await noOverflow(page, tag + ' all');
      await shot('all');
      await page.locator('[data-ma-page-back]').click(); assert.notEqual(await page.locator('#ma-head-title').innerText(), 'كل الحملات', 'back arrow leaves the full view');
      assert(!/[٠-٩]/.test(await page.locator('.mx-shell').innerText()), 'English digits ' + tag);
      // Same reads; money_scope() asked only when the ads_safe_rows flag is unknown.
      const c = await page.evaluate(() => calls.slice());
      assert.equal(c.filter(x => x === 'moneyScope').length, how === 'flag' ? 0 : 1, 'money scope read ' + tag);
      assert.deepEqual(c.filter(x => !/^(moneyScope|listMetaAdPerformance|adsRoiByCampaign|adsActualLimitsStatus|adsRoiTargets)$/.test(x)), [], 'no new RPC ' + tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS ads ROI money scope (page_manager/designer/approver hidden, general_manager/super_admin visible @1440/390): counts stay, spend / revenue / costs / ROAS / limits / targets «—» or «بتظهر لمدير المركز والحسابات بس», count-only sorts, details ✕ / Esc, typed search, back arrow, English digits.');
})().catch(e => { console.error(e); process.exit(1); });
