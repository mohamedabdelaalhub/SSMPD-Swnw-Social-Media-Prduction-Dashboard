// ci:fast
// scripts/run-parallel.mjs runs the quick tests and the fast-lane tests N at a time (owner 2026-12-04: faster, but
// «الدقة ما تقلّش»). This proves it checks exactly as much as the old one-by-one loop: every file runs, a failure is a
// failure, the one retry only where the old runner retried, documented known failures are reported, not hidden.
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, rmSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { runParallel, jobCount, brief } from '../scripts/run-parallel.mjs';

const dir = mkdtempSync(join(tmpdir(), 'run-parallel-'));
const w = (name, body) => { writeFileSync(join(dir, name), body); return name; };
const counter = name => `const fs=require('fs'),f=${JSON.stringify(join(dir, name + '.count'))};fs.appendFileSync(f,'x');`;
const runs = name => existsSync(join(dir, name + '.count')) ? readFileSync(join(dir, name + '.count'), 'utf8').length : 0;
try {
  const files = [];
  for (let i = 0; i < 4; i++) files.push(w(`sleep${i}.cjs`, counter(`sleep${i}`) + 'setTimeout(()=>{},700);'));
  files.push(w('bad.cjs', counter('bad') + 'console.log("why it broke");process.exit(1);'));
  files.push(w('flaky.cjs', counter('flaky') + 'if(fs.readFileSync(f,"utf8").length<2)process.exit(1);'));
  files.push(w('known.cjs', counter('known') + 'process.exit(1);'));
  const lines = [];
  const t0 = Date.now();
  const r = await runParallel(files, { cwd: dir, jobs: 4, retry: false, known: { 'known.cjs': 'documented' }, log: l => lines.push(l) });
  const ms = Date.now() - t0;
  assert.deepEqual(r.failed.sort(), ['bad.cjs', 'flaky.cjs'], 'no retry: a test that fails once is a failure');
  assert.deepEqual(r.known, ['known.cjs']);
  assert.equal(runs('known'), 0, 'a documented known failure is reported, not run');
  for (let i = 0; i < 4; i++) assert.equal(runs(`sleep${i}`), 1, 'every file runs exactly once');
  assert.equal(r.passed.length + r.failed.length + r.known.length, files.length, 'nothing is dropped');
  assert.ok(ms < 2200, `4 files of 0.7s at 4 at a time should take ~0.7s, not ${ms}ms (serial would be ~2.8s+)`);
  const badLine = lines.find(l => l.startsWith('FAIL bad.cjs'));
  assert.ok(badLine && badLine.includes('why it broke'), 'a failure prints its own output in one block');
  assert.ok(lines.some(l => l.startsWith('KNOWN-FAIL') && l.includes('known.cjs')));

  // with retry (fast-lane --run, as before): flaky passes on the 2nd try, a real failure still fails after 2 runs
  rmSync(join(dir, 'flaky.count')); rmSync(join(dir, 'bad.count'));
  const r2 = await runParallel(['flaky.cjs', 'bad.cjs'], { cwd: dir, jobs: 2, retry: true, log: () => {} });
  assert.deepEqual(r2.failed, ['bad.cjs']);
  assert.equal(runs('flaky'), 2); assert.equal(runs('bad'), 2, 'one retry, then a failure');

  // a hung test is killed at the time limit and counts as a failure
  w('hang.cjs', 'setInterval(()=>{},1000);');
  const r3 = await runParallel(['hang.cjs'], { cwd: dir, jobs: 1, retry: false, timeoutMs: 500, log: () => {} });
  assert.deepEqual(r3.failed, ['hang.cjs']);

  // runKnown (the full suite): a known file is still run; failing → KNOWN-FAIL, passing → a failure (remove it from the list)
  w('fixed.cjs', 'process.exit(0);');
  const l4 = [];
  const r4 = await runParallel(['known.cjs', 'fixed.cjs'], { cwd: dir, jobs: 2, runKnown: true, known: { 'known.cjs': 'why', 'fixed.cjs': 'why' }, log: l => l4.push(l) });
  assert.deepEqual(r4.known, ['known.cjs']); assert.deepEqual(r4.failed, ['fixed.cjs']);
  assert.ok(l4.some(l => l.includes('fixed.cjs') && l.includes('now passes')));
  // a test that passes only on the retry is named in the log (to be fixed in its own PR), and still counts as passed
  rmSync(join(dir, 'flaky.count'));
  const l5 = [];
  const r5 = await runParallel(['flaky.cjs'], { cwd: dir, jobs: 1, retry: true, log: l => l5.push(l) });
  assert.deepEqual(r5.passed, ['flaky.cjs']); assert.ok(l5.some(l => l.startsWith('RETRY-PASS flaky.cjs')));

  // the line that says what failed is shown even after many passing lines
  const many = Array.from({ length: 30 }, (_, i) => '✓ step ' + i).join('\n') + '\n❌ FAIL: the real reason\n    at x (y.js:1:1)';
  assert.ok(brief(many).includes('❌ FAIL: the real reason') && !brief(many).includes('    at x'), 'failure lines first');
  assert.ok(brief('a\nb').includes('a'), 'no failure line: the start of the output');

  assert.equal(jobCount({ TEST_JOBS: '1' }), 1, 'TEST_JOBS=1 = the old one-by-one order');
  assert.ok(jobCount({}) >= 1);
  console.log('run-parallel: OK (' + ms + 'ms for 4×0.7s at 4 at a time)');
} finally { rmSync(dir, { recursive: true, force: true }); }
