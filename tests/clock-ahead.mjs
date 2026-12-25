// ci:fast
// scripts/clock-ahead.mjs + .github/workflows/clock-ahead.yml: the weekly run that finds tests which break by themselves on a coming date.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { isDated, datedTests, judge, report } from '../scripts/clock-ahead.mjs';

for (const t of ["const d='2026-11-23';", "insert into x values('2027-01-01')", "month:'2026-12'", "x='2026-12-01T10:00:00Z'", "new Date().getFullYear()+'-01-31'", "/DN-2026-000002/"]) assert(isDated(t), 'runs: ' + t);
for (const t of ["// owner 2026-12-04", "-- 2026-12-04", "a(); // since 2026-12-04", "read('20261218260000_payroll.sql')", "new Date()", "id='12026-11-230'"]) assert(!isDated(t), 'left out: ' + t);
const all = datedTests();
for (const f of ['tests/hr-shift-swaps-sql.cjs', 'tests/merge-lina-sql.cjs', 'tests/payroll-debt-typed-sql.cjs', 'tests/follow-up-visits-ui.cjs', 'tests/new-year-derm-discount-sql.cjs']) assert(all.includes(f), f + ' is in the weekly run');

// a real sample: a fixed day against a 31-day limit passes on its day and fails 45 days later
const bomb = "if (Date.now() - Date.parse('2026-11-23') > 31 * 864e5) process.exit(1)";
const at = now => { try { execFileSync(process.execPath, ['-r', './tests/helpers/fake-now.cjs', '-e', bomb], { env: { ...process.env, FAKE_NOW: now }, stdio: 'ignore' }); return true; } catch { return false; } };
const seen = [], r = await judge(['bomb', 'broken', 'fine'], async (files, ahead) => { seen.push([ahead, ...files]); return files.filter(f => f === 'broken' || (f === 'bomb' && !at(ahead ? '2027-01-15T10:00:00Z' : '2026-12-01T10:00:00Z'))); });
assert.deepEqual(r, { clock: ['bomb'], other: ['broken'] }, 'a file that fails today too is not blamed on the clock');
assert.deepEqual(seen, [[true, 'bomb', 'broken', 'fine'], [false, 'bomb', 'broken']], 'only the failures run again');
assert.deepEqual(await judge(['fine'], async () => []), { clock: [], other: [] });
const md = report(r, 45, '2027-01-15'); assert.match(md, /- `bomb`/); assert.match(md, /2027-01-15/); assert(md.indexOf('`broken`') > md.indexOf('مش بسبب التاريخ'));

const yml = readFileSync('.github/workflows/clock-ahead.yml', 'utf8');
assert.match(yml, /schedule:\n\s+- cron: '\d+ \d+ \* \* \d'/, 'once a week'); assert.doesNotMatch(yml, /pull_request:|push:|main-red/, 'never on a PR, never marks main red');
assert.match(yml, /clock-ahead\.mjs --days "\$DAYS" --report clock-ahead\.md/); assert.match(yml, /issues: write/);
console.log('PASS clock-ahead: dated tests chosen, a dated failure is told apart from a plain one, weekly workflow only');
