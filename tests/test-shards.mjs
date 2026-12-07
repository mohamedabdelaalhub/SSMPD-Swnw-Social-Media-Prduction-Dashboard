// ci:fast
// The CI "tests" job runs the full suite split into parallel shards (TEST_SHARD="i/n", see scripts/run-tests.mjs and
// .github/workflows/tests.yml). This proves the split never drops or duplicates a test (owner rule 11): for the shard
// count used in tests.yml, the shards together are exactly the full list, each file in exactly one shard.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { shardOf, allTestFiles, weightOf } from '../scripts/run-tests.mjs';

const yml = readFileSync(new URL('../.github/workflows/tests.yml', import.meta.url), 'utf8');
const m = /shard:\s*\[([0-9,\s]+)\]/.exec(yml);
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
console.log('test-shards: OK (' + all.length + ' files in ' + n + ' shards)');
