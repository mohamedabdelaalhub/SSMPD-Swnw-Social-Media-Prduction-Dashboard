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
  global.__fixedDayInstalled = { Fake: F, Real: R };
}
// Playwright runs in this same process and stamps every page.clock call with Date.now(). On the next page load the page replays
// those calls and moves its clock on by (page's REAL now − stamp). With the stamp on this process's moved clock, that undid the pin:
// after page.goto the page was back on the real clock (and its performance.now() went negative when 12:00 was ahead of the real
// time, i.e. just after midnight Cairo). The two browser tests of #1374 still failed then (PR #1384's run, 2026-12-11 22:18 UTC).
// So page.clock calls run with the real Date for their stamp; the pinned instant itself is passed in explicitly.
const { Fake, Real } = global.__fixedDayInstalled;
let realDepth = 0;
async function withRealClock(fn) {
  if (realDepth++ === 0) global.Date = Real;
  try { return await fn(); } finally { if (--realDepth === 0) global.Date = Fake; }
}
const CLOCK_CALLS = ['install', 'fastForward', 'runFor', 'pauseAt', 'resume', 'setFixedTime', 'setSystemTime'];
const today = cairoDay(new Date());
module.exports = {
  today,
  cairoDay,
  now: () => new Date(),
  // Same instant in the browser page, also after page.goto / reloads; its clock keeps ticking from there (timers run normally).
  // Later page.clock calls on this page (runFor, …) get the same real-clock stamp.
  async pinPage(page) {
    const time = Date.now(), clock = page.clock;
    if (!clock.__fixedDayWrapped) {
      for (const k of CLOCK_CALLS) { const f = clock[k].bind(clock); clock[k] = (...a) => withRealClock(() => f(...a)); }
      clock.__fixedDayWrapped = true;
    }
    await clock.install({ time });
  },
};
