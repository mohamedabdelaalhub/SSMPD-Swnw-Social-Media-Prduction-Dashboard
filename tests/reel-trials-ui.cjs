// «تجارب الريلز» (owner 2026-12-12, sample «عينة تجارب الريلز» approved: «ابنيها زي العينة»).
// Real content-reel-trials.js + its stylesheet on the Calm tokens, mocked SSMPDDb.client.rpc, as every role that opens «النشر»
// (page_manager, approver, general_manager, super_admin) at 1440 and 390. Presses every button: the card «افتح التجارب»,
// ✕ / scrim / Esc, and for general_manager / super_admin the switch: off → «أيوه، شغّلها» / «لأ» / Esc on the confirmation,
// on → off at once. page_manager / approver see the state but no switch (the server sends can_manage = false).
// Also: the server says «not applied yet» → a clear Arabic line, no crash; the card mounts once on the real «النشر» code path
// (render-publish.js mountTikTokDrafts). SHOTS=<dir> saves screenshots.
process.env.FIXED_DAY_NOW = process.env.FIXED_DAY_NOW || '2026-12-20T10:00:00Z'; const fixedDay = require('./helpers/fixed-day.cjs'); // the trials below run 2026-12-19 to 2026-12-31
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('playwright');
const CSS = ['styles', 'dashboard-theme', 'swnw-calm', 'reel-trials'];
const ROLES = ['page_manager', 'approver', 'general_manager', 'super_admin'], MANAGE = ['general_manager', 'super_admin'];

async function open(browser, width, role, mode) {
  const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = []; await fixedDay.pinPage(page);
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url());
    if (u.origin === 'https://rt.test') {
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#EEF0F3"><main id="view-container" class="view"><div class="publish-list">جدول النشر</div></main></body></html>' });
      const f = path.resolve('.' + u.pathname);
      if (f.startsWith(path.resolve('assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f });
    }
    return r.abort();
  });
  await page.goto('https://rt.test/');
  for (const f of CSS) if (fs.existsSync('assets/css/' + f + '.css')) await page.addStyleTag({ url: '/assets/css/' + f + '.css' });
  await page.evaluate(([role, manage, mode]) => {
    window.calls = []; window.toasts = [];
    const today = new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' });
    const ago = (h) => new Date(Date.now() - h * 36e5).toISOString();
    const st = { enabled: false };
    const doc = () => ({
      enabled: st.enabled, start: '2026-12-19', end: '2026-12-31', days: [6, 1, 3], today, can_manage: manage,
      upcoming: [
        { day: '2026-12-19', pages: [{ brand: 'sono', state: 'planned', title: 'ريل ليزر كانديلا — قبل وبعد', scheduled_at: '2026-12-19T19:00:00Z' }, { brand: 'dr_dina', state: 'none' }] },
        { day: '2026-12-21', pages: [{ brand: 'sono', state: 'none' }, { brand: 'dr_dina', state: 'planned', title: 'تمارين الضهر في البيت', scheduled_at: '2026-12-21T16:30:00Z' }] },
        { day: '2026-12-23', pages: [{ brand: 'sono', state: 'none' }, { brand: 'dr_dina', state: 'none' }] }],
      results: [
        { job_id: 'j1', brand: 'sono', title: 'ريل تقويم ولا زراعة', trial_day: today, status: 'live', published_at: ago(20), permalink: 'https://www.instagram.com/reel/a/', views: 812, reach: 700, shares: 9, saves: 4, follows: null, baseline_views: 404, hours_left: 52 },
        { job_id: 'j2', brand: 'dr_dina', title: 'علاج طبيعي للركبة', trial_day: today, status: 'measured', published_at: ago(80), permalink: null, views: 1350, reach: 1100, shares: 12, saves: 9, follows: 7, baseline_views: 336, hours_left: null },
        { job_id: 'j3', brand: 'sono', title: 'ابتسامة هوليود', trial_day: today, status: 'measured', published_at: ago(90), permalink: 'https://www.instagram.com/reel/b/', views: 290, reach: 250, shares: 1, saves: 0, follows: 0, baseline_views: 404, hours_left: null },
        { job_id: 'j4', brand: 'sono', title: 'تنظيف البشرة', trial_day: today, status: 'unsupported', trial_error: 'not eligible', published_at: ago(100), permalink: null, views: 380, reach: 300, shares: 2, saves: 1, follows: null, baseline_views: 404, hours_left: null }],
      tiles: { this_week: 4, measured: 2, beat_normal: 1, avg_trial_views: 820, avg_normal_views: 370, follows: 7 },
      lesson: 'من 2 تجربة اتقاست، 1 جت أعلى من الريل العادي، ومتوسط مشاهدات التجربة 222٪ من العادي.'
    });
    window.SSMPDDb = { client: { rpc: async (name, args) => {
      calls.push(name + (args && 'p_enabled' in args ? ':' + args.p_enabled : ''));
      if (mode === 'missing') return { data: null, error: { code: 'PGRST202', message: 'Could not find the function public.reel_trials_overview without parameters in the schema cache' } };
      if (name === 'set_reel_trials_enabled') { if (!manage) return { data: null, error: { code: '42501', message: 'تشغيل وإيقاف تجارب الريلز للمدير العام ومدير النظام بس' } }; st.enabled = !!args.p_enabled; }
      return { data: doc(), error: null };
    } } };
    window.SSMPDAuth = { currentAdmin: { id: 'A1', role } };
    window.SSMPDToast = { show: (m) => toasts.push(m) };
  }, [role, MANAGE.includes(role), mode || '']);
  await page.addScriptTag({ path: 'assets/js/content/content-reel-trials.js' });
  await page.evaluate(() => SSMPDReelTrials.mount(document.getElementById('view-container')));
  await page.waitForSelector('#reel-trials-card [data-rt-open]');
  return { page, errors };
}
const calls = page => page.evaluate(() => calls.slice());
const noOverflow = async (page, m) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no page overflow: ' + m);
const sheet = page => page.locator('.rt-sheet').innerText();
const shot = async (page, name) => { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, name + '.png'), fullPage: true }); };
const ENGLISH_DIGITS_ONLY = (t) => !/[٠-٩]/.test(t);

(async () => {
  // the real «النشر» code path mounts the card (all three views call mountTikTokDrafts, which mounts it)
  const rp = fs.readFileSync('assets/js/content/render-publish.js', 'utf8');
  const fnStart = rp.indexOf('function mountTikTokDrafts(container)');
  assert.ok(fnStart > 0 && /window\.SSMPDReelTrials\.mount\(container\)/.test(rp.slice(fnStart, rp.indexOf('\n  }', fnStart))), 'render-publish mounts the card');
  assert.ok(JSON.parse(fs.readFileSync('assets/index/content-reel-trials.js.json', 'utf8')).src.endsWith('content/content-reel-trials.js'));

  const browser = await chromium.launch();
  try {
    for (const role of ROLES) for (const width of [1440, 390]) {
      const tag = role + '@' + width, manage = MANAGE.includes(role);
      const { page, errors } = await open(browser, width, role);
      await page.waitForFunction(() => /متوقفة/.test(document.querySelector('#reel-trials-card').textContent));
      // mounting twice keeps one card; the card is above the schedule
      await page.evaluate(() => SSMPDReelTrials.mount(document.getElementById('view-container')));
      assert.equal(await page.locator('#reel-trials-card').count(), 1, 'one card ' + tag);
      assert.equal(await page.evaluate(() => document.getElementById('view-container').firstElementChild.id), 'reel-trials-card');
      assert.match(await page.locator('#reel-trials-card').innerText(), /تجارب الريلز[\s\S]*متوقفة/, tag);
      assert.deepEqual(await calls(page), ['reel_trials_overview'], 'one read for the card ' + tag);
      await shot(page, 'card-' + tag);

      // open → the sheet like the sample
      await page.click('[data-rt-open]');
      await page.waitForSelector('.rt-sheet .rt-tiles');
      let t = await sheet(page);
      for (const s of ['تجارب الريلز', 'تجارب الأسبوع ده', 'جت أعلى من الريل العادي', 'متوسط مشاهدات التجربة', 'متابعين جداد من التجارب', 'التجارب الجاية', 'النتايج', 'الدرس لحد دلوقتي'])
        assert.ok(t.includes(s), tag + ' shows ' + s);
      assert.match(t, /1 من 2/, 'beat normal tile'); assert.match(t, /820/); assert.match(t, /370/);
      assert.match(t, /التجارب متوقفة دلوقتي/, 'off note on the coming days');
      assert.match(t, /ريل ليزر كانديلا — قبل وبعد/); assert.match(t, /لسه مفيش ريل متجدول لإنستجرام اليوم ده/);
      assert.match(t, /9 م/, 'Cairo time of the planned reel (19:00Z = 9 PM Cairo)');
      assert.match(t, /بيتقاس — فاضل 52 ساعة/); assert.match(t, /أعلى من الريل العادي/); assert.match(t, /أقل من الريل العادي/);
      assert.match(t, /إنستجرام مقبلهاش كتجربة — اتنشرت عادي/);
      assert.match(t, /4\.0 أضعاف|4 أضعاف/, '1350 vs 336'); assert.match(t, /−28٪/, '290 vs 404');
      assert.ok(ENGLISH_DIGITS_ONLY(t), 'English digits only ' + tag);
      assert.equal(await page.locator('.rt-table tbody tr').count(), 4);
      assert.equal(await page.locator('.rt-table a[href="https://www.instagram.com/reel/a/"][target="_blank"]').count(), 1, 'reel link opens in a new tab');
      assert.equal(await page.locator('[data-rt-toggle]').count(), manage ? 1 : 0, 'switch only for GM / super ' + tag);
      assert.equal(await page.locator('.rt-switch.ro').count(), manage ? 0 : 1, 'read-only state for others ' + tag);
      await noOverflow(page, tag + ' sheet');
      await shot(page, 'sheet-off-' + tag);

      if (manage) {
        // off → confirmation; «لأ» cancels with no write
        await page.click('[data-rt-toggle]');
        await page.waitForSelector('[data-rt-on-yes]');
        assert.match(await sheet(page), /أول ريل بيتنشر على إنستجرام لكل صفحة يوم السبت والاتنين والأربع هيطلع كتجربة/);
        await page.click('[data-rt-on-no]');
        assert.equal(await page.locator('[data-rt-on-yes]').count(), 0); assert.equal(await page.locator('[data-rt-toggle][aria-checked="false"]').count(), 1);
        // Esc on the confirmation closes only the confirmation
        await page.click('[data-rt-toggle]'); await page.waitForSelector('[data-rt-on-yes]');
        await page.keyboard.press('Escape');
        assert.equal(await page.locator('[data-rt-on-yes]').count(), 0); assert.equal(await page.locator('.rt-sheet').count(), 1, 'sheet still open');
        assert.ok(!(await calls(page)).some(c => c.startsWith('set_reel_trials_enabled')), 'no write yet ' + tag);
        // «أيوه، شغّلها» → on
        await page.click('[data-rt-toggle]'); await page.click('[data-rt-on-yes]');
        await page.waitForSelector('[data-rt-toggle][aria-checked="true"]');
        assert.ok((await calls(page)).includes('set_reel_trials_enabled:true'));
        t = await sheet(page);
        assert.match(t, /التجارب شغّالة/); assert.ok(!/التجارب متوقفة دلوقتي/.test(t), 'off note gone');
        assert.match(await page.locator('#reel-trials-card').innerText(), /شغّالة — التجربة الجاية السبت 19\/12/, 'card follows');
        assert.deepEqual(await page.evaluate(() => toasts), ['التجارب اتشغّلت']);
        await shot(page, 'sheet-on-' + tag);
        // on → off at once (no confirmation)
        await page.click('[data-rt-toggle]');
        await page.waitForSelector('[data-rt-toggle][aria-checked="false"]');
        assert.ok((await calls(page)).includes('set_reel_trials_enabled:false'));
        assert.equal(await page.locator('[data-rt-on-yes]').count(), 0);
      }

      // ✕ closes
      await page.click('[data-rt-close]');
      assert.equal(await page.locator('.rt-root').count(), 0, '✕ ' + tag);
      // scrim closes
      await page.click('[data-rt-open]'); await page.waitForSelector('.rt-sheet .rt-tiles');
      // the scrim shows around the sheet on a wide screen; on a phone the sheet fills the screen, so the scrim is only reachable by script
      if (width > 640) await page.locator('[data-rt-scrim]').click({ position: { x: 5, y: 5 } }); else await page.locator('[data-rt-scrim]').dispatchEvent('click');
      assert.equal(await page.locator('.rt-root').count(), 0, 'scrim ' + tag);
      // Esc closes
      await page.click('[data-rt-open]'); await page.waitForSelector('.rt-sheet .rt-tiles');
      await page.keyboard.press('Escape');
      assert.equal(await page.locator('.rt-root').count(), 0, 'Esc ' + tag);
      assert.deepEqual(errors, [], 'no page errors ' + tag);
      await page.close();
    }

    // the server function is not there yet (before the update): a clear line on the card and in the sheet, no crash
    const { page, errors } = await open(browser, 390, 'general_manager', 'missing');
    await page.waitForFunction(() => /لسه مش مفعّلة على السيرفر/.test(document.querySelector('#reel-trials-card').textContent));
    await page.click('[data-rt-open]');
    await page.waitForSelector('.rt-err');
    assert.match(await sheet(page), /تجارب الريلز لسه مش مفعّلة على السيرفر/);
    assert.equal(await page.locator('[data-rt-toggle]').count(), 0);
    await page.click('[data-rt-close]'); assert.equal(await page.locator('.rt-root').count(), 0);
    assert.deepEqual(errors, []);
    await page.close();
  } finally { await browser.close(); }
  console.log('reel-trials-ui: OK');
})().catch((e) => { console.error(e); process.exit(1); });
