// «فصل الأرقام المالية» PR3 (owner answer 3, rules 9/11): the REAL summary-v2.js + render-summary.js in Chromium (harness of
// tests/summary-v2-ui.cjs). Page manager / designer / approver — the server sends the ad rows without amount_spent / cost_per_result
// (ads_safe_rows → SSMPDAdsMoneyHidden): no «إنفاق الإعلانات» tile, the campaign cards keep name + results without «الإنفاق», no
// «ج» figure; super admin: the spend tile and «الإنفاق» are still there.
const fs = require('fs'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const NOW = Date.parse('2026-11-18T14:00:00Z'), H = 36e5, D = 24 * H, iso = ms => new Date(NOW - ms).toISOString();
const item = (id, stage, o) => Object.assign({ id, title: 'مادة ' + id, stage, specialty: 'internal', created_at: iso(5 * D), updated_at: iso(H), published_at: null, stage_history: [{ stage: 'idea_selection', at: iso(5 * D) }, { stage, at: iso(H) }] }, o || {});
const items = [
  item('a1', 'initial_approval', { stage_history: [{ stage: 'initial_approval', at: iso(3 * D) }] }), item('a2', 'initial_approval'), item('a3', 'final_approval'),
  item('d1', 'in_design', { title: 'عروض الأسنان', specialty: 'surgery', stage_history: [{ stage: 'in_design', at: iso(4 * D) }] }), item('i1', 'idea_selection'), item('r1', 'ready_to_publish'),
  item('p1', 'published', { published_at: iso(2 * D), stage_history: [{ stage: 'idea_selection', at: iso(6 * D) }, { stage: 'in_design', at: iso(5 * D) }, { stage: 'published', at: iso(2 * D) }], created_at: iso(6 * D) }),
  item('p2', 'published', { published_at: iso(3 * D) }), item('p3', 'published', { published_at: iso(10 * D) })
];
const metrics = Array.from({ length: 9 }, (_, i) => ({ week_start: new Date(NOW - i * 7 * D).toISOString().slice(0, 10), reach: 1000 + (8 - i) * 50, engagement_rate: 3 + (i ? 0.3 : 0), new_followers: 20 - i }));
const ads = Array.from({ length: 7 }, (_, i) => ({ report_batch_id: 'b2', created_at: iso(H), campaign_name: 'حملة رقم ' + (i + 1), amount_spent: 100 * (i + 1), results: 10 * (i + 1), result_indicator: 'actions:link_click', cost_per_result: 10, reporting_start: '2026-11-01', reporting_end: '2026-11-15' })).concat([{ report_batch_id: 'b1', created_at: iso(30 * D), campaign_name: 'قديمة', amount_spent: 9999 }]);
const snap = { alerts: [{ severity: 'medium', title: 'إشارة إدارية', detail: 'تفصيل' }], recommendations: { pending: 2 }, tasks: { overdue: 1, review: 3 }, leads: { total: 18, booked: 4, conversion: 22.2 }, operations: { open_issues: 0 } };
async function open(browser, width, roleName, hide) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: process.env.SV_QA_SHOTS ? 2 : 1 }), errors = []; page.on('pageerror', e => errors.push(e.message));
  await page.route('https://sv.test/', r => r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><main id="view-container" style="padding:16px"></main></html>' }));
  await page.goto('https://sv.test/'); for (const f of ['styles', 'summary-v2']) await page.addStyleTag({ content: fs.readFileSync('assets/css/' + f + '.css', 'utf8') });
  await page.addScriptTag({ content: `(function(){const RD=Date,t0=${NOW};window.Date=class extends RD{constructor(...a){if(a.length)super(...a);else super(t0)}static now(){return t0}};})();
   window.ROLE=${JSON.stringify(roleName)};window.HIDE=${JSON.stringify(!!hide)};window.gone=[];window.legacy=0;window.SSMPDGotoTab=t=>gone.push(t);
   window.SSMPDAuth={currentAdmin:{id:'me',role:ROLE}};window.SSMPDRoles={hasAnyRole:(a,l)=>l.includes(a.role),canSeeTab:()=>true};
   const DATA=${JSON.stringify({ items, metrics, ads, snap })};
   window.SSMPDDb={listContentItems:async()=>DATA.items,listWeeklyMetrics:async()=>DATA.metrics,listAdCampaigns:async()=>{window.SSMPDAdsMoneyHidden=!!window.HIDE;return window.HIDE?DATA.ads.map(a=>{const b=Object.assign({},a);delete b.amount_spent;delete b.cost_per_result;return b;}):DATA.ads;},getLeadsStats:async()=>({open:9}),listLeads:async()=>({leads:[{created_at:new Date(${NOW}-50*36e5).toISOString()},{created_at:new Date(${NOW}-30*36e5).toISOString()},{created_at:new Date(${NOW}-2*36e5).toISOString()}]}),getPatientArchiveStats:async()=>({pending_review:2}),getAppSettings:async()=>({}),client:{rpc:async n=>n==='business_owner_snapshot'?{data:DATA.snap}:{data:null}}};` });
  for (const f of ['workflow', 'render-summary']) await page.addScriptTag({ content: fs.readFileSync('assets/js/' + f + '.js', 'utf8') });
  await page.evaluate(() => { window.SSMPDRenderSummaryBase.render = el => { window.legacy++; el.innerHTML = '<p data-legacy-ok>legacy</p>'; }; });
  await page.addScriptTag({ content: fs.readFileSync('assets/js/summary-v2.js', 'utf8') });
  await page.evaluate(() => SSMPDRenderSummary.render(document.querySelector('#view-container'))); await page.waitForSelector('.sv-k'); await page.waitForTimeout(400);
  return { page, errors };
}
(async () => {
  const exe = fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] }); try {
    for (const role of ['page_manager', 'designer', 'approver']) for (const width of [1280, 390]) {
      const { page, errors } = await open(browser, width, role, true);
      const tiles = await page.$$eval('.sv-k', (k) => k.map((x) => x.textContent));
      assert.ok(!tiles.some((t) => /إنفاق الإعلانات/.test(t)), role + ': no ad-spend tile — ' + tiles.join(' | '));
      if (await page.locator('[data-sv-ads]').count()) {
        const ads = await page.textContent('[data-sv-ads]');
        assert.doesNotMatch(ads, /الإنفاق/, role + ': campaign cards without spend'); assert.match(ads, /حملة رقم \d/, role + ': campaigns still listed'); assert.doesNotMatch(ads, /تكلفة النتيجة/, role + ': no cost per result');
        assert.doesNotMatch(ads, /\d[\d,.]* ج(\.م)?\b/, role + ': no money figure in the ads cards');
      }
      assert.deepEqual(errors, [], role + ' ' + width); await page.close();
    }
    const { page, errors } = await open(browser, 1280, 'super_admin', false);
    const tiles = await page.$$eval('.sv-k', (k) => k.map((x) => x.textContent));
    assert.ok(tiles.some((t) => /إنفاق الإعلانات/.test(t)), 'super admin keeps the spend tile');
    assert.match(await page.textContent('[data-sv-ads]'), /الإنفاق/); assert.deepEqual(errors, []);
    if (process.env.SHOTS) {
      // before = what the page manager got before (the server sent the money to everyone) / after = what it gets now
      for (const [name, hide] of [['before', false], ['after', true]]) {
        const o = await open(browser, 1280, 'page_manager', hide); await o.page.locator('[data-summary-v2]').first().screenshot({ path: process.env.SHOTS + '/' + name + '-page-manager-summary-1280.png' }); await o.page.close();
      }
    }
  } finally { await browser.close(); }
  console.log('PASS money scope ads summary: page manager / designer / approver — no ad-spend tile, campaign cards without spend (names + results kept); super admin unchanged; 2 widths.');
})().catch((e) => { console.error(e); process.exit(1); });
