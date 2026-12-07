// One fixed "today" for a whole test (main chat 2026-12-04: tests flaked around midnight Cairo because the JS side, the
// database and the browser could each be on a different side of 00:00). Require this FIRST in a test:
//
//   const day = require('./helpers/fixed-day.cjs');   // before PGlite / boot / any Date use
//   day.today        → 'YYYY-MM-DD' (Cairo), the same day the database sees
//   await day.pinPage(page)                          // the browser page gets the same clock (Playwright page.clock)
//
// It moves this process's clock — and so PGlite's now(), which reads it (see tests/helpers/fake-now.cjs) — to 12:00 Cairo
// of the current Cairo day, and lets it tick from there. Noon is 12 hours from either midnight, so no test crosses a day.
// Nothing is skipped or loosened: the same assertions run, only never astride midnight. FIXED_DAY_NOW=<ISO> overrides the
// instant (to prove a test at a chosen time).
const R = Date;
const cairoDay = t => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(t);
function cairoNoon(day) {
  // Cairo is UTC+2 or UTC+3 (summer time): find the UTC instant whose Cairo wall time is 12:00 on `day`.
  for (const h of [10, 9, 11]) {
    const t = R.parse(day + 'T' + String(h).padStart(2, '0') + ':00:00Z');
    if (new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', hourCycle: 'h23' }).format(t) === '12') return t;
  }
  return R.parse(day + 'T10:00:00Z');
}
const target = process.env.FIXED_DAY_NOW ? R.parse(process.env.FIXED_DAY_NOW) : cairoNoon(cairoDay(new R()));
const off = target - R.now();
if (!global.__fixedDayInstalled) {
  class F extends R { constructor(...a) { if (a.length) super(...a); else super(R.now() + off); } static now() { return R.now() + off; } }
  global.Date = F;
  global.__fixedDayInstalled = true;
}
const today = cairoDay(new Date());
module.exports = {
  today,
  cairoDay,
  now: () => new Date(),
  // Same instant in the browser page; its clock keeps ticking from there (timers run normally).
  async pinPage(page) { await page.clock.install({ time: Date.now() }); },
};
