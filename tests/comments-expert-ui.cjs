// Comments inbox redesign (owner 2026-11-29 «طبّق تصميم التعليقات», mockup docs/ui-references/mockups/social-comments-expert.html).
// Real render-comments.js + every page stylesheet in index order, mocked Supabase, as the two real roles that use it
// (page_manager, super_admin) at 1440 and 390. Presses every button the redesign added or moved and every keyboard shortcut,
// and checks that the same RPCs / edge-function calls go out with the same payloads.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('playwright');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'comments-workspace', 'comments-expert'];

async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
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
      // Top bar: title, last pull, refresh, back arrow (far left = the bar's last element in RTL), section tabs with counts, autopilot state.
      assert.equal(await page.locator('.cm-bar h2').innerText(), 'التعليقات');
      if (!phone) assert.match(await page.locator('.cm-sync').innerText(), /^آخر سحب \d{1,2}:\d{2}/, 'last pull time, English digits');
      assert.equal(await page.locator('#cm-refresh').getAttribute('title'), 'اسحب التعليقات الجديدة دلوقتي');
      const bar = await page.locator('.cm-bar').boundingBox(), back = await page.locator('[data-cm-page-back]').boundingBox();
      assert(back.x - bar.x < 48, 'back arrow sits at the far left ' + tag);
      for (const s of ['inbox', 'messages', 'templates', 'alerts']) assert.equal(await page.locator(`button[data-section="${s}"]`).count(), 1);
      assert.match(await page.locator('[data-section="inbox"]').innerText(), /التعليقات\s*3/);
      if (!phone) assert.match(await page.locator('.cm-autopilot').innerText(), /الرد التلقائي شغال على: التعليقات والرسايل/);
      assert.match(await page.locator('.cm-overdue').innerText(), /فيه 2 تعليق مستني رد من أكتر من ساعة — الرد السريع بيفرق مع الناس/);
      // Rows: tags line (category · post), sensitive tag, late time in orange.
      assert.equal(await page.locator('.cm-conv').count(), 3);
      assert.match(await page.locator('.cm-conv', { hasText: 'نور محمد' }).locator('.cm-conv-tags').innerText(), /حساس — راجعه بنفسك/);
      assert.equal(await page.locator('.cm-conv', { hasText: 'منى أحمد' }).locator('.cm-conv-time.late').count(), 1);
      assert.equal(await page.locator('.cm-conv', { hasText: 'عمر سعيد' }).locator('.cm-conv-time.late').count(), 0);
      if (phone) { assert(await page.locator('.cm-chat-pane').isHidden()); await page.locator('.cm-conv', { hasText: 'منى أحمد' }).click(); }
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
        assert.match(await page.locator('.cm-keys').innerText(), /اختصارات الكيبورد[\s\S]*اعتمد وانشر[\s\S]*تجاهل/);
        await page.locator('[data-cm-info-close]').click(); assert.equal(await page.locator('.cm-info-pane').count(), 0, '✕ closes details');
        await page.locator('.cm-chat-head [data-cm-info]').click(); assert(await page.locator('.cm-info-pane').isVisible(), 'ⓘ reopens details');
      } else {
        await page.locator('.cm-chat-head [data-cm-info]').click(); assert(await page.locator('.cm-info-pane').isVisible(), 'sheet opens');
        await page.locator('.cm-sheet-close').click(); assert.equal(await page.locator('.cm-info-pane').isVisible(), false, 'sheet ✕ closes');
        // Phone chat: back arrow at the far left of the chat header returns to the list.
        const head = await page.locator('.cm-chat-head').boundingBox(), cb = await page.locator('[data-cm-back]').boundingBox();
        assert(cb.x - head.x < 48, 'chat back arrow far left');
        await page.locator('[data-cm-back]').click(); assert(await page.locator('.cm-list-pane').isVisible());
      }
      await noOverflow(page, tag);
      // Filters + search.
      await page.locator('[data-cm-status="all"]').click(); assert.equal(await page.locator('.cm-conv').count(), 4);
      await page.locator('[data-cm-status="replied"]').click(); assert.equal(await page.locator('.cm-conv').count(), 1);
      await page.locator('[data-cm-status="ignored"]').click(); assert.equal(await page.locator('.cm-conv').count(), 0);
      await page.locator('[data-cm-status="pending"]').click();
      await page.locator('[data-cm-plat="instagram"]').click(); assert.equal(await page.locator('.cm-conv').count(), 1);
      await page.locator('[data-cm-plat="facebook"]').click(); assert.equal(await page.locator('.cm-conv').count(), 2);
      await page.locator('[data-cm-plat=""]').click();
      await page.locator('#cm-brand').selectOption('dr_dina'); assert.equal(await page.locator('.cm-conv').count(), 1); await page.locator('#cm-brand').selectOption('');
      await page.locator('#cm-category').selectOption('complaint'); assert.equal(await page.locator('.cm-conv').count(), 1); await page.locator('#cm-category').selectOption('');
      await page.locator('#cm-post-ref').selectOption('p2'); assert.equal(await page.locator('.cm-conv').count(), 2); await page.locator('#cm-post-ref').selectOption('');
      await page.locator('[data-cm-q]').pressSequentially('شكوى'); assert.equal(await page.locator('.cm-conv').count(), 1); await page.locator('[data-cm-q]').fill('');
      // Keyboard: / focuses search; J/K move; R focuses the reply; S suggests again; Ctrl+Enter publishes; E ignores; Esc leaves the field.
      await page.locator('.cm-bar h2').click();
      await page.keyboard.press('/'); assert(await page.evaluate(() => document.activeElement.matches('[data-cm-q]')), '/ focuses search');
      await page.keyboard.press('Escape'); assert(!(await page.evaluate(() => document.activeElement.matches('[data-cm-q]'))), 'Esc leaves the field');
      const openName = () => page.locator('.cm-conv.on b').first().innerText();
      if (phone) await page.locator('.cm-conv').first().click();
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
      await page.locator('.cm-bar h2').click();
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
      await page.waitForSelector('#cm-refresh'); const n2 = (await calls(page)).length;
      await page.locator('#cm-refresh').click(); await page.waitForFunction(n => apiCalls.length === n + 1, n2);
      assert.equal((await calls(page))[n2], 'function:meta-comments:{"body":{"action":"sync"}}');
      await page.waitForSelector('.cm-inbox'); await noOverflow(page, tag + ' end');
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS comments expert UI (page_manager + super_admin @1440/390): top bar + back arrow far left (in-screen first, then dashboard), section tabs/counts/autopilot, overdue strip, row tags/late time, prefilled suggestion label, اقترح رد تاني / اعتمد وانشر / تجاهل with the same RPCs, details ✕/ⓘ and phone sheet ✕, phone chat back, status/platform/page/category/post filters + typed search, keyboard / J K (Arabic layout) R S E Esc Ctrl+Enter, messages send, refresh, no overflow, no errors.');
})().catch(e => { console.error(e); process.exit(1); });
