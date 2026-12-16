// ci:fast
// «التعليقات» + the WhatsApp agent handover (social_settings 'agent_messages', 2026-12-07; read from 'agent_owns' since 20261209100000): display only.
//  - default (both pages false or no row) → no agent pill, tooltip unchanged;
//  - dr_dina handed over → a pill «رسايل دينا: الوكيل بيرد» and the tooltip lists both pages;
//  - «💬 كلّمنا في الرسايل» under a comment fills the reply box with the ready line (nothing is sent until «اعتمد وانشر»),
//    and «اعتمد وانشر» then sends exactly that text through the same approve RPC;
//  - the templates tab shows the ready line as a manual-use card (not added to the auto-matching library).
// Real render-comments.js + the page stylesheets, mocked Supabase, page_manager and super_admin at 1440 and 390.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert'];
// SHOTS=1 → real-screen screenshots (super_admin, dsf 2) in docs/ui-references/mockups/comments-agent-*.png
const SHOTS = !!process.env.SHOTS, shot = (pg, role, name, width) => SHOTS && role === 'super_admin' ? pg.screenshot({ path: 'docs/ui-references/mockups/comments-agent-' + name + '-' + (width > 800 ? 'desktop' : 'mobile') + '.png' }) : null;
const LINE = 'أهلاً بحضرتك 🌷 كلّمنا في الرسايل وهنحجزلك على طول';

async function open(browser, width, role, agent) {
  const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://cag.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://cag.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(([role, agent]) => {
    window.apiCalls = []; window.setInterval = () => 0; window.confirm = () => true; window.alert = x => { throw Error(x); };
    const ago = m => new Date(Date.now() - m * 60000).toISOString();
    const settings = { autopilot: { comments: true, messages: true }, comments_last_run: { started_at: ago(2) }, agent_owns: agent };
    const fx = {
      social_comments: [{ id: 'c1', brand: 'dr_dina', platform: 'facebook', status: 'new', author_name: 'منى أحمد', message: 'السعر كام؟', commented_at: ago(30), author_is_page: false, sensitive: false, category: 'general', content_id: 'p1' }],
      social_reply_templates: [], content_items: [{ id: 'p1', title: 'عرض' }], social_messages: [], admins: [{ id: 'A1', name: 'منى' }]
    };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDBackNav = { back: () => true };
    window.SSMPDDb = { client: {
      from: name => { let key = null; const q = { select() { return q; }, order() { return q; }, limit() { return q; }, eq(c, v) { if (c === 'key') key = v; return q; }, in() { return q; }, is() { return q; }, gte() { return q; }, lte() { return q; }, maybeSingle() { return q; },
        then(res) { return Promise.resolve(name === 'social_settings' ? { data: settings[key] === undefined ? null : { value: settings[key] } } : { data: fx[name] || [] }).then(res); } }; return q; },
      rpc: async (n, p) => { if (/^social_conversation_lead/.test(n)) return { data: { lead: null } }; apiCalls.push({ kind: 'rpc', name: n, payload: p }); return { data: true }; },
      functions: { invoke: async (n, p) => { apiCalls.push({ kind: 'function', name: n, payload: p }); return { data: { ok: true } }; } }
    } };
  }, [role, agent]);
  await page.addScriptTag({ path: 'assets/js/content/render-comments.js' });
  await page.evaluate(() => SSMPDRenderComments.render(document.querySelector('main')));
  await page.waitForSelector('.cm-inbox');
  return { page, errors };
}

(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'super_admin']) for (const width of [1440, 390]) {
      // default: nothing handed over → no agent pill, the old tooltip
      for (const agent of [undefined, { sono: false, dr_dina: false }]) {
        const { page, errors } = await open(browser, width, role, agent);
        assert.equal(await page.locator('[data-cm-agent]').count(), 0, 'no agent pill by default');
        assert.equal(await page.locator('.cm-autopilot').first().getAttribute('title'), 'الرد التلقائي شغال على: التعليقات والرسايل.');
        assert.deepEqual(errors, []); await page.close();
      }
      const { page, errors } = await open(browser, width, role, { sono: false, dr_dina: true });
      assert.equal(await page.locator('[data-cm-agent]').innerText(), 'رسايل دينا: الوكيل بيرد');
      await shot(page, role, 'header', width);
      assert.equal(await page.locator('[data-cm-agent]').getAttribute('title'), 'رسايل سونو: الداشبورد بيرد · رسايل دينا: الوكيل بيرد');
      assert.match(await page.locator('.cm-autopilot').first().getAttribute('title'), /رسايل دينا: الوكيل بيرد/);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow');
      // ready line under the comment → fills the box only; «اعتمد وانشر» sends that exact text through the same RPC
      await page.locator('.cm-conv', { hasText: 'منى أحمد' }).click();
      const btn = page.locator('.cm-chat-pane [data-dm-line]');
      assert.equal(await btn.innerText(), '💬 كلّمنا في الرسايل'); assert.equal(await btn.getAttribute('title'), LINE);
      await btn.click();
      assert.equal(await page.locator('.cm-chat-pane .cm-input').inputValue(), LINE);
      await shot(page, role, 'composer', width);
      assert.deepEqual(await page.evaluate(() => apiCalls), [], 'filling the box sends nothing');
      await page.locator('.cm-chat-pane [data-approve]').click();
      await page.waitForFunction(() => apiCalls.length > 0);
      const sent = JSON.stringify(await page.evaluate(() => apiCalls));
      assert(sent.includes(LINE), 'the approve call carries the ready line: ' + sent);
      // templates tab: manual-use card, not in the library
      assert.deepEqual(errors, []); await page.close();
      const t = await open(browser, width, role, { sono: false, dr_dina: true });
      await t.page.locator('[data-section="templates"]').click();
      assert.equal(await t.page.locator('[data-cm-ready] p').innerText(), LINE);
      assert.match(await t.page.locator('[data-cm-ready]').innerText(), /رد جاهز — استخدام يدوي/);
      await shot(t.page, role, 'templates', width);
      assert.deepEqual(t.errors, []); await t.page.close();
    }
  } finally { await browser.close(); }
  console.log('PASS comments + WhatsApp agent handover (page_manager/super_admin @1440/390): no pill by default, per-page pill + tooltip, «💬 كلّمنا في الرسايل» fills the box and goes out via the same approve call, ready-line card in templates');
})().catch(e => { console.error(e); process.exit(1); });
