// Media Buyer («وكيل الإعلانات») redesign (owner 2026-11-29 «انشرها», mockup docs/ui-references/mockups/social-mediabuyer-expert.html).
// Real render-mediabuyer.js + roles.js + every page stylesheet in index order, mocked SSMPDDb, as every role that can open the tab
// (roles.js: page_manager, approver, general_manager, super_admin) at 1440 and 390. Presses every tab, the plan rows, the status
// filter, ✕, the back arrow, and — only for the roles allowed to decide (canApproveMediaBuyer: general_manager, super_admin) —
// اعتماد / رفض / تعديل, the recommendation and escalation buttons and the pairing code; asserts the same db calls go out.
// SHOT=<dir> also saves screenshots.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('playwright');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert', 'mediabuyer-expert'];

async function open(browser, width, role, dpr) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: dpr || 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://mbx.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  // Fixed clock (midday, local time): «آخر تشغيل» / «وقت التشغيل القادم» are shown as times only when they fall on the same day,
  // so a run near midnight used to print a date and fail the time-only assertion. Timers keep running; only the start time is pinned.
  await page.clock.install({ time: new Date('2026-11-25T12:00:00') });
  await page.goto('https://mbx.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.addScriptTag({ path: 'assets/js/roles.js' });
  await page.evaluate(role => {
    window.calls = []; window.toasts = []; window.prompt = () => 'سبب اختبار'; window.alert = x => { throw Error(x); };
    const ago = h => new Date(Date.now() - h * 3600000).toISOString();
    const P = (id, title, status, extra) => Object.assign({ id, title, status, brand: 'سونو', specialty: 'علاج طبيعي', objective: 'MESSAGES', daily_budget: 350, total_budget: 10500, currency: 'EGP', start_date: '2026-12-01', end_date: '2026-12-30', targeting_summary: 'أمهات 25–45 سنة', strategy_summary: 'ريل بهوك سؤال', rationale: 'تكلفة محادثة أقل', agent_confidence: 'medium', proposed_by: 'claude-media-buyer', content_item_id: 'c1', created_at: ago(5) }, extra || {});
    const fx = {
      plans: [P('p1', 'علاج طبيعي — أطفال — ديسمبر', 'pending_approval'), P('p2', 'تقويم الأسنان — إعادة اختبار', 'pending_approval', { brand: 'د. دينا', daily_budget: 200, total_budget: 4200 }),
        P('p3', 'التغذية العلاجية — يناير', 'approved', { approved_at: ago(30) }), P('p4', 'الجلدية — وعي بالافتتاح', 'rejected', { rejected_at: ago(40), rejection_reason: 'الميزانية عالية' }), P('p5', 'العظام — كشف الخميس', 'draft')],
      actions: [{ id: 'a1', status: 'proposed', action_type: 'increase_budget', recommendation_type: 'scale', target_type: 'adset', target_platform_id: '123', proposed_payload: { new_budget: 500 }, reason: 'نتيجة كويسة', created_at: ago(3) },
        { id: 'a2', status: 'approved', action_type: 'pause_ad', target_type: 'ad', target_platform_id: '456', proposed_payload: {}, reason: 'تكلفة عالية', created_at: ago(9), approved_at: ago(8) }],
      ads: [{ campaign_name: 'حملة 1', adset_name: 'مجموعة 1', ad_name: 'إعلان 1', spend: 4860, reach: 38410, impressions: 96220, msg_conv: 47, leads: 19, cost_per_msg_conv: 103, cost_per_lead: 256, ctr: 1.77, cpc: 2.86, cpm: 50.51, status: 'ACTIVE', content_id: 'c1' }],
      content: [{ id: 'c1', title: '5 تمارين لآلام الضهر في البيت' }],
      runs: [{ id: 'r1', status: 'success', started_at: ago(1), campaigns_checked: 22, adsets_checked: 31, ads_checked: 38, insight_rows: 1140, recommendations_created: 2, recommendations_skipped_duplicate: 4 }],
      esc: [{ id: 'e1', status: 'open', objective: 'LEADS', target_platform_id: '789', kpi_candidate: 'CPL', reason: 'مؤشرات متضاربة', created_at: ago(2) }]
    };
    const rec = (name, args, ret) => { calls.push(name + ':' + JSON.stringify(args)); return Promise.resolve(ret); };
    window.SSMPDDb = {
      listMediaBuyerPlans: () => Promise.resolve(fx.plans), listMediaBuyerActions: () => Promise.resolve(fx.actions), listMetaAdPerformance: () => Promise.resolve(fx.ads),
      listContentItems: () => Promise.resolve(fx.content), listMediaBuyerWorkerRuns: () => Promise.resolve(fx.runs), listMediaBuyerEscalations: () => Promise.resolve(fx.esc),
      approveMediaBuyerPlan: (id, a) => rec('approveMediaBuyerPlan', [id, a], {}), rejectMediaBuyerPlan: (id, a, r) => rec('rejectMediaBuyerPlan', [id, a, r], {}),
      updateMediaBuyerPlan: (id, patch) => rec('updateMediaBuyerPlan', [id, patch], {}), approveMediaBuyerAction: (id, a) => rec('approveMediaBuyerAction', [id, a], {}),
      rejectMediaBuyerAction: id => rec('rejectMediaBuyerAction', [id], {}), setMediaBuyerEscalationStatus: (id, st, a, n) => rec('setMediaBuyerEscalationStatus', [id, st, a, n], {}),
      createMediaBuyerPairingCode: () => rec('createMediaBuyerPairingCode', [], { pairing_code: 'ABCD-1234', expires_at: '2026-11-29T12:10:00Z', expires_in_minutes: 10 })
    };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDToast = { show: m => toasts.push(m) };
    window.SSMPDBackNav = { back: () => { window.navBack = (window.navBack || 0) + 1; return true; } };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/render-mediabuyer.js' });
  await page.evaluate(() => SSMPDRenderMediaBuyer.render(document.getElementById('view-container')));
  await page.waitForSelector('.mbx-shell');
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);
const ROLES = ['page_manager', 'approver', 'general_manager', 'super_admin'], DECIDERS = ['general_manager', 'super_admin'];

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    if (process.env.SHOT) {
      for (const [w, name] of [[1440, 'desktop'], [390, 'mobile']]) {
        const { page } = await open(browser, w, 'super_admin', 2); await page.waitForTimeout(300);
        await page.screenshot({ path: process.env.SHOT + '/mbx-' + name + '.png', fullPage: true });
        if (w < 500) { await page.locator('[data-open-plan="p1"]').click(); await page.screenshot({ path: process.env.SHOT + '/mbx-mobile-plan.png', fullPage: true }); }
        await page.locator('[data-mbx-tab="recs"]').click(); await page.screenshot({ path: process.env.SHOT + '/mbx-' + name + '-recs.png', fullPage: true });
        await page.locator('[data-mbx-tab="plans"]').click();
        await page.locator('[data-edit-plan="p1"]').click(); await page.screenshot({ path: process.env.SHOT + '/mbx-' + name + '-edit.png' });
        await page.close();
      }
    }
    for (const role of ROLES) for (const width of [1440, 390]) {
      const phone = width <= 760, tag = role + '@' + width, decides = DECIDERS.includes(role);
      const { page, errors } = await open(browser, width, role);
      // Top bar: title, agent status line, back arrow far left.
      assert.equal(await page.locator('.mbx-bar h2').innerText(), 'وكيل الإعلانات');
      assert.match(await page.locator('.mbx-status').innerText(), /🟢 يعمل[\s\S]*آخر تشغيل\s+\d{1,2}:\d{2} [AP]M[\s\S]*وقت التشغيل القادم \(تقديري\)\s+\d{1,2}:\d{2} [AP]M/);
      const bar = await page.locator('.mbx-bar').boundingBox(), back = await page.locator('[data-mbx-back]').boundingBox();
      assert(back.x - bar.x < 48, 'back arrow far left ' + tag);
      // Tabs: six for deciders (pairing only for them, as before), five otherwise; counts.
      const tabs = await page.locator('[data-mbx-tab]').allInnerTexts();
      assert.equal(tabs.length, decides ? 6 : 5, 'tabs ' + tag);
      assert.match(tabs[0], /اقتراحات الحملات\s*2/); assert.match(tabs[1], /توصيات الوكيل \(Scale \/ Hold \/ Retest \/ Pause\)\s*2/); assert.match(tabs[2], /حالات تحتاج مراجعة\s*1/);
      assert.match(await page.locator('.mbx-note').innerText(), /^مرحلة ١: مفيش أي اتصال بـMeta API/);
      // Summary column: all 12 + 10 numbers, as rows.
      assert.match(await page.locator('.mbx-rail').innerText(), /وكيل الإعلانات — ملخص تنفيذي[\s\S]*خطط نشطة[\s\S]*حالة الـWorker[\s\S]*حالة وكيل الإعلانات[\s\S]*Insight rows[\s\S]*مكرّرة \(اتخطّت\)/);
      assert.equal(await page.locator('.mbx-rail .kpi-card').count(), 22);
      // Plans: default filter «بانتظار الاعتماد» (2), filter, open a row, details fields.
      assert.equal(await page.locator('[data-plan-filter="pending_approval"]').getAttribute('aria-selected'), 'true');
      assert.equal(await page.locator('[data-open-plan]').count(), 2);
      await page.locator('[data-plan-filter="approved"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 1);
      await page.locator('[data-plan-filter="rejected"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 1);
      await page.locator('[data-plan-filter="all"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 5);
      await page.locator('[data-plan-filter="pending_approval"]').click();
      if (phone) assert(await page.locator('.mbx-detail').isHidden(), 'phone starts on the list');
      await page.locator('[data-open-plan="p2"]').click();
      assert(await page.locator('.mbx-detail').isVisible());
      const det = await page.locator('.mbx-detail').innerText();
      for (const label of ['الميزانية اليومية', 'الإجمالية', 'الفترة', 'المحتوى/الكرييتف', 'الاستهداف', 'الاستراتيجية', 'ليه Claude بيرشحها', 'الثقة: medium', 'مقترحة من: claude-media-buyer']) assert(det.includes(label), label + ' ' + tag);
      assert.match(det, /200 ج\.م/); assert.match(det, /2026-12-01 → 2026-12-30/);
      // Decision bar: only for roles the server lets decide (rule 9).
      assert.equal(await page.locator('.mbx-detail [data-approve-plan]').count(), decides ? 1 : 0, 'approve visibility ' + tag);
      assert.equal(await page.locator('.mbx-detail [data-reject-plan]').count(), decides ? 1 : 0);
      assert.equal(await page.locator('.mbx-detail [data-edit-plan]').count(), decides ? 1 : 0);
      if (decides) {
        await page.locator('[data-approve-plan="p2"]').click(); await page.waitForFunction(() => calls.length === 1);
        await page.waitForSelector('.mbx-shell');
        await page.locator('[data-reject-plan="p2"]').click(); await page.waitForFunction(() => calls.length === 2);
        await page.waitForSelector('.mbx-shell');
        await page.locator('[data-edit-plan="p2"]').click(); await page.waitForSelector('.modal-backdrop');
        await page.locator('#mb-e-x').click(); assert.equal(await page.locator('.modal-backdrop').count(), 0, 'edit ✕ closes');
        await page.locator('[data-edit-plan="p2"]').click(); await page.locator('#mb-e-title').fill('عنوان جديد'); await page.locator('#mb-e-save').click();
        await page.waitForFunction(() => calls.length === 3);
        assert.deepEqual(await calls(page), ['approveMediaBuyerPlan:["p2","A1"]', 'rejectMediaBuyerPlan:["p2","A1","سبب اختبار"]',
          'updateMediaBuyerPlan:["p2",{"title":"عنوان جديد","daily_budget":"200","total_budget":"4200","targeting_summary":"أمهات 25–45 سنة","strategy_summary":"ريل بهوك سؤال"}]']);
        await page.waitForSelector('.mbx-shell');
      }
      // ✕ closes the details (phone: back to the list); back arrow on the phone closes the plan first.
      if (!(await page.locator('[data-close-plan]').count())) await page.locator('[data-open-plan="p1"]').click();
      await page.locator('[data-close-plan]').click();
      if (phone) assert(await page.locator('.mbx-list').isVisible(), 'phone ✕ back to list');
      else assert.match(await page.locator('.mbx-detail').innerText(), /اختار خطة من القايمة/);
      if (phone) { await page.locator('[data-open-plan="p1"]').click(); await page.locator('[data-mbx-back]').click(); assert(await page.locator('.mbx-list').isVisible(), 'back closes the plan first'); }
      await noOverflow(page, tag);
      // Other tabs keep their sections + buttons.
      const n0 = (await calls(page)).length;
      await page.locator('[data-mbx-tab="recs"]').click();
      assert.match(await page.locator('.mbx-main').innerText(), /توصيات الوكيل[\s\S]*SCALE — توسيع[\s\S]*الميزانية الجديدة المقترحة: 500 ج\.م/);
      assert.equal(await page.locator('[data-approve-action="a1"]').count(), decides ? 1 : 0);
      if (decides) {
        await page.locator('[data-approve-action="a1"]').click(); await page.waitForFunction(n => calls.length === n + 1, n0); await page.waitForSelector('.mbx-shell');
        await page.locator('[data-reject-action="a1"]').click(); await page.waitForFunction(n => calls.length === n + 2, n0); await page.waitForSelector('.mbx-shell');
        assert.deepEqual((await calls(page)).slice(n0), ['approveMediaBuyerAction:["a1","A1"]', 'rejectMediaBuyerAction:["a1"]']);
      }
      await page.locator('[data-mbx-tab="esc"]').click();
      assert.match(await page.locator('.mbx-main').innerText(), /حالات تحتاج مراجعة[\s\S]*مؤشرات متضاربة/);
      assert.equal(await page.locator('[data-esc-resolve="e1"]').count(), decides ? 1 : 0);
      if (decides) {
        const n1 = (await calls(page)).length;
        await page.locator('[data-esc-reviewing="e1"]').click(); await page.waitForFunction(n => calls.length === n + 1, n1); await page.waitForSelector('.mbx-shell');
        await page.locator('[data-esc-notes-for="e1"]').fill('اتحلّت'); await page.locator('[data-esc-resolve="e1"]').click(); await page.waitForFunction(n => calls.length === n + 2, n1); await page.waitForSelector('.mbx-shell');
        await page.locator('[data-esc-notes-for="e1"]').fill('مش مشكلة'); await page.locator('[data-esc-dismiss="e1"]').click(); await page.waitForFunction(n => calls.length === n + 3, n1); await page.waitForSelector('.mbx-shell');
        assert.deepEqual((await calls(page)).slice(n1), ['setMediaBuyerEscalationStatus:["e1","reviewing","A1",null]', 'setMediaBuyerEscalationStatus:["e1","resolved","A1","اتحلّت"]', 'setMediaBuyerEscalationStatus:["e1","dismissed","A1","مش مشكلة"]']);
      }
      await page.locator('[data-mbx-tab="live"]').click();
      assert.match(await page.locator('.mbx-main').innerText(), /المراقبة الحية[\s\S]*حملة 1[\s\S]*4,860 ج\.م/);
      await page.locator('[data-mbx-tab="history"]').click();
      assert.match(await page.locator('.mbx-main').innerText(), /سجل القرارات[\s\S]*Claude اقترح خطة/);
      if (decides) {
        await page.locator('[data-mbx-tab="pair"]').click();
        const n2 = (await calls(page)).length;
        await page.locator('[data-create-pairing-code]').click(); await page.waitForFunction(n => calls.length === n + 1, n2);
        assert.match(await page.locator('#pairing-code-result').innerText(), /ABCD-1234/);
      }
      // Back arrow: another tab → «اقتراحات الحملات», then the dashboard's previous screen.
      await page.locator('[data-mbx-back]').click();
      assert.equal(await page.locator('[data-mbx-tab="plans"]').getAttribute('aria-selected'), 'true');
      if (phone && await page.locator('.mbx-panes.open').count()) await page.locator('[data-mbx-back]').click();
      await page.locator('[data-mbx-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1, 'then dashboard back');
      await noOverflow(page, tag + ' end');
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS media buyer expert UI (page_manager/approver/general_manager/super_admin @1440/390): top bar status + back arrow far left (in-screen first), 6/5 tabs with counts, phase-1 note, summary column 22 rows, plan filter + rows + details fields, decision bar only for general_manager/super_admin, اعتماد/رفض/تعديل (✕ on the edit modal) + recommendation approve/reject + escalation reviewing/resolve/dismiss + pairing code with the same db calls, ✕ details, phone list↔plan, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
