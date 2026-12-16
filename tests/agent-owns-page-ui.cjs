// «مين بيرد على الرسايل؟» (mig 20261209100000): real render-comments.js + the page stylesheets, mocked Supabase.
// The button shows for general_manager and super_admin only (page_manager / reception: hidden); it opens a window with ✕ that reads
// social_agent_owns('get'), flips each page in both directions with social_agent_owns('set', {page, agent_owns, note}), shows who changed
// it and when, closes with ✕ / Esc / outside click, and fits a phone.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const CSS = ['styles', 'ui-motion', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert'];
const SHOTS = process.env.AO_SHOTS || '';
async function open(browser, width, role) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://ao.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container" class="view"></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://ao.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(role => {
    window.apiCalls = []; window.setInterval = () => 0; window.confirms = []; window.confirm = m => { confirms.push(m); return window.confirmAnswer !== false; };
    window.alert = x => { window.alerted = x; };
    window.SSMPDToast = { show: m => { window.toasted = m; } };
    const st = { agent_owns: { sono: false, dr_dina: false }, log: [] };
    const view = () => ({ agent_owns: { ...st.agent_owns }, autopilot_messages: true, dashboard_autoreply: { sono: !st.agent_owns.sono, dr_dina: !st.agent_owns.dr_dina }, log: st.log.slice() });
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role, name: 'مدير' } };
    window.SSMPDDb = { client: {
      from: name => { const q = { select() { return q; }, order() { return q; }, limit() { return q; }, eq() { return q; }, in() { return q; }, maybeSingle() { return q; },
        then(ok) { return Promise.resolve({ data: name === 'social_settings' ? { value: { comments: true, messages: true } } : [], error: null }).then(ok); } }; return q; },
      rpc: async (n, p) => {
        apiCalls.push({ name: n, payload: p });
        if (n !== 'social_agent_owns') return { data: true };
        if (window.serverRefuses) return { data: null, error: { message: 'تغيير «مين بيرد على الرسايل» للمدير العام أو السوبر أدمن بس' } };
        if (p.p_action === 'set' && st.agent_owns[p.p.page] !== p.p.agent_owns) { st.agent_owns[p.p.page] = p.p.agent_owns; st.log.unshift({ page: p.p.page, agent_owns: p.p.agent_owns, note: p.p.note || null, by: 'مدير', at: '2026-12-09T10:15:00Z' }); }
        return { data: view() };
      },
      functions: { invoke: async () => ({ data: { ok: true } }) }
    } };
  }, role);
  await page.addScriptTag({ path: 'assets/js/content/render-comments.js' });
  await page.evaluate(() => SSMPDRenderComments.render(document.querySelector('main')));
  await page.waitForSelector('.cm-bar h2');
  return { page, errors };
}
const rpcs = page => page.evaluate(() => apiCalls.filter(c => c.name === 'social_agent_owns').map(c => c.payload));
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const role of ['page_manager', 'reception', 'approver']) {
      const { page, errors } = await open(browser, 1440, role);
      assert.equal(await page.locator('[data-cm-agent-owns]').count(), 0, role + ': button hidden (the server refuses it)');
      assert.deepEqual(errors, []); await page.close();
    }
    for (const role of ['general_manager', 'super_admin']) for (const width of [1440, 390]) {
      const tag = role + '@' + width;
      const { page, errors } = await open(browser, width, role);
      const btn = page.locator('[data-cm-agent-owns]');
      assert(await btn.isVisible(), tag + ': button visible'); assert.equal((await btn.innerText()).trim(), 'مين بيرد على الرسايل؟');
      await btn.click();
      const dlg = page.locator('.cm-ao [role=dialog]');
      await dlg.locator('.cm-ao-row').first().waitFor();
      assert.deepEqual(await rpcs(page), [{ p_action: 'get', p: {} }]);
      assert.match(await dlg.innerText(), /الداشبورد[\s\S]*وكيل الواتساب/); assert.match(await dlg.innerText(), /لسه محدش غيّر حاجة/);
      const x = dlg.locator('[data-ao-close]'); assert(await x.isVisible(), tag + ': ✕ visible'); assert.equal(await x.getAttribute('aria-label'), 'إغلاق');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), tag + ': no overflow');
      const box = await dlg.boundingBox(); assert(box.x >= 0 && box.x + box.width <= width + 1, tag + ': window fits');
      // pressing the already-active side does nothing
      await dlg.locator('[data-ao-set=sono][data-ao-val="0"]').click(); assert.equal((await rpcs(page)).length, 1);
      // cancel at the confirm → nothing sent
      await page.evaluate(() => { window.confirmAnswer = false; });
      await dlg.locator('[data-ao-set=sono][data-ao-val="1"]').click(); assert.equal((await rpcs(page)).length, 1, 'cancelled → no RPC');
      await page.evaluate(() => { window.confirmAnswer = true; });
      // direction 1: Sono → agent, with a note
      await dlg.locator('#cm-ao-note').fill('  الوكيل جاهز ');
      await dlg.locator('[data-ao-set=sono][data-ao-val="1"]').click();
      await page.waitForFunction(() => document.querySelector('[data-ao-set=sono][data-ao-val="1"]')?.getAttribute('aria-pressed') === 'true');
      assert.deepEqual((await rpcs(page))[1], { p_action: 'set', p: { page: 'sono', agent_owns: true, note: 'الوكيل جاهز' } });
      assert.match(await page.evaluate(() => confirms[confirms.length - 1]), /وكيل الواتساب هو اللي هيرد/);
      assert.match(await dlg.locator('[data-ao-page=sono] [data-ao-now]').innerText(), /وكيل الواتساب هو اللي بيرد/);
      assert.match(await dlg.locator('[data-ao-log]').innerText(), /مدير خلّى صفحة سونو على وكيل الواتساب[\s\S]*الوكيل جاهز/);
      assert.match(await page.evaluate(() => window.toasted), /اتحفظ/);
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `agent-owns-${role}-${width}.png`) });
      // direction 2: Sono back → dashboard
      await dlg.locator('[data-ao-set=sono][data-ao-val="0"]').click();
      await page.waitForFunction(() => document.querySelector('[data-ao-set=sono][data-ao-val="0"]')?.getAttribute('aria-pressed') === 'true');
      assert.deepEqual((await rpcs(page))[2], { p_action: 'set', p: { page: 'sono', agent_owns: false, note: '' } });
      assert.match(await dlg.locator('[data-ao-page=sono] [data-ao-now]').innerText(), /الداشبورد هو اللي بيرد تلقائي/);
      // Dr Dina independently
      await dlg.locator('[data-ao-set=dr_dina][data-ao-val="1"]').click();
      await page.waitForFunction(() => document.querySelector('[data-ao-set=dr_dina][data-ao-val="1"]')?.getAttribute('aria-pressed') === 'true');
      assert.equal(await dlg.locator('[data-ao-set=sono][data-ao-val="0"]').getAttribute('aria-pressed'), 'true');
      assert.equal(await dlg.locator('.cm-ao-log li').count(), 3);
      // server refusal surfaces and the buttons come back
      await page.evaluate(() => { window.serverRefuses = true; });
      await dlg.locator('[data-ao-set=dr_dina][data-ao-val="0"]').click();
      await page.waitForFunction(() => window.alerted);
      assert.match(await page.evaluate(() => window.alerted), /للمدير العام أو السوبر أدمن بس/);
      assert.equal(await dlg.locator('[data-ao-set=dr_dina][data-ao-val="0"]').isDisabled(), false);
      await page.evaluate(() => { window.serverRefuses = false; });
      // close: ✕, then Esc, then outside click
      await x.click(); assert.equal(await page.locator('.cm-ao').count(), 0, '✕ closes');
      await btn.click(); await page.locator('.cm-ao .cm-ao-row').first().waitFor(); await page.keyboard.press('Escape'); assert.equal(await page.locator('.cm-ao').count(), 0, 'Esc closes');
      await btn.click(); await page.locator('.cm-ao .cm-ao-row').first().waitFor(); await page.mouse.click(5, 5); assert.equal(await page.locator('.cm-ao').count(), 0, 'outside click closes');
      assert.deepEqual(errors, [], tag + ' page errors');
      await page.close();
    }
    console.log('PASS agent owns UI: GM/SA only (page_manager/reception/approver hidden), get on open, both directions per page with note + confirm, log who/when, refusal shown, ✕/Esc/outside close, 1440 + 390.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
