// ci:fast
// tests/helpers/fixed-day.cjs pinPage(page): the browser page must stay on the pinned instant AFTER page.goto / reload.
// Playwright runs in the test's own process and stamps each page.clock call with Date.now(); on a page load the page replays the
// calls and moves on by (its real now − stamp). With the stamp on the moved clock the page fell back to the REAL clock after goto,
// and performance.now() went negative when 12:00 Cairo was ahead of the real time (just after midnight Cairo). That is why
// tests/reception-card-details-ui.cjs and tests/today-board-steady-scroll-ui.cjs still failed then (PR #1384, 2026-12-11 22:18 UTC).
// Checked with the pinned instant ~11.7 h AHEAD of the real clock (as just after midnight Cairo) and ~11 h BEHIND it (late evening),
// so the check fails at any hour if the pin is lost, not only at night.
const path = require('path'), assert = require('node:assert/strict'), { execFileSync } = require('child_process');
if (process.env.FIXED_DAY_PAGE_CHILD) {
  const day = require('./helpers/fixed-day.cjs');
  const { chromium } = require('./helpers/page-playwright.cjs');
  (async () => {
    const browser = await chromium.launch({ args: ['--no-sandbox'] });
    try {
      const page = await browser.newPage({ timezoneId: 'Africa/Cairo' });
      await day.pinPage(page);
      const html = 'data:text/html,<!doctype html><title>t</title>';
      await page.goto(html);
      const read = () => page.evaluate(() => ({ now: Date.now(), perf: performance.now(), stamp: new Event('x').timeStamp,
        day: new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()) }));
      const out = [];
      let r = await read(); out.push({ at: 'goto', drift: r.now - Date.now(), perf: r.perf, stamp: r.stamp, day: r.day });
      await page.clock.runFor(5000);   // a later clock call on the same page, then a fresh document replays it
      await page.reload();
      r = await read(); out.push({ at: 'runFor+reload', drift: r.now - Date.now(), perf: r.perf, stamp: r.stamp, day: r.day });
      console.log(JSON.stringify({ today: day.today, out }));
    } finally { await browser.close(); }
  })().catch(e => { console.error(e); process.exit(1); });
} else {
  const H = 3600e3;
  for (const [name, shift] of [['pinned 11.7 h ahead of the real clock', 11.7 * H], ['pinned 11 h behind the real clock', -11 * H]]) {
    const env = { ...process.env, FIXED_DAY_PAGE_CHILD: '1', FIXED_DAY_NOW: new Date(Date.now() + shift).toISOString() };
    const res = JSON.parse(execFileSync(process.execPath, [__filename], { env, encoding: 'utf8', cwd: path.resolve(__dirname, '..') }).trim().split('\n').pop());
    for (const o of res.out) {
      assert(Math.abs(o.drift) < 60e3, `${name}, ${o.at}: the page is on the pinned instant (off by ${Math.round(o.drift / 60e3)} min)`);
      assert.equal(o.day, res.today, `${name}, ${o.at}: the page's Cairo day is the test's «today»`);
      assert(o.perf >= 0 && o.stamp >= 0, `${name}, ${o.at}: performance.now() ${o.perf} / event.timeStamp ${o.stamp} not negative`);
    }
  }
  console.log('PASS fixed-day pinPage: the page stays on the pinned instant after goto and after runFor + reload, with the pin 11.7 h ahead of and 11 h behind the real clock; performance.now() and event.timeStamp stay non-negative.');
}
