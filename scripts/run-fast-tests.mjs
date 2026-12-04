// Runs every test file whose FIRST line is exactly `// ci:fast` (the quick "feature-syntax" job in .github/workflows/tests.yml).
// A new fast test only adds that line to its own file, so parallel PRs no longer append to the same list in tests.yml.
// The full suite (`npm test`) still runs every test, marked or not.
import { readdirSync, readFileSync } from 'node:fs';
import { runParallel, jobCount } from './run-parallel.mjs';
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

if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1]) {
  const files = fastTests();
  if (!files.length) { console.error('run-fast-tests: no test carries the "' + MARK + '" first line'); process.exit(1); }
  // N at a time (scripts/run-parallel.mjs; TEST_JOBS=1 for the old one-by-one order). No retry, exactly as before:
  // a fast test that fails once is a failure.
  const jobs = jobCount();
  console.log('run-fast-tests: ' + files.length + ' tests, ' + jobs + ' at a time');
  const { failed } = await runParallel(files, { cwd: root, jobs, retry: false });
  console.log(`\nrun-fast-tests: ${files.length - failed.length}/${files.length} passed`);
  if (failed.length) process.exit(1);
}
