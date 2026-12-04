// Runs test files N at a time instead of one after another (owner 2026-12-04: «التعديل الصغير ياخد أقل من 10 دقايق
// من أول الطلب لحد اللايف، والدقة ما تقلّش»). Same tests, same retry, same "known failure" handling as the serial
// runners: only the waiting is shorter. Used by scripts/run-fast-tests.mjs (the "feature-syntax" job) and by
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

const brief = out => out.split('\n').filter(l => !/^\s+at /.test(l)).slice(0, 12).join('\n');

// known: { 'tests/x.cjs': 'why it fails on main' } → reported as KNOWN-FAIL, never counted, never retried.
export async function runParallel(files, { cwd, jobs = jobCount(), retry = true, known = {}, timeoutMs = 180000, log = console.log } = {}) {
  const queue = files.slice();
  const results = new Map();
  const worker = async () => {
    while (queue.length) {
      const file = queue.shift();
      if (known[file]) { results.set(file, 'known'); log('KNOWN-FAIL (skipped, see scripts/run-tests.mjs) ' + file); continue; }
      let r = await runOne(file, cwd, timeoutMs);
      // browser tests can time out on a busy machine: one retry before calling it a failure (same as before)
      if (!r.ok && retry) r = await runOne(file, cwd, timeoutMs);
      results.set(file, r.ok ? 'pass' : 'fail');
      log((r.ok ? 'PASS ' : 'FAIL ') + file + (r.ok ? '' : '\n' + brief(r.out)));
    }
  };
  await Promise.all(Array.from({ length: Math.min(jobs, files.length) || 1 }, worker));
  const failed = files.filter(f => results.get(f) === 'fail');
  const passed = files.filter(f => results.get(f) === 'pass');
  return { passed, failed, known: files.filter(f => results.get(f) === 'known'), ran: results.size };
}
