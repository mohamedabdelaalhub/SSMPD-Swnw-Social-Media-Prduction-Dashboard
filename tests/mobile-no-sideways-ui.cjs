// ci:fast
// Phones never scroll sideways (main chat 7 + owner report 2026-12-08 «كل ما افتح شاشة الاقيها بقت كده»): the real app
// (every stylesheet + script of index.html in order, smoke fixture, no live API) at 360 and 390 as super_admin and
// reception. In each tab a 640px-wide block is dropped into the view; the page must stay exactly the screen width, the
// header must stay at 0..vw and the section title must stay fully on screen. Sticky elements keep working (no scroll
// container on html/body). Desktop 1280 keeps its normal overflow (the rule is phones-only).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..'), html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
const smoke = fs.readFileSync(path.join(ROOT, 'test/smoke.js'), 'utf8');
const mocks = smoke.slice(smoke.indexOf('const now ='), smoke.indexOf('// ---------- jsdom ----------'));
const scripts = [...html.matchAll(/<script[^>]+src="([^"]+)"/g)].map(m => m[1].split('?')[0]).filter(f => !f.startsWith('http'));
const styles = [...html.matchAll(/<link[^>]+href="([^"]+\.css)[^"]*"/g)].map(m => m[1].split('?')[0]);
if (!styles.includes('assets/css/mobile-no-sideways.css')) styles.push('assets/css/mobile-no-sideways.css'); // index.html is generated after merge
const TABS = { super_admin: ['home', 'reception_services', 'booking_cash', 'accounting', 'leads', 'patients', 'production', 'system_guides'], reception: ['home', 'reception_services', 'booking_cash', 'leads'] };
async function boot(browser, role, width) {
  const page = await browser.newPage({ viewport: { width, height: 844 }, isMobile: width < 900, hasTouch: width < 900 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url()), f = path.resolve(ROOT, '.' + decodeURIComponent(u.pathname));
    if (u.hostname === 'nos.test' && f.startsWith(ROOT + path.sep) && fs.existsSync(f) && fs.statSync(f).isFile()) return r.fulfill({ path: f });
    return r.fulfill({ contentType: 'application/json', body: '{}' });
  });
  await page.goto('https://nos.test/');
  await page.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>');
  await page.addScriptTag({ content: mocks + `;ME.role=${JSON.stringify(role)};window.supabase={createClient:()=>fakeClient};localStorage.setItem('ssmpd_usage_notice_v1_'+ME.id,'t');` });
  for (const f of styles) await page.addStyleTag({ url: 'https://nos.test/' + f });
  for (const f of scripts) await page.addScriptTag({ url: 'https://nos.test/' + f });
  await page.evaluate(() => document.dispatchEvent(new Event('DOMContentLoaded', { bubbles: true })));
  await page.waitForSelector('#view-container .section, #view-container > *', { timeout: 20000 });
  await page.waitForTimeout(500);
  return { page, errors };
}
const measure = page => page.evaluate(() => {
  const tb = document.querySelector('.topbar').getBoundingClientRect(), t = document.querySelector('#brand-section-name');
  const tr = t.getBoundingClientRect();
  return { sw: document.documentElement.scrollWidth, vw: innerWidth, vvw: visualViewport.width, sx: scrollX, tb: [tb.left, tb.right], title: [tr.left, tr.right] };
});
const wide = page => page.evaluate(() => { const d = document.createElement('div'); d.className = 'nos-wide'; d.style.cssText = 'width:640px;height:30px;background:#eee'; document.getElementById('view-container').prepend(d); });
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const role of ['super_admin', 'reception']) for (const width of [360, 390]) {
      const { page, errors } = await boot(browser, role, width);
      for (const tab of TABS[role]) {
        const can = await page.evaluate(t => SSMPDRoles.canSeeTab(SSMPDAuth.currentAdmin, t) && (SSMPDGotoTab(t), true), tab);
        if (!can) continue;
        await page.waitForTimeout(500);
        await wide(page); await page.waitForTimeout(120);
        await page.evaluate(() => window.scrollTo(400, 0));
        const m = await measure(page), tag = `${role}/${width}/${tab}`;
        assert.equal(m.sw, width, tag + ' page width stays the screen width (scrollWidth ' + m.sw + ')');
        assert.equal(m.vw, width, tag + ' layout viewport not widened');
        assert.equal(m.sx, 0, tag + ' no sideways scroll');
        assert(m.tb[0] >= -0.5 && m.tb[1] <= width + 0.5, tag + ' header on screen ' + m.tb);
        assert(m.title[0] >= -0.5 && m.title[1] <= width + 0.5, tag + ' title on screen ' + m.title);
      }
      // sticky still sticks: a sticky probe inside the view stays at top:0 after scrolling down
      const stuck = await page.evaluate(async () => {
        const v = document.getElementById('view-container'), s = document.createElement('div'), pad = document.createElement('div');
        s.style.cssText = 'position:sticky;top:0;height:10px'; pad.style.height = '3000px'; v.prepend(pad); v.prepend(s);
        window.scrollTo(0, s.getBoundingClientRect().top + scrollY + 800); await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
        return Math.round(s.getBoundingClientRect().top);
      });
      assert.equal(stuck, 0, `${role}/${width} position:sticky still works`);
      assert.deepEqual(errors.filter(e => /mobile-no-sideways/.test(e)), []);
      await page.close();
    }
    // desktop: rule is phones-only — the document still reports its real overflow
    const { page } = await boot(browser, 'super_admin', 1280);
    await page.evaluate(() => { const d = document.createElement('div'); d.style.cssText = 'width:1600px;height:10px'; document.getElementById('view-container').prepend(d); });
    assert.notEqual(await page.evaluate(() => getComputedStyle(document.documentElement).overflowX), 'clip', 'desktop html overflow untouched');
    await page.close();
    console.log('mobile-no-sideways-ui: OK');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
