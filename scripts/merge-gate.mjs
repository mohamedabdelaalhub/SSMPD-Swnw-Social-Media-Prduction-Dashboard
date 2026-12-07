// «الدمج التلقائي» (owner 2026-12-07: «فعّل الدمج التلقائي»). docs/MERGE-GATE.md.
//
// This script never merges. It posts ONE commit status, context "merge-gate", on a PR's head commit. A ruleset on main
// requires that status; the main chat (the merge queue) turns on GitHub auto-merge for a PR it has checked, and GitHub
// merges once the status is green. The merge is made under the main chat's identity (not GITHUB_TOKEN), so the push to
// main still starts «Stamp versions».
//
// green («success») only when ALL of these hold on the PR's CURRENT head (the same rules the queue used by hand,
// docs/FAST-LANE.md «طابور الدمج»):
//   1. label automerge-<first 7 of head sha>: put by the main chat after its review. A new push = a new sha = no match
//      → pending again, so nothing pushed after the review can merge without a new review;
//   2. a PR that changes the database (supabase/**/*.sql or any migrations/ folder) also needs migration-applied-<sha7>:
//      the main chat applies the migration on the live server first, then labels;
//   3. the tests: feature-syntax = success, and either
//        fast lane: fast-lane-tests = success and no open issue labelled main-red, or
//        normal:    tests = success;
//      a check still queued/running = pending; a failed one = failure (unless the other lane is green, FAST-LANE.md rule 3).
//
//   node scripts/merge-gate.mjs --pr <n> | --sha <sha> | --all     (CI: .github/workflows/merge-gate.yml)
//   GITHUB_TOKEN, GITHUB_REPOSITORY from the workflow. --dry-run prints the decision without posting it.

export const CONTEXT = 'merge-gate';
export const DB_CHANGE = /^supabase\/.*\.sql$|(^|\/)migrations\//;

const latest = (checks, name) => checks.filter(c => c.name === name).sort((a, b) => b.id - a.id)[0];
const state = c => !c ? 'missing' : c.status !== 'completed' ? 'running' : c.conclusion;

// Pure decision (tested by tests/merge-gate.mjs). checks: [{ id, name, status, conclusion }] on headSha.
export function decide({ headSha, labels, files, checks, mainRedOpen }) {
  const sha7 = String(headSha).slice(0, 7);
  const has = l => labels.includes(l);
  if (!has('automerge-' + sha7)) return { state: 'pending', description: 'waiting for the main chat: label automerge-' + sha7 };
  if (files.some(f => DB_CHANGE.test(f)) && !has('migration-applied-' + sha7))
    return { state: 'pending', description: 'database change: waiting for label migration-applied-' + sha7 };
  const syntax = state(latest(checks, 'feature-syntax'));
  const fast = state(latest(checks, 'fast-lane-tests'));
  const full = state(latest(checks, 'tests'));
  const bad = x => x === 'failure' || x === 'cancelled' || x === 'timed_out' || x === 'action_required';
  if (bad(syntax)) return { state: 'failure', description: 'feature-syntax: ' + syntax };
  const fastOk = fast === 'success' && !mainRedOpen, fullOk = full === 'success';
  if (syntax === 'success' && (fastOk || fullOk)) return { state: 'success', description: 'ready: ' + (fullOk ? 'tests' : 'fast lane') + ' + feature-syntax green on ' + sha7 };
  // the full suite failed and the fast lane cannot save it (not fast, failed, or closed by an open main-red issue)
  if (bad(full) && !fastOk && fast !== 'running') return { state: 'failure', description: 'tests: ' + full + (fast === 'success' ? ' (fast lane closed: main-red issue open)' : '') };
  return { state: 'pending', description: 'waiting for checks: feature-syntax ' + syntax + (fast === 'skipped' || fast === 'missing' ? '' : ', fast-lane-tests ' + fast) + ', tests ' + full + (fast === 'success' && mainRedOpen ? ' (fast lane closed: main-red issue open)' : '') };
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const repo = process.env.GITHUB_REPOSITORY, token = process.env.GITHUB_TOKEN;
  if (!repo || !token) { console.error('GITHUB_REPOSITORY and GITHUB_TOKEN are required'); process.exit(2); }
  const api = async (path, init = {}) => {
    const r = await fetch('https://api.github.com/repos/' + repo + path, { ...init, headers: { authorization: 'Bearer ' + token, accept: 'application/vnd.github+json', 'x-github-api-version': '2022-11-28', ...(init.headers || {}) } });
    if (!r.ok) throw new Error((init.method || 'GET') + ' ' + path + ' → ' + r.status + ' ' + (await r.text()).slice(0, 300));
    return r.json();
  };
  const pages = async path => { const out = []; for (let p = 1; p < 30; p++) { const b = await api(path + (path.includes('?') ? '&' : '?') + 'per_page=100&page=' + p); const rows = Array.isArray(b) ? b : b.check_runs || []; out.push(...rows); if (rows.length < 100) break; } return out; };
  const arg = n => { const i = process.argv.indexOf(n); return i >= 0 ? process.argv[i + 1] : null; };
  const dry = process.argv.includes('--dry-run');
  let prs = [];
  if (arg('--pr')) prs = [await api('/pulls/' + arg('--pr'))];
  else if (arg('--sha')) prs = (await pages('/pulls?state=open')).filter(p => p.head.sha === arg('--sha'));
  else if (process.argv.includes('--all')) prs = (await pages('/pulls?state=open')).filter(p => p.labels.some(l => /^automerge-/.test(l.name)));
  else { console.error('usage: node scripts/merge-gate.mjs --pr <n> | --sha <sha> | --all [--dry-run]'); process.exit(2); }
  const mainRedOpen = (await api('/issues?labels=main-red&state=open&per_page=1')).length > 0;
  for (const pr of prs) {
    if (pr.state !== 'open') { console.log('#' + pr.number + ': not open'); continue; }
    if (pr.head.repo?.full_name !== repo) { console.log('#' + pr.number + ': from a fork, never auto-merged'); continue; }
    const headSha = pr.head.sha;
    const files = (await pages('/pulls/' + pr.number + '/files')).map(f => f.filename);
    const checks = await pages('/commits/' + headSha + '/check-runs');
    const d = decide({ headSha, labels: pr.labels.map(l => l.name), files, checks, mainRedOpen });
    console.log('#' + pr.number + ' ' + headSha.slice(0, 7) + ': ' + d.state + ' — ' + d.description);
    if (!dry) await api('/statuses/' + headSha, { method: 'POST', body: JSON.stringify({ state: d.state, context: CONTEXT, description: d.description.slice(0, 140) }) });
  }
}
