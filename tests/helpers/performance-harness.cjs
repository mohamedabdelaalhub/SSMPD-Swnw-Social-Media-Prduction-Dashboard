// Real «أداء البوستات» screen for tests and screenshots: render-performance.js + ops-panels.js + every page stylesheet in index
// order, with demo data and a mocked Supabase client that records every query. No network.
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..');
const CSS = ['styles', 'ui-motion', 'ops-panels', 'select-search', 'dashboard-theme', 'dashboard-glass', 'swnw-calm', 'comments-workspace', 'comments-expert', 'performance-expert'];

async function openPerformance(browser, width, height, opts = {}) {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: opts.dpr || 1, timezoneId: 'Africa/Cairo' }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://pf.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#EEF0F3"><main id="view-container" class="view"></main></body></html>' });
      const f = path.join(ROOT, u.pathname);
      if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://pf.test/');
  for (const f of CSS) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(role => {
    window.calls = [];
    const T = ['عرض جلسات العلاج الطبيعي — 6 بسعر 5', 'إزاي تعرف إن طفلك محتاج تقويم؟', 'افتتاح عيادة الجلدية', 'تبييض الأسنان بالليزر في جلسة واحدة', 'مواعيد عيادة العظام الجديدة', 'برنامج التغذية العلاجية — قبل وبعد', '5 تمارين لآلام الضهر في البيت', 'احجز كشفك أونلاين', 'رأي مريضة بعد جلسات الليزر', 'الفرق بين الحشو العادي والتجميلي'];
    const F = ['video', 'carousel', 'image_post', 'video', 'image_post', 'carousel', 'video', 'link_post', 'image_post', 'carousel'];
    const rows = [];
    for (let i = 0; i < 24; i++) {
      const d = new Date(Date.UTC(2026, 10, 27 - i, [18, 19, 11, 6, 9, 16, 20, 12, 18, 23][i % 10], 30));
      rows.push({ job_id: 'j' + String(i).padStart(2, '0'), content_id: 'c' + i, brand: i % 2 ? 'dr_dina' : 'sono', published_at: d.toISOString(), fb_reach: 800 + ((i * 977) % 7000), fb_clicks: 10, fb_reactions: 40 + i * 7, fb_comments: 5 + i, fb_shares: 3 + i % 5, ig_reach: 300 + ((i * 613) % 3000), ig_likes: 30 + i, ig_comments: 4, ig_saves: (i * 3) % 40, ig_shares: i % 7, item: { title: T[i % 10], content_format: F[i % 10] } });
    }
    window.fixture = rows;
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDBackNav = { back: () => { window.navBack = (window.navBack || 0) + 1; return true; } };
    window.SSMPDWeeklyPlan = { open: () => { window.weeklyOpened = (window.weeklyOpened || 0) + 1; } };
    window.SSMPDDb = {
      contentLearnings: async () => { calls.push('contentLearnings'); return [
        { id: 'L1', brand: 'all', dimension: 'format', value: 'video', verdict: 'do_more', confidence: 'strong', evidence: { posts: 7, ratio: 1.8 } },
        { id: 'L2', brand: 'sono', dimension: 'weekday', value: 4, verdict: 'do_more', confidence: 'weak', evidence: { posts: 4, ratio: 1.4 }, source: 'claude' }]; },
      setLearningActive: async (id, on) => { calls.push('setLearningActive:' + id + ':' + on); return true; },
      client: { from(t) { const q = {}; calls.push('from:' + t); return { select(c, o) { q.c = c; return this; }, order(col) { return this; }, async range(a, b) { calls.push('range:' + a + '-' + b + ':' + q.c); return { data: fixture.slice(a, b + 1), count: fixture.length, error: null }; } }; } }
    };
  }, opts.role || 'page_manager');
  for (const f of ['today/ops-panels', 'hr/render-performance']) await page.addScriptTag({ url: '/assets/js/' + f + '.js' });
  await page.evaluate(() => SSMPDRenderPerformance.render(document.querySelector('main')));
  await page.waitForSelector('.pf-shell .pfc-kpis');
  await page.waitForFunction(() => document.querySelector('[data-pf-weekly-slot] [data-ops-weekly]'));
  return { page, errors };
}
module.exports = { openPerformance };

if (require.main === module) (async () => {
  const { chromium } = require('./helpers/page-playwright.cjs'), out = process.argv[2] || '/tmp/claude-0/qa-pf';
  const b = await chromium.launch();
  for (const [w, h, name] of [[1440, 900, 'desktop'], [390, 844, 'mobile']]) {
    const { page, errors } = await openPerformance(b, w, h, { dpr: 2, role: 'super_admin' });
    await page.screenshot({ path: out + '/real-' + name + '.png', fullPage: true });
    if (errors.length) console.log(errors);
    await page.close();
  }
  await b.close();
})();
