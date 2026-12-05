// Files that are GENERATED after merge (docs/NO-MERGE-CONFLICTS.md phase 3) must not be changed by a PR: a PR adds its own
// source file instead, so parallel PRs never edit the same lines. CI runs this on every PR (tests.yml "scope" job and
// fast-lane.yml "fast-lane-tests"):
//
//   node scripts/generated-guard.mjs --base origin/main
//
// The Stamp versions workflow (github-actions[bot], straight on main) is the only writer of these files.
import { execFileSync } from 'node:child_process';

export const GENERATED = {
  'assets/js/dashboard-help-data.js': 'add/edit ONE file per article in assets/help/articles/<id>.json (or per field entry in assets/help/fields/) — node scripts/build-help-data.mjs --write rebuilds it locally for testing',
  'assets/js/dashboard-help-fields.js': 'it is rebuilt from the screens\' field labels and the help sources (python3 scripts/build-dashboard-help.py) — explain a new field in assets/help/fields/ or with a rule in scripts/build-dashboard-help.py',
  'docs/dashboard-help-fields.json': 'same as assets/js/dashboard-help-fields.js (python3 scripts/build-dashboard-help.py writes both)',
  'docs/OWNER-DECISIONS.md': 'add a NEW file docs/owner-decisions/<NN>-<section>/YYYY-MM-DD-<slug>.md (edit the decision\'s own file to change it)',
};

export function offenders(changed) {
  return changed.filter(f => Object.prototype.hasOwnProperty.call(GENERATED, f));
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const i = process.argv.indexOf('--base');
  if (i < 0 || !process.argv[i + 1]) { console.error('usage: node scripts/generated-guard.mjs --base <git-ref>'); process.exit(2); }
  const changed = execFileSync('git', ['diff', '--name-only', process.argv[i + 1] + '...HEAD'], { encoding: 'utf8' }).split('\n').filter(Boolean);
  const bad = offenders(changed);
  if (bad.length) {
    console.error('This PR changes generated file(s) — they are rebuilt after merge, so editing them makes the next PRs conflict:');
    for (const f of bad) console.error(`  - ${f}: ${GENERATED[f]}\n    undo it with: git checkout origin/main -- ${f}`);
    process.exit(1);
  }
  console.log('generated-guard: OK (no generated file changed: ' + Object.keys(GENERATED).join(', ') + ')');
}
