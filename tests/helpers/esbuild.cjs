// `npx -y esbuild …` for the edge-function tests, with a retry. CI runs several test files at once (scripts/run-parallel.mjs);
// two of them installing esbuild into the same npx cache at the same moment race (npm ENOENT under ~/.npm/_npx/…/esbuild —
// shard 4/6 on 2026-12-09). The second try finds the cache filled. Same arguments and output as before.
const { execFileSync } = require('node:child_process');
module.exports = function esbuild(args, opts) {
  let last;
  for (let i = 0; i < 4; i++) {
    try { return execFileSync('npx', ['-y', 'esbuild', ...args], opts || { stdio: 'inherit' }); }
    catch (e) { last = e; Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1500 * (i + 1)); }
  }
  throw last;
};
