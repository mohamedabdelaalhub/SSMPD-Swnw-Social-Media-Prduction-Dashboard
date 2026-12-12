// ci:fast
// A "// ci:fast" test that opens a real browser needs Chromium in the feature-syntax job (2026-12-04: such tests failed
// there with "Executable doesn't exist"). scripts/run-fast-tests.mjs --needs-browser finds them; tests.yml then restores
// Chromium from the cache and installs it (scripts/ci-install-chromium.sh) before the fast tests — only then.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { USES_BROWSER, browserTests, fastTests } from '../scripts/run-fast-tests.mjs';

const PW = 'play' + 'wright';   // split so this file itself is not taken for a browser test
for (const yes of [`const {chromium}=require('${PW}')`, `const { chromium } = require( "${PW}" );`, `import { chromium } from '${PW}';`, `await import('${PW}')`, `const { chromium } = require('./helpers/page-${PW}.cjs');`, `const { chromium } = require('../tests/helpers/page-${PW}.cjs');`])
  assert.match(yes, USES_BROWSER, 'detects: ' + yes);
for (const no of ["// the shards install Playwright's Chromium", "npx playwright install --with-deps chromium", "require('playwright-core-ish')"])
  assert.doesNotMatch(no, USES_BROWSER, 'not a browser test: ' + no);
const b = browserTests();
assert.ok(b.every(f => fastTests().includes(f)));
assert.ok(b.includes('tests/reel-cover-assets-ui.cjs'), 'at least one real fast browser test keeps this path exercised in CI');

const y = readFileSync(new URL('../.github/workflows/tests.yml', import.meta.url), 'utf8');
const fs = y.slice(y.indexOf('feature-syntax:'), y.indexOf('\n  scope:') > 0 ? y.indexOf('\n  scope:') : y.indexOf('tests-shard:'));
const need = fs.indexOf('run-fast-tests.mjs --needs-browser'), cache = fs.indexOf('actions/cache@v4'), inst = fs.indexOf('bash scripts/ci-install-chromium.sh'), run = fs.lastIndexOf('node scripts/run-fast-tests.mjs');
assert.ok(need > 0 && need < cache && cache < inst && inst < run, 'feature-syntax: detect → restore cache → install → fast tests');
assert.equal((fs.match(/if: steps\.need\.outputs\.browser == 'true'/g) || []).length, 2, 'cache and install only when a fast test needs the browser');
console.log('fast-tests-browser: OK (' + b.length + ' fast browser test(s))');
