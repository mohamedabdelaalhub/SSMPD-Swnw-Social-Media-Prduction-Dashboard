// The fast tests: every tests/ file whose FIRST line is exactly `// ci:fast`. Shared by scripts/run-fast-tests.mjs (the
// "feature-syntax" parts, which run them) and scripts/run-tests.mjs (the "tests" shards, which leave them out in CI with
// TEST_EXCLUDE_FAST=1 so no file runs twice — 2026-12-15, main chat 9). A file of its own so the two runners do not
// import each other.
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
export const MARK = '// ci:fast';
export function fastTests() {
  return readdirSync(join(root, 'tests'))
    .filter(f => !f.startsWith('.') && /\.(cjs|mjs|js)$/.test(f))
    .filter(f => readFileSync(join(root, 'tests', f), 'utf8').split('\n', 1)[0].trim() === MARK)
    .sort()
    .map(f => 'tests/' + f);
}
