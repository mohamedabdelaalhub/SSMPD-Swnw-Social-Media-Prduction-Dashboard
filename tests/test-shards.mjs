// ci:fast
// The CI "tests" job runs the full suite split into parallel shards (TEST_SHARD="i/n", see scripts/run-tests.mjs and
// .github/workflows/tests.yml). This proves the split never drops or duplicates a test (owner rule 11): for the shard
// count used in tests.yml, the shards together are exactly the full list, each file in exactly one shard.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { shardOf, allTestFiles, weightOf, withoutFast } from '../scripts/run-tests.mjs';

const yml = readFileSync(new URL('../.github/workflows/tests.yml', import.meta.url), 'utf8');
const m = /shard:\s*\[([0-9,\s]+)\]/.exec(yml.slice(yml.indexOf('\n  tests-shard:')));   // the full suite's matrix
assert.ok(m, 'tests.yml must declare the shard matrix as  shard: [1, 2, ...]');
const shards = m[1].split(',').map(s => +s.trim()).filter(Boolean);
const n = shards.length;
assert.deepEqual(shards, Array.from({ length: n }, (_, i) => i + 1), 'shard list must be 1..n');
assert.ok(yml.includes('TEST_SHARD: ${{ matrix.shard }}/' + n), 'tests.yml must pass TEST_SHARD as "<shard>/' + n + '"');

const all = allTestFiles();
assert.ok(all.length > 500, 'suspiciously few test files: ' + all.length);
const seen = new Map();
for (let i = 1; i <= n; i++) for (const f of shardOf(all, i + '/' + n)) seen.set(f, (seen.get(f) || 0) + 1);
assert.deepEqual([...seen.keys()].sort(), all, 'the shards together must be exactly the full list');
assert.deepEqual([...seen.values()].filter(c => c !== 1), [], 'every file must be in exactly one shard');
assert.deepEqual(shardOf(all, ''), all, 'no TEST_SHARD = run everything');
assert.throws(() => shardOf(all, '7/6'));
assert.throws(() => shardOf(all, 'x'));
// spread by expected time (2026-12-07), not by count: the shards differ by at most one heaviest file
const wt = f => weightOf(readFileSync(new URL('../' + f, import.meta.url), 'utf8'));
const loads = shards.map(i => shardOf(all, i + '/' + n).reduce((s, f) => s + wt(f), 0));
assert.ok(Math.max(...loads) - Math.min(...loads) <= 6, 'shards must be balanced by time: ' + loads.join(', '));
const toy = ['a', 'b', 'c', 'd'], tw = { a: 6, b: 6, c: 1, d: 1 };
assert.deepEqual([shardOf(toy, '1/2', f => tw[f]), shardOf(toy, '2/2', f => tw[f])], [['a', 'c'], ['b', 'd']], 'heaviest first, each to the lightest shard');

// The fast tests ("feature-syntax", 2026-12-15) are split the same way: FAST_SHARD="i/k" in the fast-shard job, the k
// parts together are every "// ci:fast" file exactly once, balanced by time, and one check still named "feature-syntax"
// (scripts/merge-gate.mjs reads it) is green only when every part is.
const { fastShard, fastTests } = await import('../scripts/run-fast-tests.mjs');
const fy = yml.slice(yml.indexOf('\n  fast-shard:'), yml.indexOf('\n  feature-syntax:'));
const fm = /shard:\s*\[([0-9,\s]+)\]/.exec(fy);
assert.ok(fm, 'tests.yml: the fast-shard job declares its matrix as  shard: [1, 2, ...]');
const fk = fm[1].split(',').map(x => +x.trim()).filter(Boolean).length;
assert.ok(fy.includes('FAST_SHARD: ${{ matrix.shard }}/' + fk), 'tests.yml must pass FAST_SHARD as "<shard>/' + fk + '"');
const fast = fastTests(), fseen = new Map();
for (let i = 1; i <= fk; i++) for (const f of fastShard(i + '/' + fk)) fseen.set(f, (fseen.get(f) || 0) + 1);
assert.deepEqual([...fseen.keys()].sort(), fast, 'the fast parts together must be every ci:fast file');
assert.deepEqual([...fseen.values()].filter(c => c !== 1), [], 'every fast file in exactly one part');
const floads = Array.from({ length: fk }, (_, i) => fastShard((i + 1) + '/' + fk).reduce((s, f) => s + wt(f), 0));
assert.ok(Math.max(...floads) - Math.min(...floads) <= 6, 'fast parts must be balanced by time: ' + floads.join(', '));
const agg = yml.slice(yml.indexOf('\n  feature-syntax:'), yml.indexOf('\n  scope:'));
assert.ok(/needs: fast-shard/.test(agg) && agg.includes('test "${{ needs.fast-shard.result }}" = "success"'), 'one "feature-syntax" check, green only when every part is');

// No file runs twice (2026-12-15, main chat 9): in CI the "tests" shards leave out the ci:fast files (TEST_EXCLUDE_FAST=1),
// which the feature-syntax parts run on every run. The shards (without the fast files) + the fast parts = every test file,
// each exactly once. Locally (no env) the shards still list everything.
const sy = yml.slice(yml.indexOf('\n  tests-shard:'), yml.indexOf('\n  tests:'));
assert.ok(/TEST_EXCLUDE_FAST: '1'/.test(sy), 'the tests shards leave out the fast files (TEST_EXCLUDE_FAST)');
assert.deepEqual(withoutFast(all, false), all, 'without TEST_EXCLUDE_FAST nothing is left out');
const slow = withoutFast(all, true), once = new Map();
for (let i = 1; i <= n; i++) for (const f of shardOf(slow, i + '/' + n)) once.set(f, (once.get(f) || 0) + 1);
for (let i = 1; i <= fk; i++) for (const f of fastShard(i + '/' + fk)) once.set(f, (once.get(f) || 0) + 1);
assert.deepEqual([...once.keys()].sort(), all, 'shards + fast parts = every test file');
assert.deepEqual([...once.entries()].filter(([, c]) => c !== 1), [], 'every test file runs exactly once across the two jobs');
const sloads = shards.map(i => shardOf(slow, i + '/' + n).reduce((s, f) => s + wt(f), 0));
assert.ok(Math.max(...sloads) - Math.min(...sloads) <= 6, 'shards without the fast files still balanced: ' + sloads.join(', '));
console.log('test-shards: OK (' + all.length + ' files: ' + slow.length + ' in ' + n + ' shards + ' + fast.length + ' fast in ' + fk + ' parts, each exactly once)');
