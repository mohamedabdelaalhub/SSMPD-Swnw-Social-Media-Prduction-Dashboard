// «أداء البوستات» redesign (owner 2026-11-29, mockup docs/ui-references/mockups/social-performance-expert.html).
// Real render-performance.js + ops-panels.js + every page stylesheet, mocked Supabase, as every role that can open the tab
// (roles.js: page_manager, approver, general_manager, super_admin) at 1440 and 390. Presses every button, filter and sort,
// the back arrow, the weekly plan and «تعطيل», and checks the same reads/RPCs go out.
const assert = require('node:assert/strict'), { chromium } = require('playwright');
const { openPerformance } = require('./helpers/performance-harness.cjs');
const COLUMNS = 'job_id,brand,content_id,published_at,fb_reach,fb_clicks,fb_reactions,fb_comments,fb_shares,ig_reach,ig_likes,ig_comments,ig_saves,ig_shares,item:content_items(title,content_format)';

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'approver', 'general_manager', 'super_admin']) for (const width of [1440, 390]) {
      const phone = width <= 760, tag = role + '@' + width;
      const { page, errors } = await openPerformance(browser, width, 900, { role });
      const kpi = async i => (await page.locator('.pf-kpis .value').nth(i).innerText()).trim();
      const calls = () => page.evaluate(() => calls.slice());
      // Same read as before: post_insights with the same columns, paged; content memory loaded once.
      const c0 = await calls();
      assert(c0.includes('from:post_insights'), 'reads post_insights ' + tag);
      assert(c0.includes('range:0-499:' + COLUMNS), 'same columns, same page size ' + tag);
      assert.equal(c0.filter(c => c === 'contentLearnings').length, 1);
      // Top bar: title, weekly plan in the bar, back arrow at the far left.
      assert.equal(await page.locator('.pf-bar h2').innerText(), 'أداء البوستات');
      const bar = await page.locator('.pf-bar').boundingBox(), back = await page.locator('[data-pf-page-back]').boundingBox();
      assert(back.x - bar.x < 48, 'back arrow far left ' + tag);
      assert.equal(await page.locator('[data-ops-weekly]').count(), 1, 'one weekly-plan button');
      assert.match(await page.locator('[data-ops-weekly]').textContent(), /خطة الأسبوع القادم \(Brief للوكيل\)/);
      await page.locator('[data-ops-weekly]').click(); assert.equal(await page.evaluate(() => window.weeklyOpened), 1);
      await page.locator('[data-pf-page-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1);
      // Numbers, English digits.
      assert.equal(await kpi(0), '24');
      for (let i = 0; i < 4; i++) assert.match(await kpi(i), /^[0-9.,%]+$/, 'English digits');
      assert.match(await page.locator('.pf-note').innerText(), /أولية/);
      // Filters: page, last N, date range, reset.
      await page.locator('#pf-brand').selectOption('sono'); await page.getByRole('button', { name: 'عرض النتائج', exact: true }).click();
      assert.equal(await kpi(0), '12');
      await page.locator('#pf-mode').selectOption('count'); assert(await page.locator('#pf-count').isVisible());
      await page.locator('#pf-count').fill('5'); await page.getByRole('button', { name: 'عرض النتائج', exact: true }).click();
      assert.equal(await kpi(0), '5'); assert.match(await page.locator('.pf-scope').innerText(), /آخر 5 بوست/);
      await page.locator('#pf-brand').selectOption(''); await page.locator('#pf-mode').selectOption('dates');
      assert(await page.locator('#pf-from').isVisible() && await page.locator('#pf-to').isVisible());
      await page.locator('#pf-from').fill('2026-11-20'); await page.locator('#pf-to').fill('2026-11-27'); await page.getByRole('button', { name: 'عرض النتائج', exact: true }).click();
      assert.equal(await kpi(0), '8');
      await page.getByRole('button', { name: 'إلغاء الفلترة', exact: true }).click();
      assert.equal(await kpi(0), '24'); assert.equal(await page.locator('#pf-mode').inputValue(), 'all');
      assert.equal((await calls()).filter(c => c.startsWith('range:')).length, c0.filter(c => c.startsWith('range:')).length, 'filters reuse the loaded rows');
      // The three questions: ranked bars + columns in a left→right box, every number of the old tables still there.
      assert.equal(await page.locator('.pf-q').count(), 3);
      assert.equal(await page.locator('.pf-rank .lab').count(), 4, 'four content types');
      assert.deepEqual(await page.locator('.pf-rank .h.n').allTextContents(), ['متوسط الوصول', 'نسبة التفاعل', 'بوستات']);
      const dayCard = page.locator('.pf-q').nth(2), slotCard = page.locator('.pf-q').nth(1);
      assert.equal(await dayCard.locator('.bar-c').count(), 7); assert.equal(await slotCard.locator('.bar-c').count(), 5);
      const dayLabs = await dayCard.locator('.lab').allTextContents(); assert.equal(dayLabs[0], 'السبت'); assert.equal(dayLabs[6], 'الجمعة');
      const xs = await dayCard.locator('.lab').evaluateAll(ls => ls.map(l => l.getBoundingClientRect().left));
      assert(xs[0] < xs[6], 'week runs left→right (Saturday on the left) ' + tag);
      assert.match(await slotCard.locator('.lab small').first().innerText(), /^12–6$/, 'hours in English digits on their own line');
      assert.equal(await dayCard.locator('.bar-c.best').count(), 1, 'one best column');
      assert.equal(await page.locator('.pf-sr table').count(), 2, 'screen-reader tables for the two column charts');
      assert(!/[٠-٩]/.test(await page.locator('.pf-grid').innerText()), 'no Arabic-Indic digits');
      // Sort: desktop header buttons; phones «ترتيب حسب» presses the same buttons.
      const firstReach = () => page.locator('.pf-table tbody tr').first().locator('td').nth(4).innerText();
      const sortBy = async i => { if (phone) await page.locator('[data-pf-sort-select]').selectOption(String(i)); else await page.locator(`[data-pf-sort="${i}"]`).click(); };
      await sortBy(4); assert.equal(await firstReach(), '7,639', 'largest Facebook reach first ' + tag);
      if (!phone) { await page.locator('[data-pf-sort="4"]').click(); assert.equal(await firstReach(), '800', 'second press reverses'); }
      else { assert(await page.locator('[data-pf-sort-select]').isVisible()); assert.equal(await page.locator('.pf-table thead').evaluate(e => e.getBoundingClientRect().height <= 1), true, 'phones show a list, not the header row'); }
      for (let i = 0; i < 10; i++) { await sortBy(i); assert.match(await page.locator(`[data-pf-sort="${i}"]`).evaluate(b => b.closest('th').getAttribute('aria-sort') || ''), /ending$/, 'column ' + i + ' sorts'); }
      // Content memory under the table; «تعطيل» only for super admin / general manager.
      const mem = page.locator('[data-pf-memory] .ops-learn');
      assert.equal(await mem.count(), 1); await mem.locator('summary').click();
      assert.equal(await mem.locator('.ops-rule').count(), 2);
      const canEdit = role === 'super_admin' || role === 'general_manager';
      assert.equal(await mem.locator('[data-ops-off]').count(), canEdit ? 2 : 0, '«تعطيل» per role ' + tag);
      if (canEdit) { await mem.locator('[data-ops-off="L1"]').click(); await page.waitForFunction(() => calls.includes('setLearningActive:L1:false')); assert.equal(await mem.locator('.ops-rule').count(), 1); }
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow ' + tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS post performance expert UI (page_manager/approver/general_manager/super_admin @1440/390): same post_insights read + content memory, top bar weekly plan + back arrow far left, filters page/last N/dates/reset, 4 numbers in English digits, ranked bars + left→right columns with every old number, 10 sortable columns (phone «ترتيب حسب»), «تعطيل» only for super admin/general manager with setLearningActive, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
