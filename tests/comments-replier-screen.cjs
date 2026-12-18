// ci:fast
// «الرد على التعليقات والرسائل فقط» (comments_replier): the REAL render-comments.js (+ stylesheets) in Chromium with mocked Supabase, as the key-holder.
// - the screen opens (list, sections), the reply controls work and call the same RPC / edge actions as for the four original roles (send_message through meta-comments);
// - the controls the server refuses for this key are NOT shown: «مين بيرد على الرسايل؟», «إضافة للردود المعتمدة» (comment and card), and the library entries are read-only (no save / switch);
// - control: a page manager still sees «إضافة للردود المعتمدة» and the library actions; the conversation view has the back arrow (rule 10) and fits a phone (390).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert'];
const now = new Date().toISOString();
async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://cr.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname); if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://cr.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(({ role, now }) => {
    window.calls = []; window.setInterval = () => 0; window.alert = x => { window.alerted = x; }; window.confirm = () => true; window.SSMPDToast = { show: m => { window.toasted = m; } };
    const rows = {
      social_comments: [{ id: 'fb:c1', platform: 'facebook', platform_comment_id: 'c1', brand: 'dr_dina', post_ref: 'p1', author_name: 'عميل تجريبي', message: 'السعر كام', commented_at: now, status: 'replied', final_reply: 'رد جاهز', author_is_page: false, sensitive: false, alert: false, auto_template_id: null, replied_at: now },
        { id: 'fb:c2', platform: 'facebook', platform_comment_id: 'c2', brand: 'dr_dina', post_ref: 'p1', author_name: 'عميل تجريبي', message: 'ممكن تفاصيل', commented_at: now, status: 'new', author_is_page: false, sensitive: false, alert: false }],
      social_messages: [{ id: 'facebook:m1', platform: 'facebook', brand: 'dr_dina', conversation_id: 't1', message: 'عايز أحجز', sent_at: now, status: 'new', is_page: false, sender_name: 'عميل تجريبي', alert: false }],
      social_reply_templates: [{ id: 'tp1', brand: 'dr_dina', reply_text: 'رد قديم', examples: ['س'], active: true, uses_count: 2, created_at: now }],
      content_items: [], admins: [{ id: 'A1', name: 'مستخدم' }] };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role, roles: [role], name: 'مستخدم' } };
    window.SSMPDDb = { client: {
      from: name => { const q = { select() { return q; }, order() { return q; }, limit() { return q; }, eq() { return q; }, in() { return q; }, is() { return q; }, gte() { return q; }, maybeSingle() { q.one = true; return q; },
        then(ok) { const d = name === 'social_settings' ? { value: { comments: true, messages: true } } : (rows[name] || []); return Promise.resolve({ data: q.one && Array.isArray(d) ? d[0] || null : d, error: null }).then(ok); } }; return q; },
      rpc: async (n, p) => { calls.push({ kind: 'rpc', name: n, payload: p }); return { data: true, error: null }; },
      functions: { invoke: async (n, o) => { calls.push({ kind: 'fn', name: n, body: o && o.body }); return { data: { ok: true }, error: null }; } }
    } };
  }, { role, now });
  await page.addScriptTag({ path: 'assets/js/roles.js' }); await page.addScriptTag({ path: 'assets/js/content/render-comments.js' });
  await page.evaluate(() => SSMPDRenderComments.render(document.querySelector('main')));
  await page.waitForSelector('.cm-bar h2'); return { page, errors };
}
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const width of [1440, 390]) {
      const tag = 'comments_replier@' + width, { page, errors } = await open(browser, width, 'comments_replier');
      assert.equal(await page.locator('[data-cm-agent-owns]').count(), 0, tag + ': «مين بيرد على الرسايل؟» hidden (server: GM / super admin only)');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), tag + ': no overflow');
      // comments section: the replied comment offers NO «إضافة للردود المعتمدة»
      await page.locator('[data-section="inbox"]').first().evaluate(el => el.click());
      await page.locator('[data-open-conv]').first().click(); await page.waitForTimeout(80);
      assert.equal(await page.locator('[data-template]').count(), 0, tag + ': no «إضافة للردود المعتمدة»');
      // the library is read-only
      await page.locator('[data-section="templates"]').first().evaluate(el => el.click());
      assert.equal(await page.locator('.cm-card[data-tid]').count(), 1, tag + ': the library is visible');
      assert.equal(await page.locator('[data-tsave], [data-ttoggle]').count(), 0, tag + ': library entries have no save / switch');
      assert.equal(await page.locator('.cm-card[data-tid] textarea[readonly]').count(), 1, tag + ': library text is read-only');
      // messages: open the conversation, back arrow on the phone (rule 10), send a reply through the same edge action the four original roles use
      await page.locator('[data-section="messages"]').first().evaluate(el => el.click());
      await page.locator('[data-open-conv]').first().click();
      if (width <= 700) { const back = page.locator('[data-cm-back]'); assert(await back.first().isVisible(), tag + ': back arrow visible in the conversation'); }
      await page.locator('.cm-chat-pane .cm-input').fill('رد تجريبي'); await page.locator('[data-msend]').first().click(); await page.waitForTimeout(150);
      const fn = await page.evaluate(() => calls.filter(c => c.kind === 'fn'));
      assert.ok(fn.some(c => c.name === 'meta-comments' && c.body && c.body.action === 'send_message' && c.body.text === 'رد تجريبي'), tag + ': send_message via meta-comments');
      assert.deepEqual(errors, [], tag + ': no page errors'); await page.close();
    }
    // control: page manager keeps the library actions
    const { page, errors } = await open(browser, 1440, 'page_manager');
    await page.locator('[data-section="templates"]').first().evaluate(el => el.click());
    assert.ok(await page.locator('[data-tsave]').count() > 0 && await page.locator('[data-ttoggle]').count() > 0, 'page manager: library actions shown');
    assert.deepEqual(errors, []); await page.close();
    console.log('PASS comments-replier screen: key-holder gets the reply screen without «مين بيرد على الرسايل؟», without «إضافة للردود المعتمدة» and with a read-only library; page manager keeps the library actions; no overflow at 1440 / 390');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
