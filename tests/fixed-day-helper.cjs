// ci:fast
// tests/helpers/fixed-day.cjs gives a test one fixed «today»: this process's clock (and PGlite's now(), which reads it)
// moves to 12:00 Cairo of the current Cairo day and keeps ticking. Checked from both sides of midnight Cairo
// (21:59:58 and 22:00:01 UTC, where tests/nursing-attendance-routing-sql.cjs used to fail) and in summer time.
const assert = require('assert'), { execFileSync } = require('child_process'), path = require('path');
const probe = `const d=require(${JSON.stringify(path.join(__dirname, 'helpers/fixed-day.cjs'))});const a=Date.now();
const h=new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date());
const t=Date.now()+0;setTimeout(()=>{console.log(JSON.stringify({today:d.today,cairo:d.cairoDay(new Date()),h,ticks:Date.now()-a>=40}))},60);`;
// FIXED_DAY_NOW pins the start instant; to test "the day it would pick", fake the real clock with fake-now.cjs first.
const run = fakeNow => JSON.parse(execFileSync(process.execPath, ['-r', path.join(__dirname, 'helpers/fake-now.cjs'), '-e', probe],
  { env: { ...process.env, FAKE_NOW: fakeNow }, encoding: 'utf8' }));
for (const [fake, day] of [['2026-12-04T21:59:58Z', '2026-12-04'], ['2026-12-04T22:00:01Z', '2026-12-05'], ['2026-07-15T21:30:00Z', '2026-07-16'], ['2026-07-15T09:00:00Z', '2026-07-15']]) {
  const r = run(fake);
  assert.equal(r.today, day, fake + ': today is the Cairo day of the real clock');
  assert.equal(r.cairo, day, fake + ': Date in this process is on that same day');
  assert.equal(r.h, '12:00', fake + ': clock moved to 12:00 Cairo (summer and winter time)');
  assert.ok(r.ticks, 'the clock keeps ticking');
}
console.log('fixed-day-helper: OK');
