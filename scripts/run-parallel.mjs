// Runs test files N at a time instead of one after another (owner 2026-12-04: «التعديل الصغير ياخد أقل من 10 دقايق
// من أول الطلب لحد اللايف، والدقة ما تقلّش»). Same tests, same retry, same "known failure" handling as the serial
// runners: only the waiting is shorter. Used by scripts/run-fast-tests.mjs (the "feature-syntax" job), by scripts/run-tests.mjs
// (the full suite, each "tests (shard i/6)" job) and by
// scripts/fast-lane.mjs --run (the "fast-lane-tests" job).
//
//   import { runParallel } from './run-parallel.mjs';
//   const { failed } = await runParallel(files, { cwd, jobs, retry: true, known });
//
// jobs: TEST_JOBS env, else the machine's CPU count (GitHub's ubuntu-24.04 runner has 4). TEST_JOBS=1 = old serial order.
// Every file runs exactly once (twice when retried after a failure); none is skipped. Each file's output is printed as
// one block when it finishes, so parallel logs never interleave.
import { spawn } from 'node:child_process';
import { availableParallelism } from 'node:os';

// A test file's expected time in seconds, from what it loads (used to spread the full suite over the shards by time,
// scripts/run-tests.mjs, and to size the fast lane, scripts/fast-lane.mjs).
// Measured on main (10 runs, 1081 files, 2026-12-07): a real browser (playwright) ~6.4s, an in-memory database
// (pglite) ~5.8s, plain node ~2.1s, jsdom ~1.3s on average.
export function weightOf(text) {
  if (/playwright/.test(text)) return 6;
  if (/pglite/i.test(text)) return 6;
  if (/jsdom/.test(text)) return 1;
  return 2;
}

export function jobCount(env = process.env) {
  const n = parseInt(env.TEST_JOBS, 10);
  return n >= 1 ? n : Math.max(1, availableParallelism());
}

function runOne(file, cwd, timeoutMs) {
  return new Promise(resolve => {
    const child = spawn(process.execPath, [file], { cwd, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    child.stdout.on('data', d => { out += d; });
    child.stderr.on('data', d => { out += d; });
    const timer = setTimeout(() => { out += `\n[timed out after ${timeoutMs / 1000}s]`; child.kill('SIGKILL'); }, timeoutMs);
    child.on('close', code => { clearTimeout(timer); resolve({ ok: code === 0, out }); });
    child.on('error', e => { clearTimeout(timer); resolve({ ok: false, out: out + String(e) }); });
  });
}

// A failing file's output, shortened for the log: the lines that say what failed come first (main 8e4ece12,
// 2026-12-07: the first 12 lines were all «✓ …» and the «❌ FAIL» line was cut off), then the start of the output.
export const brief = out => {
  const lines = out.split('\n').filter(l => l.trim() && !/^\s+at /.test(l) && !/^Could not load link/.test(l));
  const bad = lines.filter(l => /❌|\bFAIL\b|Error\b|ERR_|UNHANDLED|timed out|not ok\b|expected|actual:/i.test(l));
  const rest = lines.filter(l => !bad.includes(l));
  return [...bad.slice(0, 20), ...(bad.length ? ['  … first lines of the output:'] : []), ...rest.slice(0, 8)].join('\n');
};

// known: { 'tests/x.cjs': 'why it fails on main' } → reported as KNOWN-FAIL, never counted, never retried.
// runKnown (the full suite, scripts/run-tests.mjs): a known file is still RUN once; failing = KNOWN-FAIL as above, passing
// = a failure that says to remove it from the known list (so a fixed test cannot stay hidden in that list).
export async function runParallel(files, { cwd, jobs = jobCount(), retry = true, known = {}, runKnown = false, timeoutMs = 180000, log = console.log } = {}) {
  const queue = files.slice();
  const results = new Map();
  const worker = async () => {
    while (queue.length) {
      const file = queue.shift();
      if (known[file] && runKnown) {
        const k = await runOne(file, cwd, timeoutMs);
        if (k.ok) { results.set(file, 'fail'); log('FAIL ' + file + ' - now passes: remove it from the known list in scripts/run-tests.mjs'); }
        else { results.set(file, 'known'); log('KNOWN-FAIL ' + file + ' - ' + known[file]); }
        continue;
      }
      if (known[file]) { results.set(file, 'known'); log('KNOWN-FAIL (skipped, see scripts/run-tests.mjs) ' + file); continue; }
      let r = await runOne(file, cwd, timeoutMs);
      // browser tests can time out on a busy machine: one retry before calling it a failure (same as before)
      if (!r.ok && retry) {
        r = await runOne(file, cwd, timeoutMs);
        if (r.ok) log('RETRY-PASS ' + file + ' (failed once, passed on the retry: a flaky test to fix in its own PR)');
      }
      results.set(file, r.ok ? 'pass' : 'fail');
      log((r.ok ? 'PASS ' : 'FAIL ') + file + (r.ok ? '' : '\n' + brief(r.out)));
    }
  };
  await Promise.all(Array.from({ length: Math.min(jobs, files.length) || 1 }, worker));
  const failed = files.filter(f => results.get(f) === 'fail');
  const passed = files.filter(f => results.get(f) === 'pass');
  return { passed, failed, known: files.filter(f => results.get(f) === 'known'), ran: results.size };
}
