// ci:fast
// «بيحمل» (owner 2026-12-16, speed checklist items 1 + 22): assets/index/_page.html shows a skeleton in the brand look the moment the
// page paints, instead of a white page while the dashboard's files download (first paint 18 s → about 3 s on a slow phone, see
// docs/perf). The page is built from the template here (scripts/build-index.mjs), so the test covers the PR before index.html is
// regenerated. Checks, at 390 and 1280:
//   1. while the files load: the logo + «جاري التحميل…», the message box hidden, digits 0-9, inside the screen;
//   2. a dashboard file fails: «التحميل وقف» + a plain message + «إعادة المحاولة» (reloads the page);
//   3. still loading after 45 s: the «بياخد وقت أطول» message + «إعادة المحاولة»;
//   4. the real app starts (smoke-test fixture): the skeleton is gone, replaced by the dashboard.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs');
const ROOT = path.resolve(__dirname, '..');
(async () => {
  const B = await import(path.join(ROOT, 'scripts/build-index.mjs'));
  const html = B.build(B.sources(), B.tokensOf(fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8')));
  assert(html.includes('data-boot'), 'the built page has the skeleton');
  const smoke = fs.readFileSync(path.join(ROOT, 'test/smoke.js'), 'utf8');
  const mocks = smoke.slice(smoke.indexOf('const now ='), smoke.indexOf('// ---------- jsdom ----------'));
  const browser = await chromium.launch();
  async function open(width, mode) {
    const page = await browser.newPage({ viewport: { width, height: width < 500 ? 844 : 900 } }), errors = [];
    page.on('pageerror', e => errors.push(e.message));
    // slow: freeze the page clock before it loads. clock.install() alone lets fake time keep flowing with real time, so on a busy CI
    // runner the seconds spent loading + fastForward(44000) could pass 45 s and show the message early (flaked on #1517 and #1526).
    // Paused, the only time that passes is what the test fast-forwards.
    if (mode === 'slow') { const t0 = Date.UTC(2026, 11, 16, 9, 0, 0); await page.clock.install({ time: t0 }); await page.clock.pauseAt(t0 + 1000); }
    let reloads = 0; page.on('request', r => { if (r.isNavigationRequest()) reloads++; });
    await page.route('**/*', r => {
      const u = new URL(r.request().url());
      if (u.hostname === 'boot.test' && (u.pathname === '/' || u.pathname === '/index.html')) return r.fulfill({ contentType: 'text/html', body: html });
      if (/jsdelivr/.test(u.hostname)) return mode === 'app' ? r.fulfill({ contentType: 'application/javascript', body: ';(function(){' + mocks + ';window.supabase={createClient:function(){return fakeClient}};})();' }) : r.fulfill({ contentType: 'application/javascript', body: '' });
      if (/cdnjs/.test(u.hostname)) return r.fulfill({ contentType: 'application/javascript', body: '' });
      if (u.pathname.endsWith('/latin-digits.js') && mode !== 'app') return mode === 'failed' ? r.abort() : undefined; // first body script: hang = still loading
      const f = path.join(ROOT, decodeURIComponent(u.pathname));
      if (u.hostname === 'boot.test' && f.startsWith(ROOT) && fs.existsSync(f) && fs.statSync(f).isFile()) return r.fulfill({ path: f });
      return r.fulfill({ contentType: 'application/json', body: '{}' });
    });
    // app: the real dashboard can start and remove the skeleton before a wait for it even looks (then it waited 60 s for something
    // already gone). So the page itself notes that the skeleton was there, and the test waits for that note.
    if (mode === 'app') await page.addInitScript(() => {
      try { localStorage.setItem('ssmpd_usage_notice_v1_admin-1', 'test'); } catch (_) {}
      new MutationObserver((_, o) => { if (document.querySelector('[data-boot]')) { window.__bootSeen = true; o.disconnect(); } }).observe(document, { childList: true, subtree: true });
    });
    page.goto('https://boot.test/', { timeout: 120000 }).catch(() => {});
    if (mode === 'app') await page.waitForFunction(() => window.__bootSeen === true, null, { timeout: 60000 });
    else await page.waitForSelector('[data-boot]', { timeout: 60000 });
    return { page, errors, reloads: () => reloads };
  }
  try {
    for (const width of [390, 1280]) {
      // 1. loading
      let { page } = await open(width, 'loading');
      assert.equal((await page.textContent('[data-boot-text]')).trim(), 'جاري التحميل…');
      assert(await page.isVisible('.boot-logo'), 'logo shown');
      assert(!/تقيل|أسرع|بتاخد شوية/.test(await page.textContent('[data-boot]')), 'no heavy-first-load sentence');
      assert(!(await page.isVisible('[data-boot-msg]')), 'no message while it is loading normally');
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no sideways scroll @' + width);
      assert.doesNotMatch(await page.textContent('[data-boot]'), /[٠-٩]/);
      await page.close();
      // 2. a file fails
      const f = await open(width, 'failed'); page = f.page;
      await page.waitForSelector('[data-boot-msg]:not([hidden])');
      assert.equal((await page.textContent('[data-boot-text]')).trim(), 'التحميل وقف');
      assert.match(await page.textContent('[data-boot-msg-text]'), /ما اتحمّلش/);
      const box = await page.locator('[data-boot-retry]').boundingBox(), vh = width < 500 ? 844 : 900;
      assert(box && box.y + box.height <= vh, '«إعادة المحاولة» on screen without scrolling @' + width);
      const before = f.reloads(); await page.click('[data-boot-retry]'); await page.waitForTimeout(400);
      assert(f.reloads() > before, '«إعادة المحاولة» reloads the page');
      await page.close();
      // 3. slow
      const s = await open(width, 'slow'); page = s.page;
      await page.clock.fastForward(44000); assert(!(await page.isVisible('[data-boot-msg]')), 'nothing before 45 s');
      await page.clock.fastForward(2000); await page.waitForSelector('[data-boot-msg]:not([hidden])');
      assert.match(await page.textContent('[data-boot-msg-text]'), /بياخد وقت أطول من العادي/);
      assert(await page.isVisible('[data-boot-retry]'));
      await page.close();
    }
    // 4. the real app replaces it
    const a = await open(390, 'app');
    await a.page.waitForFunction(() => !document.querySelector('[data-boot]') && document.getElementById('app-root').children.length > 0, null, { timeout: 120000 });
    assert(!(await a.page.$('[data-boot-msg]')), 'no loading message left once the dashboard is up');
    await a.page.close();
  } finally { await browser.close(); }
  console.log('PASS boot skeleton (390 + 1280): shows at once while files load, plain message + «إعادة المحاولة» when a file fails or after 45 s, replaced by the dashboard when it starts.');
})().catch(e => { console.error(e); process.exit(1); });
