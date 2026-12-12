// «أداء البوستات» — ستايل سونو الهادي، التصور v2 المعتمد (المالك 2026-12-06: «موافق، الأسهم تفضل والأبرز اديني الخيارين كفلتر
// بالوصول وأعلى نسبة تفاعل»; mockup docs/ui-references/mockups/calm-performance-v2.html).
// Real render-performance.js + ops-panels.js + every page stylesheet, mocked Supabase, as every role that can open the tab
// (roles.js: page_manager, approver, general_manager, super_admin) at 1440 and 390. Presses every button (rule 9), opens and closes every
// sheet/panel with ✕ (rule 10), types in the post search with Arabic letter variants (rule 12), and checks the same reads/RPCs go out.
const assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const { openPerformance } = require('./helpers/performance-harness.cjs');
const COLUMNS = 'job_id,brand,content_id,published_at,fb_reach,fb_clicks,fb_reactions,fb_comments,fb_shares,ig_reach,ig_likes,ig_comments,ig_saves,ig_shares,item:content_items(title,content_format)';
const pctOf = s => parseFloat(String(s).replace('%', ''));
const numOf = s => Number(String(s).replace(/[^0-9.]/g, ''));

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'approver', 'general_manager', 'super_admin']) for (const width of [1440, 390]) {
      const phone = width <= 720, tag = role + '@' + width;
      const { page, errors } = await openPerformance(browser, width, 900, { role });
      const kpi = async i => (await page.locator('.pfc-kpi .value').nth(i).innerText()).trim();
      const calls = () => page.evaluate(() => calls.slice());
      const dialog = page.locator('.pfc-sheet[role="dialog"]');
      const closeSheet = async how => {
        if (how === 'esc') await page.keyboard.press('Escape');
        else if (how === 'scrim') await page.locator('[data-pf-scrim]').click({ position: { x: 5, y: 5 } });
        else await dialog.locator('[data-pf-close]').click();
        assert.equal(await dialog.count(), 0, 'sheet closed by ' + (how || '✕') + ' ' + tag);
      };
      // Same read as before: post_insights with the same columns, paged; content memory loaded once.
      const c0 = await calls();
      assert(c0.includes('from:post_insights'), 'reads post_insights ' + tag);
      assert(c0.includes('range:0-499:' + COLUMNS), 'same columns, same page size ' + tag);
      assert.equal(c0.filter(c => c === 'contentLearnings').length, 1);

      // Header card: title, one primary button (weekly plan), back arrow at the far right (owner 2026-11-30).
      assert.equal(await page.locator('.pfc-title h2').innerText(), 'أداء البوستات');
      const head = await page.locator('.pfc-head').first().boundingBox(), back = await page.locator('[data-pf-page-back]').boundingBox();
      assert((head.x + head.width) - (back.x + back.width) < 40, 'back arrow far right ' + tag);
      assert.equal(await page.locator('[data-ops-weekly]').count(), 1, 'one weekly-plan button');
      assert.equal(await page.locator('.pf-shell .calm-btn.primary:visible').count(), 1, 'one primary button on the screen ' + tag);
      assert.match(await page.locator('[data-ops-weekly]').innerText(), /خطة الأسبوع القادم/);
      assert.match(await page.locator('[data-ops-weekly]').getAttribute('title'), /Brief للوكيل.*ذاكرة الأداء وتقرير الجمعة وجدول النشر/);
      await page.locator('[data-ops-weekly]').click(); assert.equal(await page.evaluate(() => window.weeklyOpened), 1);
      await page.locator('[data-pf-page-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1);

      // Four numbers, English digits; few-posts notice as a small pill.
      assert.equal(await page.locator('.pfc-kpi').count(), 4);
      assert.equal(await kpi(0), '24');
      for (let i = 0; i < 4; i++) assert.match(await kpi(i), /^[0-9.,%]+$/, 'English digits');
      assert.match(await page.locator('.pfc-few').innerText(), /أولية/);

      // Page switch.
      await page.locator('[data-pf-brand="sono"]').click(); assert.equal(await kpi(0), '12');
      assert.equal(await page.locator('[data-pf-brand="sono"]').getAttribute('aria-pressed'), 'true');
      assert.match(await page.locator('[data-pf-chip]').innerText(), /سونو/);
      // «آخر عدد»: the panel opens, ✕ closes it without applying, then apply 5.
      await page.locator('[data-pf-mode="count"]').click();
      assert(await page.locator('[data-pf-pop]').isVisible() && await page.locator('#pf-count').isVisible());
      assert(!(await page.locator('#pf-from').isVisible()), 'date fields hidden for «آخر عدد»');
      await page.locator('[data-pf-pop-x]').click(); assert(!(await page.locator('[data-pf-pop]').isVisible()), '✕ closes the panel ' + tag);
      assert.equal(await kpi(0), '12', '✕ does not apply');
      await page.locator('[data-pf-mode="count"]').click(); await page.locator('#pf-count').fill('5'); await page.getByRole('button', { name: 'عرض النتائج', exact: true }).click();
      assert.equal(await kpi(0), '5'); assert.match(await page.locator('[data-pf-chip]').innerText(), /آخر 5 بوست/);
      assert.equal(await page.locator('.pfc-kpi').nth(0).locator('[data-pf-trend]').count(), 0, 'no count arrow for «آخر عدد»');
      assert.equal(await page.locator('.pfc-kpi').nth(1).locator('[data-pf-trend]').count(), 1, 'reach arrow vs the 5 posts before ' + tag);
      // «فترة»: 8 posts in the week, arrows against the week before.
      await page.locator('[data-pf-brand=""]').click(); await page.locator('[data-pf-mode="dates"]').click();
      assert(await page.locator('#pf-from').isVisible() && await page.locator('#pf-to').isVisible());
      await page.locator('#pf-from').fill('2026-11-20'); await page.locator('#pf-to').fill('2026-11-27'); await page.getByRole('button', { name: 'عرض النتائج', exact: true }).click();
      assert.equal(await kpi(0), '8');
      assert.equal(await page.locator('[data-pf-trend]').count(), 4, 'four arrows vs the previous 8 days ' + tag);
      for (const t of await page.locator('[data-pf-trend] b').allInnerTexts()) assert.match(t, /^[+−]?[0-9]+%$/, 'arrow value in English digits');
      // Reset (the ✕ on the active-filter chip = «إلغاء الفلترة»).
      await page.getByRole('button', { name: 'إلغاء الفلترة', exact: true }).click();
      assert.equal(await kpi(0), '24'); assert.equal(await page.locator('[data-pf-chip]').count(), 0);
      assert.equal(await page.locator('[data-pf-mode="all"]').getAttribute('aria-pressed'), 'true');
      assert.equal((await calls()).filter(c => c.startsWith('range:')).length, c0.filter(c => c.startsWith('range:')).length, 'filters reuse the loaded rows');

      // The three questions: one-line answer + mini chart, every number in the «كل الأرقام» sheet.
      assert.equal(await page.locator('.pfc-q').count(), 3);
      assert.equal(await page.locator('[data-pf-q="fmt"] .pfc-bar').count(), 4, 'four content types');
      assert.equal(await page.locator('[data-pf-q="slot"] .pfc-cols-b i').count(), 5);
      const dayCard = page.locator('[data-pf-q="day"]');
      assert.equal(await dayCard.locator('.pfc-cols-b i').count(), 7);
      const dayLabs = await dayCard.locator('.pfc-cols-l span').allTextContents(); assert.equal(dayLabs[0], 'السبت'); assert.equal(dayLabs[6], 'الجمعة');
      const xs = await dayCard.locator('.pfc-cols-l span').evaluateAll(ls => ls.map(l => l.getBoundingClientRect().left));
      assert(xs[0] < xs[6], 'week runs left→right (Saturday on the left) ' + tag);
      assert.equal(await dayCard.locator('.pfc-cols-b i.best').count(), 1, 'one best column');
      assert.equal(await page.locator('.pfc-sr table').count(), 3, 'screen-reader tables for the three questions');
      assert(!/[٠-٩]/.test(await page.locator('.pfc-g3').innerText()), 'no Arabic-Indic digits');
      for (const [key, rowsN, how] of [['fmt', 4, ''], ['slot', 5, 'esc'], ['day', 7, 'scrim']]) {
        await page.locator(`[data-pf-qopen="${key}"]`).click();
        assert(await dialog.isVisible(), 'question sheet open ' + key);
        assert.equal(await dialog.locator('tbody tr').count(), rowsN, 'every row in the sheet ' + key);
        assert.deepEqual(await dialog.locator('thead th').allTextContents(), ['', 'متوسط الوصول', 'نسبة التفاعل', 'بوستات']);
        await closeSheet(how);
      }
      assert.match(await page.locator('[data-pf-q="slot"] .pfc-cols-l span').first().innerText(), /^12–6$/, 'hours in English digits');

      // Highlights: top 3 / bottom 3, by reach then by engagement rate (owner 2026-12-06).
      const top = page.locator('[data-pf-top] .pfc-post'), bottom = page.locator('[data-pf-bottom] .pfc-post');
      assert.equal(await top.count(), 3); assert.equal(await bottom.count(), 3);
      const reachOf = async loc => (await loc.locator('.pfc-nums b').evaluateAll(bs => bs.filter((_, i) => i % 2 === 0).map(b => b.textContent))).map(t => t.endsWith('k') ? parseFloat(t) * 1000 : numOf(t));
      const rTop = await reachOf(page.locator('[data-pf-top]')), rBot = await reachOf(page.locator('[data-pf-bottom]'));
      assert(rTop[0] >= rTop[2] && rTop[2] >= rBot[2] && rBot[2] >= rBot[0], 'ranked by reach, weakest first in «الأضعف» ' + tag);
      await page.locator('[data-pf-hl="rate"]').click();
      assert.equal(await page.locator('[data-pf-hl="rate"]').getAttribute('aria-pressed'), 'true');
      const rateOf = async sel => (await page.locator(sel + ' .pfc-nums b').evaluateAll(bs => bs.filter((_, i) => i % 2 === 1).map(b => b.textContent))).map(pctOf);
      const tTop = await rateOf('[data-pf-top]'), tBot = await rateOf('[data-pf-bottom]');
      assert(tTop[0] >= tTop[2] && tTop[2] >= tBot[2] && tBot[2] >= tBot[0], 'ranked by engagement rate ' + tag);
      assert.match(await page.locator('[data-pf-top] .pfc-sec-h p').innerText(), /نسبة تفاعل/);
      await page.locator('[data-pf-hl="reach"]').click();
      const firstTitle = (await top.first().locator('.pfc-tt').innerText()).trim();
      await top.first().click();
      assert.equal((await dialog.locator('h3').innerText()).trim(), firstTitle, 'highlight opens its detail');
      await closeSheet();

      // «كل البوستات» full view: search, sort, column sort + reverse, page/type filters, 10 per page, detail sheet with every column.
      assert.match(await page.locator('.pfc-allrow h3').innerText(), /كل البوستات \(24\)/);
      await page.locator('[data-pf-all]').click();
      assert.equal(await page.locator('.pfc-title h2').innerText(), 'كل البوستات');
      const rows = page.locator('[data-pf-list] .pfc-lrow');
      assert.equal(await rows.count(), 10, '10 at a time ' + tag);
      if (phone) {
        await page.getByRole('button', { name: 'عرض 10 كمان', exact: true }).click(); assert.equal(await rows.count(), 20);
        await page.getByRole('button', { name: 'عرض 10 كمان', exact: true }).click(); assert.equal(await rows.count(), 24);
        assert.equal(await page.locator('[data-pf-more]').count(), 0, 'no «عرض 10 كمان» at the end');
      } else {
        assert.match(await page.locator('.pfc-info').innerText(), /صفحة 1 من 3/);
        await page.locator('[data-pf-pg="3"]').click(); assert.equal(await rows.count(), 4); assert.match(await page.locator('.pfc-info').innerText(), /صفحة 3 من 3/);
        await page.getByRole('button', { name: 'الصفحة السابقة' }).click(); assert.match(await page.locator('.pfc-info').innerText(), /صفحة 2 من 3/);
        await page.getByRole('button', { name: 'الصفحة التالية' }).click(); assert.match(await page.locator('.pfc-info').innerText(), /صفحة 3 من 3/);
        await page.locator('[data-pf-pg="1"]').click();
      }
      // Search (rule 12 spirit): «الجلديه» finds «الجلدية».
      const search = page.locator('[data-pf-search]');
      await search.fill('الجلديه');
      const found = await rows.locator('.pfc-tt').allInnerTexts();
      assert(found.length >= 1 && found.every(t => /الجلدية/.test(t)), 'search ignores ة/ه ' + tag);
      await search.fill('إزاي'); assert((await rows.locator('.pfc-tt').allInnerTexts()).every(t => /إزاي/.test(t)));
      await search.fill('ازاي'); assert((await rows.count()) >= 1, 'search ignores أ/إ/ا');
      await search.fill('مفيش حاجة كده'); assert.equal(await rows.count(), 0); assert.match(await page.locator('[data-pf-list]').innerText(), /مفيش بوست بالاسم ده/);
      await search.fill('');
      // Sort switch: highest reach, highest rate, newest.
      const firstTt = async () => (await rows.first().locator('.pfc-tt').innerText()).trim();
      await page.locator('[data-pf-sort="reach"]').click();
      const reaches = await rows.evaluateAll((rs, ph) => rs.map(r => Number((ph ? r.querySelector('.pfc-mnums b') : r.querySelector('.pfc-c')).textContent.replace(/[^0-9]/g, ''))), phone);
      assert.deepEqual(reaches, [...reaches].sort((a, b) => b - a), 'highest reach first ' + tag);
      assert.equal(reaches[0], await page.evaluate(() => Math.max(...fixture.map(r => r.fb_reach + r.ig_reach))));
      const openFirstDetail = async () => { await rows.first().click(); const t = await dialog.innerText(); await closeSheet(); return t; };
      // Every column of the old table stays sortable: «ترتيب بعمود تاني», then «اعكس الترتيب».
      await page.locator('[data-pf-col]').selectOption('4');
      assert.match(await openFirstDetail(), /وصول فيسبوك\s*7,639/, 'largest Facebook reach first ' + tag);
      await page.locator('[data-pf-dir]').click();
      assert.match(await openFirstDetail(), /وصول فيسبوك\s*800/, 'reverse = smallest first ' + tag);
      for (let i = 0; i < 10; i++) { await page.locator('[data-pf-col]').selectOption(String(i)); assert.equal(await rows.count(), 10, 'column ' + i + ' sorts'); assert.equal(await page.locator('[data-pf-col]').inputValue(), String(i)); }
      await page.locator('[data-pf-sort="rate"]').click(); assert.equal(await page.locator('[data-pf-sort="rate"]').getAttribute('aria-pressed'), 'true');
      await page.locator('[data-pf-sort="new"]').click(); assert.equal(await firstTt(), 'عرض جلسات العلاج الطبيعي — 6 بسعر 5', 'newest first');
      // Type and page chips.
      await page.locator('[data-pf-ftype]').selectOption('video');
      for (const m of await rows.locator('.pfc-meta').allInnerTexts()) assert.match(m, /فيديو \/ ريل/);
      await page.locator('[data-pf-ftype]').selectOption('');
      await page.locator('[data-pf-fbrand]').selectOption('dr_dina');
      for (const m of await rows.locator('.pfc-pg').allInnerTexts()) assert.equal(m, 'د. دينا');
      await page.locator('[data-pf-fbrand]').selectOption('');
      // Detail sheet: every column of the old table.
      await rows.nth(2).click();
      const det = await dialog.innerText();
      for (const label of ['الوصول', 'التفاعل', 'نسبة التفاعل', 'وصول فيسبوك', 'تفاعل فيسبوك', 'وصول انستجرام', 'حفظ', 'مشاركة', 'الصفحة', 'النوع', 'اتنشر']) assert(det.includes(label), 'detail has ' + label);
      assert(!/[٠-٩]/.test(det), 'English digits in the detail');
      await closeSheet('esc');
      await rows.first().click(); await closeSheet('scrim');
      // Back from the full view to the screen.
      await page.locator('[data-pf-all-back]').click();
      assert.equal(await page.locator('.pfc-title h2').innerText(), 'أداء البوستات');

      // Content memory card: «عرض» opens the rules; «تعطيل» only for super admin / general manager.
      const mem = page.locator('[data-pf-memory] .ops-learn');
      assert.equal(await mem.count(), 1); assert.match(await mem.locator('h3').innerText(), /ذاكرة المحتوى\s*2 قاعدة/);
      await mem.locator('[data-ops-mem]').click(); assert.equal(await mem.locator('[data-ops-mem]').getAttribute('aria-expanded'), 'true');
      assert.equal(await mem.locator('.ops-rule').count(), 2);
      const canEdit = role === 'super_admin' || role === 'general_manager';
      assert.equal(await mem.locator('[data-ops-off]').count(), canEdit ? 2 : 0, '«تعطيل» per role ' + tag);
      if (canEdit) { await mem.locator('[data-ops-off="L1"]').click(); await page.waitForFunction(() => calls.includes('setLearningActive:L1:false')); assert.equal(await mem.locator('.ops-rule').count(), 1); }
      await mem.locator('[data-ops-mem]').click(); assert.equal(await mem.locator('.ops-rule:visible').count(), 0, '«إخفاء» closes it');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow ' + tag);
      assert(!(await calls()).some(c => /^(rpc|insert|update|delete|upsert)/.test(c)), 'no writes besides «تعطيل» ' + tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS post performance calm v2 UI (page_manager/approver/general_manager/super_admin @1440/390): same post_insights read + content memory, header with one primary weekly-plan button + back arrow far right, page switch, «آخر عدد»/«فترة» panel with ✕ + «عرض النتائج», active-filter chip ✕ = «إلغاء الفلترة», 4 numbers + trend arrows in English digits, 3 question cards + «كل الأرقام» sheets (✕/Esc/outside), أبرز/الأضعف by reach and by engagement rate, «كل البوستات» view with Arabic-tolerant search, sort switch, all 10 column sorts + reverse, type/page chips, 10 per page (phone «عرض 10 كمان»), detail sheet with every column, back to the screen, memory card «عرض»/«تعطيل» per role, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
