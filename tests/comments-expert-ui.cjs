// Comments inbox redesign (owner 2026-11-29 «طبّق تصميم التعليقات», mockup docs/ui-references/mockups/social-comments-expert.html).
// Real render-comments.js + every page stylesheet in index order, mocked Supabase, as the two real roles that use it
// (page_manager, super_admin) at 1440 and 390. Presses every button the redesign added or moved and every keyboard shortcut,
// and checks that the same RPCs / edge-function calls go out with the same payloads.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert'];

const NOW = (d => { d.setHours(12, 0, 0, 0); return d; })(new Date());
async function open(browser, width, role, extra) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
  // The page reads «now» at local noon: «آخر سحب» (2 min ago) and the day groups (النهارده/امبارح/أقدم) must not
  // depend on the hour CI runs (main 5fc4e28 ran 00:00–00:02 UTC → «آخر سحب امبارح 11:59 م», red).
  await page.clock.setFixedTime(NOW);
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://cmx.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://cmx.test/');
  await page.evaluate(n => { window.EXTRA = n; }, extra || 0);
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(role => {
    window.apiCalls = []; window.setInterval = () => 0; window.confirm = () => true; window.alert = x => { throw Error(x); };
    const ago = m => new Date(Date.now() - m * 60000).toISOString();
    const C = (id, name, plat, cat, msg, m, extra) => Object.assign({ id, brand: 'sono', platform: plat, status: 'new', author_name: name, message: msg, commented_at: ago(m), author_is_page: false, sensitive: false, category: cat, content_id: 'p1', comment_url: 'https://www.facebook.com/x?comment_id=' + id }, extra || {});
    window.fixtures = {
      social_comments: [
        C('c1', 'منى أحمد', 'facebook', 'general', 'السعر كام؟', 70, { status: 'drafted', suggested_reply: 'رد مقترح محفوظ' }),
        C('c2', 'نور محمد', 'facebook', 'complaint', 'شكوى اختبار', 80, { sensitive: true, content_id: 'p2' }),
        C('c3', 'عمر سعيد', 'instagram', 'medical_sensitive', 'سؤال طبي اختبار', 20, { brand: 'dr_dina', content_id: 'p2' }),
        C('c4', 'أحمد جمال', 'facebook', 'general', 'اتردّ عليه', 3000, { status: 'replied', final_reply: 'ردنا', replied_at: ago(2990), handled_by: 'A1' })
      ],
      social_reply_templates: [{ id: 't1', brand: 'sono', active: true, examples: ['مثال'], reply_text: 'نص', uses_count: 1 }],
      content_items: [{ id: 'p1', title: 'عرض العلاج الطبيعي' }, { id: 'p2', title: 'عيادة الأسنان' }],
      social_messages: [{ id: 'm1', conversation_id: 'live', sender_name: 'سارة محمود', platform: 'facebook', brand: 'sono', status: 'new', is_page: false, message: 'ينفع بكرة؟', sent_at: ago(30), conversation_url: 'https://www.facebook.com/messages/t/live' }],
      social_settings: { value: { comments: true, messages: true, started_at: ago(2) } }, admins: [{ id: 'A1', name: 'منى' }]
    };
    // Big inbox (calm v2 paging): N more pending comments spread over the last days.
    for (let i = 0; i < (window.EXTRA || 0); i++) fixtures.social_comments.push(C('x' + i, 'عميل ' + i, 'facebook', 'general', 'سؤال رقم ' + i, 5 + i * 120, { content_id: 'p1' }));
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDBackNav = { back: () => { window.navBack = (window.navBack || 0) + 1; return true; } };
    window.SSMPDDb = { client: {
      from: name => { const q = { select() { return q; }, order() { return q; }, limit() { return q; }, eq() { return q; }, in() { return q; }, is() { return q; }, gte() { return q; }, lte() { return q; }, maybeSingle() { return q; }, then(ok, bad) { return Promise.resolve({ data: fixtures[name], error: null }).then(ok, bad); } }; return q; },
      rpc: async (n, p) => { if (/^social_conversation_lead/.test(n)) return { data: { lead: null } }; apiCalls.push({ kind: 'rpc', name: n, payload: p }); return { data: true }; },
      functions: { invoke: async (n, p) => { apiCalls.push({ kind: 'function', name: n, payload: p }); return { data: { ok: true, text: 'رد مقترح جديد' } }; } }
    } };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/render-comments.js' });
  await page.evaluate(() => SSMPDRenderComments.render(document.querySelector('main')));
  await page.waitForSelector('.cm-inbox');
  return { page, errors };
}
const calls = page => page.evaluate(() => apiCalls.map(c => c.kind + ':' + c.name + ':' + JSON.stringify(c.payload)));
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'super_admin']) for (const width of [1440, 390]) {
      const phone = width <= 760, tag = role + '@' + width;
      let { page, errors } = await open(browser, width, role);
      // Calm v2 header card: back arrow far right (→, owner 2026-11-30), title, autopilot pill, «آخر سحب» pill with the pull button
      // inside, ⌨ shortcuts popover, pill tabs with counts; the overdue warning is a small «N متأخرين» pill in the list card.
      assert.equal(await page.locator('.cm-bar h2').innerText(), 'التعليقات');
      if (!phone) assert.match(await page.locator('.cm-sync').innerText(), /^آخر سحب \d{1,2}:\d{2} [صم]$/, 'last pull time, English digits');
      assert.equal(await page.locator('#cm-refresh').getAttribute('title'), 'اسحب التعليقات الجديدة دلوقتي');
      const bar = await page.locator('.cm-bar').boundingBox(), back = await page.locator('[data-cm-page-back]').boundingBox();
      assert((bar.x + bar.width) - (back.x + back.width) < 8, 'back arrow sits at the far right ' + tag);
      assert(await page.locator('[data-cm-page-back] svg').count() === 1, 'back arrow is an icon');
      for (const s of ['inbox', 'messages', 'templates', 'alerts']) assert.equal(await page.locator(`button[data-section="${s}"]`).count(), 1);
      assert.match(await page.locator('[data-section="inbox"]').innerText(), /التعليقات\s*3/);
      if (!phone) {
        assert.equal(await page.locator('.cm-autopilot').innerText(), 'الرد التلقائي شغال');
        assert.match(await page.locator('.cm-autopilot').getAttribute('title'), /الرد التلقائي شغال على: التعليقات والرسايل/);
      }
      assert.match(await page.locator('.cm-overdue').innerText(), /^2 متأخرين$/);
      assert.match(await page.locator('.cm-overdue').getAttribute('title'), /فيه 2 تعليق مستني رد من أكتر من ساعة — الرد السريع بيفرق مع الناس/);
      // Separate floating cards with a gap (header card, list card, conversation card).
      const topBox = await page.locator('.cm-top').boundingBox(), listBox = await page.locator('.cm-list-pane').boundingBox();
      assert(listBox.y - (topBox.y + topBox.height) >= 12, 'header and list are separate cards ' + tag);
      // ⌨ popover: opens, lists the shortcuts, ✕ closes it; Esc closes it too.
      await page.locator('[data-cm-keys]').click();
      assert.match(await page.locator('.cm-keys-pop').innerText(), /اختصارات الكيبورد[\s\S]*اعتمد وانشر[\s\S]*تجاهل/);
      await page.locator('[data-cm-keys-close]').click(); assert.equal(await page.locator('.cm-keys-pop').count(), 0, '✕ closes the shortcuts');
      await page.locator('[data-cm-keys]').click(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.cm-keys-pop').count(), 0, 'Esc closes the shortcuts');
      // Times read «12:30 ص»: in Arabic order the ص/م sits to the LEFT of the digits.
      const timeOrder = await page.evaluate(() => [...document.querySelectorAll('.cm-conv-time,.cm-sync')].filter(e => /\d:\d\d [صم]/.test(e.textContent)).map(e => {
        const t = e.querySelector('bdi') || e, node = [...t.childNodes].concat([...t.querySelectorAll('*')].flatMap(x => [...x.childNodes])).find(n => n.nodeType === 3 && /[صم]$/.test(n.textContent.trim()));
        const txt = node.textContent, r1 = document.createRange(), r2 = document.createRange(), i = txt.search(/\d/), j = txt.search(/ [صم]/) + 1;
        r1.setStart(node, i); r1.setEnd(node, i + 1); r2.setStart(node, j); r2.setEnd(node, j + 1);
        return r2.getBoundingClientRect().right <= r1.getBoundingClientRect().left + 1;
      }));
      assert(timeOrder.length && timeOrder.every(Boolean), 'times read «12:30 ص» ' + tag + ' ' + JSON.stringify(timeOrder));
      // Rows: tags line (category · post), sensitive tag, late time in orange.
      assert.equal(await page.locator('.cm-conv').count(), 3);
      assert.match(await page.locator('.cm-conv', { hasText: 'نور محمد' }).locator('.cm-conv-tags').innerText(), /حساس — راجعه بنفسك/);
      assert.equal(await page.locator('.cm-conv', { hasText: 'منى أحمد' }).locator('.cm-conv-time.late').count(), 1);
      assert.equal(await page.locator('.cm-conv', { hasText: 'عمر سعيد' }).locator('.cm-conv-time.late').count(), 0);
      // Newest activity first: on a computer the newest one is open; pick «منى أحمد».
      if (phone) assert(await page.locator('.cm-chat-pane').isHidden());
      else assert.match(await page.locator('.cm-conv.on b').first().innerText(), /عمر سعيد/);
      assert.deepEqual(await page.locator('.cm-conv .cm-conv-name b').allInnerTexts(), ['عمر سعيد', 'منى أحمد', 'نور محمد']);
      await page.locator('.cm-conv', { hasText: 'منى أحمد' }).click();
      // Composer: suggested reply prefilled and labelled; «اقترح رد تاني», «اعتمد وانشر», «تجاهل».
      assert.equal(await page.locator('.cm-chat-pane .cm-input').inputValue(), 'رد مقترح محفوظ');
      assert.match(await page.locator('.cm-sugg-label').innerText(), /رد مقترح\s*— عدّله أو انشره زي ما هو/);
      await page.locator('.cm-chat-pane [data-suggest]').click();
      await page.waitForFunction(() => document.querySelector('.cm-chat-pane .cm-input').value === 'رد مقترح جديد');
      assert.deepEqual(await calls(page), ['function:meta-comments:{"body":{"action":"suggest","id":"c1"}}']);
      await page.locator('.cm-chat-pane .cm-input').fill('ردي النهائي');
      await page.locator('.cm-chat-pane [data-approve]').click();
      await page.waitForFunction(() => apiCalls.length === 3);
      assert.deepEqual((await calls(page)).slice(1), ['rpc:social_comment_approve:{"p_id":"c1","p_reply":"ردي النهائي"}', 'function:meta-comments:{"body":{"id":"c1"}}']);
      await page.waitForSelector('.cm-inbox');
      if (phone && await page.locator('[data-cm-back]').isVisible()) await page.locator('[data-cm-back]').click();
      await page.locator('.cm-conv', { hasText: 'عمر سعيد' }).click();
      await page.locator('.cm-chat-pane [data-ignore]').click();
      await page.waitForFunction(() => apiCalls.length === 4);
      assert.equal((await calls(page))[3], 'rpc:social_comment_ignore:{"p_id":"c3"}');
      await page.waitForSelector('.cm-inbox');
      // Details pane: ✕ closes it, ⓘ brings it back (desktop); on phones ⓘ opens the sheet and its ✕ closes it.
      if (phone && await page.locator('[data-cm-back]').isVisible()) await page.locator('[data-cm-back]').click();
      await page.locator('.cm-conv', { hasText: 'منى أحمد' }).click();
      if (!phone) {
        assert(await page.locator('.cm-info-pane').isVisible()); assert.match(await page.locator('.cm-info-head').innerText(), /بيانات العميل/);
        assert.equal(await page.locator('.cm-info-pane .cm-keys').count(), 0, 'shortcuts moved to the ⌨ popover');
        assert.match(await page.locator('.cm-info-pane .cm-act').first().innerText(), /فتح في ميتا/);
        await page.locator('[data-cm-info-close]').click(); assert.equal(await page.locator('.cm-info-pane').count(), 0, '✕ closes details');
        await page.locator('.cm-chat-head [data-cm-info]').click(); assert(await page.locator('.cm-info-pane').isVisible(), 'ⓘ reopens details');
      } else {
        await page.locator('.cm-chat-head [data-cm-info]').click(); assert(await page.locator('.cm-info-pane').isVisible(), 'sheet opens');
        await page.locator('.cm-sheet-close').click(); assert.equal(await page.locator('.cm-info-pane').isVisible(), false, 'sheet ✕ closes');
        // Phone chat: the header card steps aside; back arrow at the far right of the chat header returns to the list.
        assert(await page.locator('.cm-top').isHidden(), 'phone chat is its own screen');
        const head = await page.locator('.cm-chat-head').boundingBox(), cb = await page.locator('[data-cm-back]').boundingBox();
        assert((head.x + head.width) - (cb.x + cb.width) < 48, 'chat back arrow far right');
        await page.locator('[data-cm-back]').click(); assert(await page.locator('.cm-list-pane').isVisible());
      }
      await noOverflow(page, tag);
      // Filters + search.
      await page.locator('[data-cm-status="all"]').click(); assert.equal(await page.locator('.cm-conv').count(), 4);
      await page.locator('[data-cm-status="replied"]').click(); assert.equal(await page.locator('.cm-conv').count(), 1);
      await page.locator('[data-cm-status="ignored"]').click(); assert.equal(await page.locator('.cm-conv').count(), 0);
      await page.locator('[data-cm-status="pending"]').click();
      // «فلترة» sheet: platform / page / category / post (type-to-search, rule 12); choices apply at once and show as chips with ✕.
      const sheet = async () => { await page.locator('[data-cm-filter-open]').click(); await page.waitForSelector('.cm-fsheet'); };
      await sheet();
      assert(await page.locator('.cm-fsheet [data-cm-filter-close].cm-ibtn').isVisible(), 'filter sheet has ✕');
      await page.locator('.cm-fsheet [data-cm-plat="instagram"]').click(); assert.equal(await page.locator('.cm-conv').count(), 1);
      await page.locator('.cm-fsheet [data-cm-plat="facebook"]').click(); assert.equal(await page.locator('.cm-conv').count(), 2);
      assert.match(await page.locator('.cm-fsheet .cm-fbtn.primary').innerText(), /عرض 2 تعليق/);
      await page.locator('.cm-fsheet .cm-fbtn.primary').click(); assert.equal(await page.locator('.cm-fsheet').count(), 0, '«عرض N» closes the sheet');
      assert.match(await page.locator('[data-cm-clear="platform"]').innerText(), /فيسبوك/); assert.match(await page.locator('[data-cm-filter-open]').innerText(), /فلترة\s*1/);
      await page.locator('[data-cm-clear="platform"]').click(); assert.equal(await page.locator('.cm-conv').count(), 3); assert.equal(await page.locator('[data-cm-clear]').count(), 0);
      await sheet(); await page.locator('.cm-fsheet [data-cm-brand="dr_dina"]').click(); assert.equal(await page.locator('.cm-conv').count(), 1);
      await page.locator('.cm-fsheet [data-cm-brand=""]').click(); assert.equal(await page.locator('.cm-conv').count(), 3);
      await page.locator('.cm-fsheet [data-cm-cat="complaint"]').click(); assert.equal(await page.locator('.cm-conv').count(), 1);
      await page.locator('.cm-fsheet [data-cm-filter-reset]').click(); assert.equal(await page.locator('.cm-conv').count(), 3, '«إلغاء الفلترة» clears');
      // Post picker: type «الاسنان» (no hamza) → only «عيادة الأسنان» stays; pick it.
      await page.locator('[data-cm-post-q]').pressSequentially('الاسنان');
      assert.equal(await page.locator('[data-cm-post]:visible').count(), 1, 'typing narrows the post list');
      await page.locator('[data-cm-post-q]').fill(''); await page.locator('[data-cm-post-q]').pressSequentially('مش موجود');
      assert(await page.locator('.cm-pick-none').isVisible(), 'no-match line');
      await page.locator('[data-cm-post-q]').fill(''); await page.locator('[data-cm-post-q]').pressSequentially('الأسنان');
      await page.locator('[data-cm-post="p2"]').click(); assert.equal(await page.locator('.cm-conv').count(), 2);
      await page.locator('.cm-fsheet .cm-ibtn[data-cm-filter-close]').click(); assert.equal(await page.locator('.cm-fsheet').count(), 0, '✕ closes the sheet');
      assert.match(await page.locator('[data-cm-clear="post"]').innerText(), /عيادة الأسنان/);
      await sheet(); await page.locator('.cm-scrim[data-cm-filter-close]').click({ position: { x: 5, y: 5 } }); assert.equal(await page.locator('.cm-fsheet').count(), 0, 'scrim closes the sheet');
      await sheet(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.cm-fsheet').count(), 0, 'Esc closes the sheet');
      await page.locator('[data-cm-clear="post"]').click(); assert.equal(await page.locator('.cm-conv').count(), 3);
      await page.locator('[data-cm-q]').pressSequentially('شكوى'); assert.equal(await page.locator('.cm-conv').count(), 1); await page.locator('[data-cm-q]').fill('');
      // Keyboard: / focuses search; J/K move; R focuses the reply; S suggests again; Ctrl+Enter publishes; E ignores; Esc leaves the field.
      await page.evaluate(() => document.activeElement && document.activeElement.blur());
      await page.keyboard.press('/'); assert(await page.evaluate(() => document.activeElement.matches('[data-cm-q]')), '/ focuses search');
      await page.keyboard.press('Escape'); assert(!(await page.evaluate(() => document.activeElement.matches('[data-cm-q]'))), 'Esc leaves the field');
      const openName = () => page.locator('.cm-conv.on b').first().innerText();
      await page.locator('.cm-conv').first().click();
      const first = await openName();
      await page.keyboard.press('j'); const second = await openName(); assert.notEqual(second, first, 'J opens the next one');
      await page.keyboard.press('k'); assert.equal(await openName(), first, 'K goes back');
      // Arabic layout: the same physical key (KeyJ types «ت»).
      await page.evaluate(() => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ت', code: 'KeyJ', bubbles: true })));
      assert.equal(await openName(), second, 'J works on an Arabic keyboard');
      await page.keyboard.press('k');
      await page.keyboard.press('r'); assert(await page.evaluate(() => document.activeElement.matches('.cm-chat-pane .cm-input')), 'R focuses the reply');
      await page.keyboard.press('Escape');
      const n0 = (await calls(page)).length;
      await page.keyboard.press('s'); await page.waitForFunction(n => apiCalls.length === n + 1, n0);
      assert.match((await calls(page))[n0], /^function:meta-comments:\{"body":\{"action":"suggest","id":"c\d"\}\}$/);
      await page.locator('.cm-chat-pane .cm-input').fill('رد بالكيبورد');
      await page.locator('.cm-chat-pane .cm-input').press('Control+Enter'); await page.waitForFunction(n => apiCalls.length === n + 3, n0);
      assert.match((await calls(page))[n0 + 1], /^rpc:social_comment_approve:\{"p_id":"c\d","p_reply":"رد بالكيبورد"\}$/);
      await page.waitForSelector('.cm-inbox');
      if (phone && !(await page.locator('.cm-chat-pane').isVisible())) await page.locator('.cm-conv').first().click();
      await page.evaluate(() => document.activeElement && document.activeElement.blur());
      await page.keyboard.press('e'); await page.waitForFunction(n => apiCalls.length === n + 4, n0);
      assert.match((await calls(page))[n0 + 3], /^rpc:social_comment_ignore:\{"p_id":"c\d"\}$/);
      await page.waitForSelector('.cm-inbox');
      // Back arrow: one step inside the screen first (another section → التعليقات), then the dashboard's previous screen.
      if (phone && await page.locator('[data-cm-back]').isVisible()) await page.locator('[data-cm-back]').click();
      await page.locator('button[data-section="templates"]').click(); await page.waitForSelector('.cm-section-body');
      await page.locator('[data-cm-page-back]').click(); await page.waitForSelector('.cm-inbox');
      assert.equal(await page.locator('button[data-section="inbox"]').getAttribute('aria-selected'), 'true');
      await page.locator('[data-cm-page-back]').click(); assert.equal(await page.evaluate(() => window.navBack), 1, 'then the dashboard back arrow');
      // Messages keep their own composer + Ctrl+Enter sends.
      await page.locator('button[data-section="messages"]').click(); await page.waitForSelector('.cm-conv');
      if (phone) await page.locator('.cm-conv').first().click();
      const n1 = (await calls(page)).length;
      await page.locator('.cm-chat-pane .cm-input').fill('تمام');
      await page.locator('.cm-chat-pane .cm-input').press('Control+Enter'); await page.waitForFunction(n => apiCalls.length === n + 1, n1);
      assert.equal((await calls(page))[n1], 'function:meta-comments:{"body":{"action":"send_message","conversation_id":"live","text":"تمام"}}');
      // Refresh still pulls through the same function.
      await page.waitForSelector('.cm-inbox');
      if (phone && await page.locator('[data-cm-back]').isVisible()) await page.locator('[data-cm-back]').click();
      await page.waitForSelector('#cm-refresh'); const n2 = (await calls(page)).length;
      await page.locator('#cm-refresh').click(); await page.waitForFunction(n => apiCalls.length === n + 1, n2);
      assert.equal((await calls(page))[n2], 'function:meta-comments:{"body":{"action":"sync"}}');
      await page.waitForSelector('.cm-inbox'); await noOverflow(page, tag + ' end');
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
    // Big inbox (calm v2): 20 rows at a time, «عرض 20 كمان», «ظاهر X من Y», day groups with counts, the late pill puts the late ones first.
    for (const width of [1440, 390]) {
      const tag = 'paging@' + width;
      let { page, errors } = await open(browser, width, 'page_manager', 45);
      assert.equal(await page.locator('.cm-conv').count(), 20, '20 rows first ' + tag);
      assert.match(await page.locator('.cm-more small').innerText(), /^ظاهر 20 من 48 · الأحدث الأول$/);
      assert.deepEqual(await page.locator('.cm-grp span:first-child').allInnerTexts(), ['النهارده', 'امبارح', 'أقدم'].slice(0, await page.locator('.cm-grp').count()));
      const today = await page.locator('.cm-grp').first().locator('span').last().innerText();
      assert(+today >= 1, 'group count ' + tag);
      await page.locator('[data-cm-more]').click(); assert.equal(await page.locator('.cm-conv').count(), 40);
      await page.locator('[data-cm-more]').click(); assert.equal(await page.locator('.cm-conv').count(), 48);
      assert.equal(await page.locator('[data-cm-more]').count(), 0, 'no more button at the end');
      assert.match(await page.locator('.cm-more small').innerText(), /^ظاهر 48 من 48/);
      // Search starts the paging again.
      await page.locator('[data-cm-q]').pressSequentially('سؤال'); assert.equal(await page.locator('.cm-conv').count(), 20);
      await page.locator('[data-cm-q]').fill(''); await page.locator('[data-cm-q]').press('Backspace').catch(() => {});
      // Late pill: late comments on top under «متأخرين», pressing again goes back to newest first.
      await page.locator('[data-cm-late]').click();
      assert.equal(await page.locator('[data-cm-late]').getAttribute('aria-pressed'), 'true');
      assert.equal(await page.locator('.cm-grp span:first-child').first().innerText(), 'متأخرين');
      assert.equal(await page.locator('.cm-conv').first().locator('.cm-conv-time.late').count(), 1, 'late first ' + tag);
      await page.locator('[data-cm-late]').click(); assert.notEqual(await page.locator('.cm-grp span:first-child').first().innerText(), 'متأخرين');
      await noOverflow(page, tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
    // 1024: the customer card is a side sheet opened by ⓘ, closed by its ✕ and by the scrim.
    {
      let { page, errors } = await open(browser, 1024, 'super_admin');
      assert(await page.locator('.cm-info-pane').isHidden(), 'no third column at 1024');
      await page.locator('.cm-chat-head [data-cm-info]').click(); assert(await page.locator('.cm-info-pane').isVisible(), 'ⓘ opens the side sheet');
      await page.locator('.cm-sheet-close').click(); assert(await page.locator('.cm-info-pane').isHidden(), '✕ closes the side sheet');
      await page.locator('.cm-chat-head [data-cm-info]').click(); await page.locator('.cm-scrim[data-cm-info]').click({ position: { x: 1000, y: 400 } });
      assert(await page.locator('.cm-info-pane').isHidden(), 'scrim closes the side sheet');
      await noOverflow(page, '1024'); assert.deepEqual(errors, []); await page.close();
    }
    // Templates + alerts tabs: calm cards, same buttons and RPCs.
    {
      let { page } = await open(browser, 1440, 'super_admin');
      await page.evaluate(() => { fixtures.social_comments[1].alert = true; });
      await page.evaluate(() => SSMPDRenderComments.render(document.querySelector('main'))); await page.waitForSelector('.cm-inbox');
      assert.match(await page.locator('[data-section="alerts"] .cm-count.hot').innerText(), /^1$/);
      assert.match(await page.locator('.cm-top .cm-alert.danger').innerText(), /فيه 1 شكوى\/حالة طارئة/);
      await page.locator('button[data-section="templates"]').click(); await page.waitForSelector('.cm-cards .cm-card');
      const n0 = (await calls(page)).length;
      await page.locator('[data-tsave="t1"]').click(); await page.waitForFunction(n => apiCalls.length === n + 1, n0);
      assert.equal((await calls(page))[n0], 'rpc:social_reply_template_set:{"p_id":"t1","p_active":null,"p_reply":"نص"}');
      await page.waitForSelector('.cm-cards'); await page.locator('button[data-section="templates"]').click().catch(() => {});
      await page.waitForSelector('[data-ttoggle="t1"]'); await page.locator('[data-ttoggle="t1"]').click(); await page.waitForFunction(n => apiCalls.length === n + 2, n0);
      assert.equal((await calls(page))[n0 + 1], 'rpc:social_reply_template_set:{"p_id":"t1","p_active":false,"p_reply":null}');
      await page.waitForSelector('.cm-inbox,.cm-cards'); await page.locator('button[data-section="alerts"]').click(); await page.waitForSelector('.cm-alert-card');
      await page.locator('.cm-alert-card [data-resolve]').click(); await page.waitForFunction(n => apiCalls.length === n + 3, n0);
      assert.equal((await calls(page))[n0 + 2], 'rpc:social_alert_resolve:{"p_kind":"comment","p_id":"c2"}');
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS comments calm v2 UI (page_manager + super_admin @1440/390, 1024 sheet, paging): header card — back arrow far right, autopilot pill, «آخر سحب» pill + pull, ⌨ popover ✕/Esc, pill tabs/counts; times read «12:30 ص»; «N متأخرين» pill sorts late first; «فلترة» sheet (platform/page/category/post type-to-search) with chips ✕, «عرض N», ✕, scrim, Esc, «إلغاء الفلترة»; 20 rows + «عرض 20 كمان» + «ظاهر X من Y» + day groups; اقترح رد تاني / اعتمد وانشر / تجاهل with the same RPCs; customer card ✕/ⓘ, 1024 side sheet, phone sheet; phone chat screen + back; keyboard J/K/R/S/E/Ctrl+Enter//; templates save/toggle + alerts «تم التعامل» RPCs; no overflow, no page errors');
})().catch(e => { console.error(e); process.exit(1); });
