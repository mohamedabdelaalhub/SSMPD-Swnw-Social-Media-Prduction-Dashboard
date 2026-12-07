// Rebuilds every GENERATED shared file from its one-file-per-entry sources (docs/NO-MERGE-CONFLICTS.md phase 3), in order:
//   1. assets/js/dashboard-help-data.js           ← assets/help/            (scripts/build-help-data.mjs --write)
//   2. assets/js/dashboard-help-fields.js +
//      docs/dashboard-help-fields.json            ← help data + every screen's field labels (scripts/build-dashboard-help.py)
//   3. docs/OWNER-DECISIONS.md                    ← docs/owner-decisions/   (scripts/build-owner-decisions.mjs --write)
//   4. index.html + tests/index-assets.txt        ← assets/index/           (scripts/build-index.mjs --write)
// Run by CI before the tests (tests.yml, fast-lane.yml) and by "Stamp versions" after every merge to main (before the
// ?v= / help version stamps). Run it locally to see your change in the screens and tests — but never commit these files
// (scripts/generated-guard.mjs fails the PR). Stops at the first failure (e.g. a source-less entry that would be lost).
import { spawnSync } from 'node:child_process';

const root = new URL('..', import.meta.url).pathname;
const steps = [
  [process.execPath, ['scripts/build-help-data.mjs', '--write']],
  ['python3', ['scripts/build-dashboard-help.py']],
  [process.execPath, ['scripts/build-owner-decisions.mjs', '--write']],
  [process.execPath, ['scripts/build-index.mjs', '--write']],
];
for (const [cmd, args] of steps) {
  const r = spawnSync(cmd, args, { cwd: root, stdio: 'inherit' });
  if (r.status !== 0) { console.error('build-generated: failed at ' + args[0]); process.exit(r.status || 1); }
}
console.log('build-generated: OK');
