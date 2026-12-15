// Runs every test file whose FIRST line is exactly `// ci:fast` (the quick "feature-syntax" job in .github/workflows/tests.yml).
// A new fast test only adds that line to its own file, so parallel PRs no longer append to the same list in tests.yml.
// The full suite (`npm test`) still runs every test, marked or not.
import { readdirSync, readFileSync } from 'node:fs';
import { runParallel, jobCount, weightOf } from './run-parallel.mjs';
import { shardOf } from './run-tests.mjs';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
const MARK = '// ci:fast';
export function fastTests() {
  return readdirSync(join(root, 'tests'))
    .filter(f => !f.startsWith('.') && /\.(cjs|mjs|js)$/.test(f))
    .filter(f => readFileSync(join(root, 'tests', f), 'utf8').split('\n', 1)[0].trim() === MARK)
    .sort()
    .map(f => 'tests/' + f);
}

// A fast test that opens a real browser (it loads Playwright) needs Chromium in the feature-syntax job, which installs it
// (from the cache) only then: `node scripts/run-fast-tests.mjs --needs-browser` prints true/false (and writes browser= to
// $GITHUB_OUTPUT). 2026-12-04: browser tests marked ci:fast failed there with "Executable doesn't exist".
// tests/helpers/page-playwright.cjs is Playwright with the page's money-format.js preloaded (2026-12-12), so it counts too.
export const USES_BROWSER = /require\(\s*['"]playwright['"]\s*\)|from\s+['"]playwright['"]|import\(\s*['"]playwright['"]\s*\)|require\(\s*['"][./]*(?:tests\/)?helpers\/page-playwright\.cjs['"]\s*\)/;
// Sharding (2026-12-15, main chat 9: «feature-syntax» took 13–14 min for 440 fast tests and hit its 15-min limit →
// "cancelled"): FAST_SHARD="i/n" runs this shard's share, spread by expected time exactly like the full suite
// (scripts/run-tests.mjs shardOf + weightOf). The n shards together are every fast test (tests/test-shards.mjs).
const weight = f => { try { return weightOf(readFileSync(join(root, f), 'utf8')); } catch { return 2; } };
export const fastShard = (spec = process.env.FAST_SHARD, files = fastTests()) => shardOf(files, spec, weight);
export function browserTests(files = fastTests()) {
  return files.filter(f => USES_BROWSER.test(readFileSync(join(root, f), 'utf8')));
}

if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1] && process.argv.includes('--needs-browser')) {
  const b = browserTests(fastShard());   // this part's tests only (FAST_SHARD), so a part without one skips Chromium
  console.log(b.length ? 'true (' + b.join(', ') + ')' : 'false');
  if (process.env.GITHUB_OUTPUT) (await import('node:fs')).appendFileSync(process.env.GITHUB_OUTPUT, 'browser=' + (b.length > 0) + '\n');
  process.exit(0);
}
if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1]) {
  const files = fastShard();
  if (!files.length) { console.error('run-fast-tests: no test carries the "' + MARK + '" first line'); process.exit(1); }
  // N at a time (scripts/run-parallel.mjs; TEST_JOBS=1 for the old one-by-one order), heaviest first (a browser test
  // started last made the shard wait). One retry for a failing file, like the full suite: it is logged as RETRY-PASS
  // («failed once, passed on the retry: a flaky test to fix in its own PR»), so a flaky test is visible, never hidden;
  // failing twice is a failure (main chat 9, 2026-12-15: one random Playwright timeout cost a 15-min re-run).
  const jobs = jobCount(), w = new Map(files.map(f => [f, weight(f)]));
  const queue = files.slice().sort((a, b) => w.get(b) - w.get(a) || (a < b ? -1 : 1));
  console.log('run-fast-tests: ' + files.length + ' tests' + (process.env.FAST_SHARD ? ' (shard ' + process.env.FAST_SHARD + ' of ' + fastTests().length + ')' : '') + ', ' + jobs + ' at a time');
  const { failed } = await runParallel(queue, { cwd: root, jobs, retry: true });
  console.log(`\nrun-fast-tests: ${files.length - failed.length}/${files.length} passed`);
  if (failed.length) process.exit(1);
}
