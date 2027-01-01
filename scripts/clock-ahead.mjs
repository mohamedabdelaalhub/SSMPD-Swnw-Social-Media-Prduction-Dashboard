// Finds tests that will turn red by themselves on a coming date (a fixed day in the test, a real "today" in the code),
// before that date blocks every PR. .github/workflows/clock-ahead.yml runs it once a week:
//
//   node scripts/clock-ahead.mjs --days 45 [--report clock-ahead.md] [--shard 1/2]     (needs: apt install faketime)
//   node scripts/clock-ahead.mjs --list                                 → the files it would run
//
// faketime moves the clock of the whole test: node, the in-memory database, jsdom and the browser.
// Only tests with a day or month written in them run (about half): a fixed day against a moving today is what breaks by itself.
// A file that fails ahead is run again on today's clock. If it fails there too, the clock is not the reason: it is listed
// apart and does not fail this run (the Tests workflow owns it).
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { join, basename } from 'node:path';
import { runParallel } from './run-parallel.mjs';
import { allTestFiles, shardOf } from './run-tests.mjs';

const root = new URL('..', import.meta.url).pathname;
// a day or month written in the code of the test, also year + '-01-31' and numbers like DN-2026-000002 (comments and migration names do not count)
const DATED = /(?<![\w-])20[2-9]\d-[01]\d(?:-[0-3]\d)?(?![\d-])(?!-?[a-z]{2,})|['"`]-[01]\d-[0-3]\d\b|\b[A-Z]{2,}-20[2-9]\d-/;
const code = t => t.split('\n').filter(l => !/^\s*(\/\/|--|\*)/.test(l)).join('\n').replace(/\s\/\/ .*$/gm, '');
export const isDated = text => DATED.test(code(text));
const read = f => { try { return readFileSync(join(root, f), 'utf8'); } catch { return ''; } };
export const datedTests = (files = allTestFiles(), text = read) => files.filter(f => isDated(text(f)));

// run(files, ahead) → the files that failed. Ahead first, then only the failures on today's clock.
export async function judge(files, run) {
  const ahead = await run(files, true);
  const today = ahead.length ? new Set(await run(ahead, false)) : new Set();
  return { clock: ahead.filter(f => !today.has(f)), other: ahead.filter(f => today.has(f)) };
}

export function report({ clock, other }, days, day) {
  return [`الاختبارات دي ناجحة النهارده وهتفشل لوحدها لو التاريخ بقى ${day} (بعد ${days} يوم):`, '',
    ...clock.map(f => '- `' + f + '`'), '',
    `تجربة الفشل: \`faketime -f '+${days}d' node ${clock[0] || '<file>'}\``, '',
    'الحل: الأول نعرف العيب في الاختبار ولا في النظام نفسه. لو في الاختبار، نثبّت يومه بـ`tests/helpers/fixed-day.cjs`، من غير ما نلغي أو نخفف أي فحص.',
    ...(other.length ? ['', 'فاشلة النهارده كمان، يعني مش بسبب التاريخ:', ...other.map(f => '- `' + f + '`')] : [])].join('\n') + '\n';
}

if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1]) {
  const arg = (k, d) => { const i = process.argv.indexOf(k); return i < 0 ? d : process.argv[i + 1]; };
  const files = shardOf(datedTests(), arg('--shard'));
  if (process.argv.includes('--list')) { console.log(files.join('\n')); process.exit(0); }
  const days = +arg('--days', '45');
  if (!Number.isInteger(days) || days < 1) throw new Error('--days must be a whole number of days');
  const faked = (...c) => execFileSync('faketime', ['-f', `+${days}d`, ...c], { encoding: 'utf8' }).trim();
  const preload = faked('printenv', 'LD_PRELOAD'), day = faked(process.execPath, '-p', 'new Date().toISOString().slice(0,10)');
  const want = new Date(Date.now() + days * 864e5).toISOString().slice(0, 10);
  if (!preload || day !== want) throw new Error(`the clock did not move: ${day}, expected ${want}`);
  console.log(`${files.length} dated test files, clock at ${day} (+${days} days)`);
  const res = await judge(files, async (list, ahead) => {
    if (ahead) Object.assign(process.env, { LD_PRELOAD: preload, FAKETIME: `+${days}d` });
    else { delete process.env.LD_PRELOAD; delete process.env.FAKETIME; console.log('\nthe failures again, on today\'s clock:'); }
    return (await runParallel(list, { cwd: root, retry: true })).failed;
  });
  console.log(`\nfail only ahead: ${res.clock.length}${res.clock.map(f => '\n  ' + f).join('')}\nfail today too (not the clock): ${res.other.length}${res.other.map(f => '\n  ' + basename(f)).join('')}`);
  if (res.clock.length) { if (arg('--report')) writeFileSync(arg('--report'), report(res, days, day)); process.exit(1); }
}
