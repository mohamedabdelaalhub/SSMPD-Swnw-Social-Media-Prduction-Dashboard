// ci:fast
// The merge gate (scripts/merge-gate.mjs, docs/MERGE-GATE.md): green only for the head the main chat labelled, with the
// same test rules the queue used by hand (docs/FAST-LANE.md «طابور الدمج»); and the workflow can never run a PR's code.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { decide, DB_CHANGE, CONTEXT } from '../scripts/merge-gate.mjs';

const sha = 'abcdef0123456789abcdef0123456789abcdef01', L = 'automerge-abcdef0';
let id = 0;
const ck = (name, status, conclusion) => ({ id: ++id, name, status, conclusion });
const ok = (n) => ck(n, 'completed', 'success'), bad = (n) => ck(n, 'completed', 'failure'), run = (n) => ck(n, 'in_progress', null);
const skip = (n) => ck(n, 'completed', 'skipped');
const d = (o) => decide({ headSha: sha, labels: [L], files: ['assets/js/x.js'], checks: [], mainRedOpen: false, ...o });

// 1. the label for THIS head
assert.equal(d({ labels: [], checks: [ok('tests'), ok('feature-syntax')] }).state, 'pending', 'no label → never green');
assert.equal(d({ labels: ['automerge-1234567'], checks: [ok('tests'), ok('feature-syntax')] }).state, 'pending', 'a label for an older head does not count');
assert.equal(d({ checks: [ok('tests'), ok('feature-syntax')] }).state, 'success');
// 2. database changes wait for the main chat to apply them
for (const f of ['supabase/migrations/20261207000000_x.sql', 'supabase/setup.sql', 'server/migrations/001.sql']) assert.ok(DB_CHANGE.test(f), f);
assert.ok(!DB_CHANGE.test('tests/x-live-rollback.sql') && !DB_CHANGE.test('assets/js/migrations-view.js'.replace('migrations-', 'mig-')));
const mig = { files: ['supabase/migrations/20261207000000_x.sql'], checks: [ok('tests'), ok('feature-syntax')] };
assert.equal(d(mig).state, 'pending');
assert.equal(d({ ...mig, labels: [L, 'migration-applied-abcdef0'] }).state, 'success');
assert.equal(d({ ...mig, labels: [L, 'migration-applied-1234567'] }).state, 'pending', 'applied label for another head');
// 3. tests: normal lane
assert.equal(d({ checks: [ok('tests'), run('feature-syntax')] }).state, 'pending');
assert.equal(d({ checks: [run('tests'), ok('feature-syntax'), skip('fast-lane-tests')] }).state, 'pending');
assert.equal(d({ checks: [bad('tests'), ok('feature-syntax'), skip('fast-lane-tests')] }).state, 'failure');
assert.equal(d({ checks: [ok('tests'), bad('feature-syntax')] }).state, 'failure');
// fast lane: green without the shards, closed while main is red
assert.equal(d({ checks: [run('tests'), ok('feature-syntax'), ok('fast-lane-tests')] }).state, 'success');
assert.equal(d({ checks: [run('tests'), ok('feature-syntax'), ok('fast-lane-tests')], mainRedOpen: true }).state, 'pending');
assert.equal(d({ checks: [ok('tests'), ok('feature-syntax'), ok('fast-lane-tests')], mainRedOpen: true }).state, 'success', 'normal lane still works');
assert.equal(d({ checks: [bad('tests'), ok('feature-syntax'), ok('fast-lane-tests')], mainRedOpen: true }).state, 'failure');
// FAST-LANE.md rule 3: fast-lane-tests failed → only the normal lane can make it ready
assert.equal(d({ checks: [run('tests'), ok('feature-syntax'), bad('fast-lane-tests')] }).state, 'pending');
assert.equal(d({ checks: [ok('tests'), ok('feature-syntax'), bad('fast-lane-tests')] }).state, 'success');
// a re-run: the latest run of a check counts
assert.equal(d({ checks: [bad('tests'), ok('feature-syntax'), ok('tests')] }).state, 'success');
assert.equal(d({ checks: [ok('tests'), ok('feature-syntax'), run('tests')] }).state, 'pending');
assert.ok(d({}).description.length <= 140);

// the workflow: runs main's copy only, never merges, posts the status the ruleset requires
const yml = readFileSync(new URL('../.github/workflows/merge-gate.yml', import.meta.url), 'utf8');
assert.ok(!/^\s+pull_request(_target)?:/m.test(yml), 'no pull_request / pull_request_target: only events that run main\'s copy (pull_request_target is blocked on public repos)');
assert.ok(/workflows: \[Tests, Fast lane, Merge gate trigger\]/.test(yml), 'woken by the tests and by label / push events (through the trigger workflow)');
const trig = readFileSync(new URL('../.github/workflows/merge-gate-trigger.yml', import.meta.url), 'utf8');
assert.ok(/^name: Merge gate trigger$/m.test(trig) && /permissions: \{\}/.test(trig), 'the trigger has no permissions');
assert.ok(!/uses:|checkout|GITHUB_TOKEN|statuses/.test(trig), 'the trigger runs nothing: it only finishes');
assert.ok(/types: \[opened, reopened, synchronize, labeled, unlabeled\]/.test(trig));
assert.ok(/ref: \$\{\{ github\.event\.repository\.default_branch \}\}/.test(yml), 'checks out main only');
assert.ok(!/head\.sha|head_ref|pull_request\.head/.test(yml.replace(/workflow_run\.head_sha/g, '')), 'never checks out PR code');
assert.ok(!/merge_method|pulls\/[^\s]*\/merge|gh pr merge|contents: write/.test(yml), 'the workflow never merges');
assert.ok(/statuses: write/.test(yml));
const rs = JSON.parse(readFileSync(new URL('../docs/merge-gate-ruleset.json', import.meta.url), 'utf8'));
const req = rs.rules.find(r => r.type === 'required_status_checks');
assert.deepEqual(req.parameters.required_status_checks.map(c => c.context), [CONTEXT]);
assert.deepEqual(rs.conditions.ref_name.include, ['~DEFAULT_BRANCH']);
const by = Object.fromEntries(rs.bypass_actors.map(a => [a.actor_type + ':' + a.actor_id, a.bypass_mode]));
assert.deepEqual(by, { 'RepositoryRole:5': 'pull_request', 'Integration:15368': 'always' },
  'bypass: admin (owner + main chat) for emergencies, on a PR only; GitHub Actions so «Stamp versions» can push its commit to main');
assert.equal(rs.rules.length, 1, 'only the required status: nothing else about main changes');
console.log('merge-gate: OK');
const script = readFileSync(new URL('../scripts/merge-gate.mjs', import.meta.url), 'utf8');
assert.ok(!/'\/merge'|auto_merge|merge_method|method: 'PUT'/.test(script), 'the script only reads and posts a status');
assert.equal((script.match(/method: 'POST'/g) || []).length, 1, 'one write: the status');
