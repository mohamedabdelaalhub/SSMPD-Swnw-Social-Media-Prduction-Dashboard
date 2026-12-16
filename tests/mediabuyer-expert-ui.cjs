// Media Buyer («وكيل الإعلانات») calm v2 (owner 2026-12-06 «تمام للكل — طبق بالترتيب», mockup docs/ui-references/mockups/calm-mediabuyer-v2.html).
// Real render-mediabuyer.js + roles.js + every page stylesheet in index order, mocked SSMPDDb, as every role that can open the tab
// (roles.js: page_manager, approver, general_manager, super_admin) at 1440 and 390. Presses every tab, the plan rows, the status
// filter, search, «عرض 10 كمان», ✕ / Esc / outside on every sheet, popover and dialog, the back arrow, and — only for the roles allowed
// to decide (canApproveMediaBuyer: general_manager, super_admin) — اعتماد / رفض / تعديل, the recommendation and escalation buttons and
// the pairing code + copy package; asserts the same db calls go out (no new RPC).
// SHOT=<dir> also saves screenshots (calm-mediabuyer-built-*.png).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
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
  // Fixed clock (midday, local time): «آخر تشغيل» / «التشغيل الجاي» are shown as times only when they fall on the same day.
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
        P('p3', 'التغذية العلاجية — يناير', 'approved', { approved_at: ago(30) }), P('p4', 'الجلدية — وعي بالافتتاح', 'rejected', { rejected_at: ago(40), rejection_reason: 'الميزانية عالية' }), P('p5', 'العظام — كشف الخميس', 'draft')]
        .concat(Array.from({ length: 8 }, (_, i) => P('q' + i, 'خطة قديمة ' + (i + 1), 'completed', { specialty: 'تغذية', created_at: ago(60 + i), approved_at: ago(50 + i) }))),
      actions: [{ id: 'a1', status: 'proposed', action_type: 'increase_budget', recommendation_type: 'scale', target_type: 'adset', target_platform_id: '123', proposed_payload: { new_budget: 500 }, reason: 'نتيجة كويسة', created_at: ago(3) },
        { id: 'a2', status: 'approved', action_type: 'pause_ad', target_type: 'ad', target_platform_id: '456', proposed_payload: {}, reason: 'تكلفة عالية', created_at: ago(9), approved_at: ago(8) }],
      ads: [{ campaign_name: 'حملة 1', adset_name: 'مجموعة 1', ad_name: 'إعلان 1', spend: 4860, reach: 38410, impressions: 96220, msg_conv: 47, leads: 19, cost_per_msg_conv: 103, cost_per_lead: 256, ctr: 1.77, cpc: 2.86, cpm: 50.51, status: 'ACTIVE', content_id: 'c1' }]
        .concat(Array.from({ length: 11 }, (_, i) => ({ campaign_name: 'حملة جلدية', adset_name: 'مجموعة ' + (i + 2), ad_name: 'إعلان ليزر ' + (i + 2), spend: 900 - i * 10, reach: 1000, impressions: 3000, msg_conv: 9, leads: 2, cost_per_msg_conv: 70, cost_per_lead: 300, ctr: 1.1, cpc: 3, cpm: 40, status: 'PAUSED', content_id: null }))),
      content: [{ id: 'c1', title: '5 تمارين لآلام الضهر في البيت' }],
      runs: [{ id: 'r1', status: 'success', started_at: ago(1), campaigns_checked: 22, adsets_checked: 31, ads_checked: 38, insight_rows: 1140, recommendations_created: 2, recommendations_skipped_duplicate: 4 }],
      esc: [{ id: 'e1', status: 'open', objective: 'LEADS', target_platform_id: '789', kpi_candidate: 'CPL', reason: 'مؤشرات متضاربة', metrics_snapshot: { cpl: 410 }, historical_evidence: { avg_cpl: 200 }, created_at: ago(2) }]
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
    window.SSMPDGotoContent = id => { window.gotoContent = id; };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/render-mediabuyer.js' });
  await page.evaluate(() => SSMPDRenderMediaBuyer.render(document.getElementById('view-container')));
  await page.waitForSelector('.mbx-shell');
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);
const ROLES = ['page_manager', 'approver', 'general_manager', 'super_admin'], DECIDERS = ['general_manager', 'super_admin'];
const settle = page => page.waitForSelector('.mbx-shell');
const typeIn = async (page, sel, text) => { await page.locator(sel).fill(''); await page.locator(sel).dispatchEvent('input'); if (text) await page.locator(sel).pressSequentially(text); };

async function shots(browser, dir) {
  for (const [w, name] of [[1440, 'desktop'], [390, 'mobile']]) {
    const { page } = await open(browser, w, 'super_admin', 2); await page.waitForTimeout(200);
    const snap = (n, full) => page.screenshot({ path: dir + '/calm-mediabuyer-built-' + n + '-' + name + '.png', fullPage: full !== false });
    await snap('main');
    if (w < 500) { await page.locator('[data-open-plan="p1"]').click(); await snap('detail', false); await page.locator('[data-close-plan]').click(); }
    await page.locator('[data-mbx-summary]').click(); await snap('summary', false); await page.locator('[data-mbx-sheet-x]').click();
    await page.locator('[data-mbx-note]').click(); await snap('note', false); await page.locator('[data-mbx-note-x]').click();
    if (w < 500) await page.locator('[data-open-plan="p1"]').click();
    await page.locator('[data-edit-plan="p1"]').click(); await snap('edit', false); await page.locator('#mb-e-x').click();
    if (w < 500) await page.locator('[data-close-plan]').click();
    for (const t of ['recs', 'esc', 'live', 'history', 'pair']) { await page.locator('[data-mbx-tab="' + t + '"]').click(); await snap(t); }
    await page.locator('[data-mbx-tab="live"]').click(); await page.locator('[data-mbx-ad="0"]').click(); await snap('live-ad', false);
    await page.close();
  }
}

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    if (process.env.SHOT) await shots(browser, process.env.SHOT);
    for (const role of ROLES) for (const width of [1440, 390]) {
      const phone = width <= 760, tag = role + '@' + width, decides = DECIDERS.includes(role);
      const { page, errors } = await open(browser, width, role);
      // Header card: title, agent status pill + run line, back arrow far right (owner 2026-11-30).
      assert.equal(await page.locator('.mbv-head h2').innerText(), 'وكيل الإعلانات');
      assert.equal(await page.locator('.mbv-head .calm-status').first().innerText(), 'يعمل');
      const runLine = await page.locator('.mbx-status').innerText();
      assert.match(runLine, /التشغيل الجاي \(تقديري\)\s+2:00 م/, 'next run «2:00 م» ' + tag + ' ' + runLine);
      if (!phone) assert.match(runLine, /آخر تشغيل\s+11:00 ص/);
      const head = await page.locator('.mbv-head').boundingBox(), back = await page.locator('[data-mbx-back]').boundingBox();
      assert(head.x + head.width - (back.x + back.width) < 40, 'back arrow far right ' + tag);
      // Info pill → ⓘ popover with the plain-Arabic note; ✕ and Esc close it (rule 10).
      assert.match(await page.locator('[data-mbx-note]').innerText(), /الاعتماد هنا بيسجّل القرار بس — التنفيذ على Meta لسه يدوي/);
      await page.locator('[data-mbx-note]').click(); assert.match(await page.locator('.mbv-pop').innerText(), /مفيش أي اتصال بـMeta ولا تنفيذ تلقائي/);
      await page.locator('[data-mbx-note-x]').click(); assert.equal(await page.locator('.mbv-pop').count(), 0, 'note ✕ ' + tag);
      await page.locator('[data-mbx-note]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.mbv-pop').count(), 0, 'note Esc ' + tag);
      // Three big numbers + «ملخص كامل» with every summary row grouped (nothing removed).
      const stats = await page.locator('.mbv-stats').innerText();
      assert.match(stats, /3[\s\S]*بانتظار اعتمادك[\s\S]*1[\s\S]*حالات تحتاج مراجعة[\s\S]*130,200\s*ج\.م[\s\S]*ميزانية مخططة/, 'stats ' + tag + ' ' + stats);
      await page.locator('[data-mbx-summary]').click();
      const sum = await page.locator('.mbv-side').innerText();
      for (const l of ['الخطط', 'خطط نشطة', 'بانتظار الاعتماد', 'حملات شغّالة', 'إجمالي الميزانيات المخططة', 'التوصيات', 'معتمدة بانتظار التنفيذ', 'موصى بإيقافها', 'موصى بتوسيعها',
        'توصيات جديدة (آخر تشغيل)', 'مكرّرة (اتخطّت)', 'تصعيدات مفتوحة', 'حالة الوكيل', 'الحالة', 'آخر تشغيل', 'آخر اتصال ناجح', 'التشغيل الجاي (تقديري)', 'حملات اتفحصت', 'مجموعات اتفحصت', 'إعلانات اتفحصت', 'صفوف بيانات الأداء'])
        assert(sum.includes(l), 'summary row ' + l + ' ' + tag);
      assert.match(sum, /حملات اتفحصت\s*22[\s\S]*مجموعات اتفحصت\s*31[\s\S]*إعلانات اتفحصت\s*38/); assert.match(sum, /1,140/);
      assert.match(sum, /آخر تشغيل\s*25 نوفمبر 2026 · 11:00 ص/, 'Arabic-friendly date ' + tag);
      assert.equal(await page.locator('.mbv-sum').count(), 18);
      await page.locator('[data-mbx-sheet-x]').click(); assert.equal(await page.locator('.mbv-side').count(), 0, 'summary ✕ ' + tag);
      await page.locator('[data-mbx-summary]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.mbv-side').count(), 0, 'summary Esc ' + tag);
      await page.locator('[data-mbx-summary]').click(); await page.mouse.click(width - 5, phone ? 20 : 300); assert.equal(await page.locator('.mbv-side').count(), 0, 'summary outside ' + tag);
      // Tabs: six for deciders (pairing only for them, as before), five otherwise; counts.
      const tabs = await page.locator('[data-mbx-tab]').allInnerTexts();
      assert.equal(tabs.length, decides ? 6 : 5, 'tabs ' + tag);
      assert.match(tabs[0], /اقتراحات الحملات\s*2/); assert.match(tabs[1], /توصيات الوكيل\s*2/); assert.match(tabs[2], /حالات تحتاج مراجعة\s*1/);
      // Plans: default «بانتظار الاعتماد» (2), the four filters, groups, search (rule 12) and «عرض 10 كمان».
      assert.equal(await page.locator('[data-plan-filter="pending_approval"]').getAttribute('aria-selected'), 'true');
      assert.equal(await page.locator('[data-open-plan]').count(), 2);
      await page.locator('[data-plan-filter="approved"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 9);
      await page.locator('[data-plan-filter="rejected"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 1);
      await page.locator('[data-plan-filter="all"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 10);
      assert.deepEqual(await page.locator('.mbv-grp span').allInnerTexts(), ['بانتظار الاعتماد', 'اتقرر قبل كده']);
      assert.match(await page.locator('.mbx-list .mbv-more').innerText(), /ظاهر 10 من 13/);
      await page.locator('[data-mbx-more="plans"]').click(); assert.equal(await page.locator('[data-open-plan]').count(), 13);
      await typeIn(page, '[data-mbx-plan-search]', 'الاسنان');
      assert.equal(await page.locator('[data-open-plan]').count(), 1, 'search ignores أ/ا ' + tag);
      assert(await page.locator('[data-mbx-plan-search]').evaluate(e => e === document.activeElement), 'search keeps focus');
      await typeIn(page, '[data-mbx-plan-search]', 'مفيش كده'); assert.match(await page.locator('.mbx-list').innerText(), /مفيش خطة بالاسم ده/);
      await typeIn(page, '[data-mbx-plan-search]', '');
      await page.locator('[data-plan-filter="pending_approval"]').click();
      if (phone) assert.equal(await page.locator('.mbx-detail').count(), 0, 'phone starts on the list');
      await page.locator('[data-open-plan="p2"]').click();
      assert(await page.locator('.mbx-detail').isVisible());
      if (phone) assert(await page.locator('.mbv-sheet-detail').isVisible(), 'phone: detail is a bottom sheet');
      const det = await page.locator('.mbx-detail').innerText();
      for (const label of ['الميزانية اليومية', 'الإجمالية', 'الفترة', 'المحتوى', '5 تمارين لآلام الضهر في البيت', 'الاستهداف', 'الاستراتيجية', 'ليه Claude بيرشحها', 'الثقة: متوسطة', 'اقترحها: وكيل الإعلانات']) assert(det.includes(label), label + ' ' + tag);
      assert.match(det, /200 ج\.م/); assert.match(det, /4,200 ج\.م/); assert(!det.includes('EGP'), 'no stray (EGP) next to ج.م'); assert(det.includes('رسايل ماسنجر') && !det.includes('MESSAGES'), 'objective in Arabic ' + tag);
      assert(!(await page.locator('.mbx-list').innerText()).includes('MESSAGES'), 'list objective in Arabic'); assert.match(det, /2026-12-01 → 2026-12-30/);
      await page.locator('.mbx-detail [data-goto-content="c1"]').click(); assert.equal(await page.evaluate(() => window.gotoContent), 'c1', 'content chip opens the content');
      // Decision bar: only for roles the server lets decide (rule 9); «اعتماد» is the only primary button.
      assert.equal(await page.locator('.mbx-detail [data-approve-plan]').count(), decides ? 1 : 0, 'approve visibility ' + tag);
      assert.equal(await page.locator('.mbx-detail [data-reject-plan]').count(), decides ? 1 : 0);
      assert.equal(await page.locator('.mbx-detail [data-edit-plan]').count(), decides ? 1 : 0);
      if (decides) {
        assert.equal(await page.locator('.mbx-detail .calm-btn.primary').count(), 1);
        await page.locator('[data-approve-plan="p2"]').click(); await page.waitForFunction(() => calls.length === 1); await settle(page);
        await page.locator('[data-reject-plan="p2"]').click(); await page.waitForFunction(() => calls.length === 2); await settle(page);
        await page.locator('[data-edit-plan="p2"]').click(); await page.waitForSelector('.mbx-modal');
        await page.locator('#mb-e-x').click(); assert.equal(await page.locator('.mbx-modal').count(), 0, 'edit ✕ closes');
        await page.locator('[data-edit-plan="p2"]').click(); await page.locator('#mb-e-cancel').click(); assert.equal(await page.locator('.mbx-modal').count(), 0, 'edit إلغاء closes');
        await page.locator('[data-edit-plan="p2"]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.mbx-modal').count(), 0, 'edit Esc closes');
        if (phone) assert(await page.locator('.mbv-sheet-detail').isVisible(), 'Esc on the dialog leaves the plan sheet open');
        await page.locator('[data-edit-plan="p2"]').click(); await page.locator('#mb-e-title').fill('عنوان جديد'); await page.locator('#mb-e-save').click();
        await page.waitForFunction(() => calls.length === 3);
        assert.deepEqual(await calls(page), ['approveMediaBuyerPlan:["p2","A1"]', 'rejectMediaBuyerPlan:["p2","A1","سبب اختبار"]',
          'updateMediaBuyerPlan:["p2",{"title":"عنوان جديد","daily_budget":"200","total_budget":"4200","targeting_summary":"أمهات 25–45 سنة","strategy_summary":"ريل بهوك سؤال"}]']);
        await settle(page);
      }
      // ✕ closes the details (phone: back to the list); back arrow / Esc / outside on the phone close the plan first.
      if (!(await page.locator('[data-close-plan]').count())) await page.locator('[data-open-plan="p1"]').click();
      await page.locator('[data-close-plan]').click();
      if (phone) { assert.equal(await page.locator('.mbv-sheet-detail').count(), 0, 'phone ✕ back to list'); assert(await page.locator('.mbx-list').isVisible()); }
      else assert.match(await page.locator('.mbx-detail').innerText(), /اختار خطة من القايمة/);
      if (phone) {
        await page.locator('[data-open-plan="p1"]').click(); await page.keyboard.press('Escape');
        assert.equal(await page.locator('.mbv-sheet-detail').count(), 0, 'Esc closes the plan sheet');
        await page.locator('[data-open-plan="p1"]').click(); await page.mouse.click(195, 10); assert.equal(await page.locator('.mbv-sheet-detail').count(), 0, 'outside closes the plan sheet');
      }
      await noOverflow(page, tag);
      // Other tabs keep their sections + buttons.
      const n0 = (await calls(page)).length;
      await page.locator('[data-mbx-tab="recs"]').click();
      const recs = await page.locator('.mbx-main').innerText();
      assert.match(recs, /توصيات الوكيل[\s\S]*SCALE — توسيع[\s\S]*زيادة ميزانية[\s\S]*الميزانية الجديدة المقترحة: 500 ج\.م[\s\S]*السبب: نتيجة كويسة/);
      assert.match(recs, /إيقاف إعلان[\s\S]*الهدف: ad \(456\)/);
      assert.equal(await page.locator('[data-approve-action="a1"]').count(), decides ? 1 : 0);
      if (decides) {
        await page.locator('[data-approve-action="a1"]').click(); await page.waitForFunction(n => calls.length === n + 1, n0); await settle(page);
        await page.locator('[data-reject-action="a1"]').click(); await page.waitForFunction(n => calls.length === n + 2, n0); await settle(page);
        assert.deepEqual((await calls(page)).slice(n0), ['approveMediaBuyerAction:["a1","A1"]', 'rejectMediaBuyerAction:["a1"]']);
      }
      await page.locator('[data-mbx-tab="esc"]').click();
      await page.locator('[data-mbx-grp="0"]').click(); // owner 2026-12-13: escalations are grouped by reason; the group opens to its rows
      assert.match(await page.locator('.mbx-main').innerText(), /حالات تحتاج مراجعة[\s\S]*LEADS — Meta ID: 789[\s\S]*KPI مرشّح: CPL[\s\S]*مؤشرات متضاربة/);
      await page.locator('.mbv-ev summary').click(); assert.match(await page.locator('.mbv-ev').innerText(), /المؤشرات:[\s\S]*410[\s\S]*الدليل التاريخي:[\s\S]*200/);
      assert.equal(await page.locator('[data-esc-resolve="e1"]').count(), decides ? 1 : 0);
      if (decides) {
        const n1 = (await calls(page)).length;
        await page.locator('[data-esc-resolve="e1"]').click(); assert.equal((await calls(page)).length, n1, 'resolve needs notes');
        await page.locator('[data-esc-reviewing="e1"]').click(); await page.waitForFunction(n => calls.length === n + 1, n1); await settle(page);
        await page.locator('[data-esc-notes-for="e1"]').fill('اتحلّت'); await page.locator('[data-esc-resolve="e1"]').click(); await page.waitForFunction(n => calls.length === n + 2, n1); await settle(page);
        await page.locator('[data-esc-notes-for="e1"]').fill('مش مشكلة'); await page.locator('[data-esc-dismiss="e1"]').click(); await page.waitForFunction(n => calls.length === n + 3, n1); await settle(page);
        assert.deepEqual((await calls(page)).slice(n1), ['setMediaBuyerEscalationStatus:["e1","reviewing","A1",null]', 'setMediaBuyerEscalationStatus:["e1","resolved","A1","اتحلّت"]', 'setMediaBuyerEscalationStatus:["e1","dismissed","A1","مش مشكلة"]']);
      }
      // Live monitoring: rows with 3 numbers, search (rule 12), «عرض 10 كمان», a row opens all 15 columns.
      await page.locator('[data-mbx-tab="live"]').click();
      assert.match(await page.locator('.mbx-main').innerText(), /المراقبة الحية[\s\S]*إعلان 1[\s\S]*حملة 1[\s\S]*4,860 ج\.م/);
      // owner 2026-12-13: the default list is what is really running (ACTIVE; with ads_live_state also «spent in the last 3 days»); the rest sits under «قديمة أو متوقفة» — nothing removed
      assert.equal(await page.locator('[data-mbx-ad]').count(), 1, 'only the running ad by default');
      assert.match(await page.locator('.mbx-main .mbv-pane-note').innerText(), /إجمالي من أول الإعلان/);
      await page.locator('[data-mbx-liveold="1"]').click();
      assert.equal(await page.locator('[data-mbx-ad]').count(), 10); assert.match(await page.locator('.mbx-main .mbv-more').innerText(), /ظاهر 10 من 11 إعلان/);
      await page.locator('[data-mbx-more="live"]').click(); assert.equal(await page.locator('[data-mbx-ad]').count(), 11);
      await typeIn(page, '[data-mbx-live-search]', 'ليزر 7'); assert.equal(await page.locator('[data-mbx-ad]').count(), 1, 'live search ' + tag);
      await typeIn(page, '[data-mbx-live-search]', '');
      await page.locator('[data-mbx-liveold="0"]').click();
      await page.locator('[data-mbx-ad="0"]').click();
      const ad = await page.locator('.mbv-side').innerText();
      for (const l of ['الحملة', 'المجموعة الإعلانية', 'الإعلان', 'الإنفاق', 'الوصول', 'الظهور', 'محادثات', 'Leads', 'تكلفة المحادثة', 'CPL', 'CTR', 'CPC', 'CPM', 'الحالة', 'المحتوى المرتبط']) assert(ad.includes(l), 'ad column ' + l);
      assert.equal(await page.locator('.mbv-side .mbv-sum').count(), 16); // 15 + «آخر يوم صرف» (owner 2026-12-13)
      assert.match(ad, /38,410[\s\S]*96,220[\s\S]*1\.77[\s\S]*شغّال/);
      await page.evaluate(() => { window.gotoContent = null; });
      await page.locator('.mbv-side [data-goto-content="c1"]').click(); assert.equal(await page.evaluate(() => window.gotoContent), 'c1', 'linked content opens');
      await page.locator('[data-mbx-sheet-x]').click(); assert.equal(await page.locator('.mbv-side').count(), 0, 'ad sheet ✕ ' + tag);
      await page.locator('[data-mbx-ad="0"]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.mbv-side').count(), 0, 'ad sheet Esc');
      await page.locator('[data-mbx-ad="0"]').click(); await page.mouse.click(width - 5, phone ? 20 : 300); assert.equal(await page.locator('.mbv-side').count(), 0, 'ad sheet outside');
      await page.locator('[data-mbx-tab="history"]').click();
      assert.match(await page.locator('.mbx-main').innerText(), /سجل القرارات[\s\S]*النهارده[\s\S]*\d{1,2}:\d{2} [صم][\s\S]*Claude اقترح/);
      assert.match(await page.locator('.mbx-main .mbv-more').innerText(), /ظاهر 20 من آخر 26 حدث/);
      await page.locator('[data-mbx-more="history"]').click(); assert.equal(await page.locator('.mbv-tl-i').count(), 26);
      if (decides) {
        await page.locator('[data-mbx-tab="pair"]').click();
        const n2 = (await calls(page)).length;
        await page.locator('[data-create-pairing-code]').click(); await page.waitForFunction(n => calls.length === n + 1, n2);
        assert.match(await page.locator('#pairing-code-result').innerText(), /ABCD-1234[\s\S]*صالح 10 دقايق/);
        await page.evaluate(() => { Object.defineProperty(navigator, 'clipboard', { value: { writeText: t => { window.copied = t; return Promise.resolve(); } }, configurable: true }); });
        await page.locator('[data-copy-pairing-package]').click(); await page.waitForFunction(() => window.copied);
        assert.match(await page.evaluate(() => window.copied), /^PAIRING_CODE=ABCD-1234\nPAIRING_EXPIRES_AT=/);
      }
      // Back arrow: another tab → «اقتراحات الحملات», then the dashboard's previous screen.
      await page.locator('[data-mbx-back]').click();
      assert.equal(await page.locator('[data-mbx-tab="plans"]').getAttribute('aria-selected'), 'true');
      await page.locator('[data-mbx-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1, 'then dashboard back');
      await noOverflow(page, tag + ' end');
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS media buyer calm v2 UI (page_manager/approver/general_manager/super_admin @1440/390): header card (back arrow far right, «يعمل» pill, run line «11:00 ص / 2:00 م», info pill + ⓘ popover ✕/Esc), 3 big numbers + «ملخص كامل» sheet with every summary row (✕/Esc/outside), 6/5 pill tabs with counts, plans: 4 filters, groups, typed Arabic-tolerant search, «عرض 10 كمان», detail (phone bottom sheet; ✕/Esc/outside) + content chip, decision bar only for general_manager/super_admin with one primary button, اعتماد/رفض/تعديل (edit dialog ✕/إلغاء/Esc) + recommendation approve/reject + escalation evidence + reviewing/resolve/dismiss + live rows (search, «عرض 10 كمان», 15-column sheet ✕/Esc/outside, linked content) + history by day «عرض 20 كمان» + pairing code/copy package with the same db calls, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
