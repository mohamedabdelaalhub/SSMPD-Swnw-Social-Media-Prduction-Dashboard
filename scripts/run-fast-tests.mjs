// Runs every test file whose FIRST line is exactly `// ci:fast` (the quick "feature-syntax" job in .github/workflows/tests.yml).
// A new fast test only adds that line to its own file, so parallel PRs no longer append to the same list in tests.yml.
// The full suite (`npm test`) still runs every test, marked or not.
import { readdirSync, readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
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
  const failed = [];
  for (const file of files) {
    const run = spawnSync(process.execPath, [file], { cwd: root, stdio: 'inherit', timeout: 180000 });
    if (run.status !== 0) { failed.push(file); console.log('FAIL ' + file); }
  }
  console.log(`\nrun-fast-tests: ${files.length - failed.length}/${files.length} passed`);
  if (failed.length) process.exit(1);
}
