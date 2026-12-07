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
  'index.html': 'add ONE file assets/index/<file name>.json per new script/stylesheet: {"src": "assets/js/…/x.js", "after": "<name of the line it loads after>.js"} (docs/NO-MERGE-CONFLICTS.md) — node scripts/build-index.mjs --write rebuilds index.html locally for testing',
  'tests/index-assets.txt': 'it is rebuilt from assets/index/ with index.html (node scripts/build-index.mjs --write)',
};

// A PR opened BEFORE a file was split still edits it the old way; that is fine (the edit is imported into its own source
// file after merge, nothing lost). Only a PR whose merge-base already has the split must use the source files.
export const SPLIT_MARKER = {
  'assets/js/dashboard-help-data.js': 'assets/help/_head.js',
  'assets/js/dashboard-help-fields.js': 'scripts/build-generated.mjs',
  'docs/dashboard-help-fields.json': 'scripts/build-generated.mjs',
  'docs/OWNER-DECISIONS.md': 'docs/owner-decisions/_header.md',
  'index.html': 'assets/index/_page.html',
  'tests/index-assets.txt': 'assets/index/_page.html',
};
export function offenders(changed, hasMarkerAtBase = () => true) {
  return changed.filter(f => Object.prototype.hasOwnProperty.call(GENERATED, f) && hasMarkerAtBase(SPLIT_MARKER[f]));
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const i = process.argv.indexOf('--base');
  if (i < 0 || !process.argv[i + 1]) { console.error('usage: node scripts/generated-guard.mjs --base <git-ref>'); process.exit(2); }
  const changed = execFileSync('git', ['diff', '--name-only', process.argv[i + 1] + '...HEAD'], { encoding: 'utf8', maxBuffer: 1 << 28 }).split('\n').filter(Boolean);
  const mb = execFileSync('git', ['merge-base', process.argv[i + 1], 'HEAD'], { encoding: 'utf8' }).trim();
  const atBase = marker => { if (!marker) return true; try { execFileSync('git', ['cat-file', '-e', mb + ':' + marker], { stdio: 'ignore' }); return true; } catch { return false; } };
  const old = changed.filter(f => GENERATED[f] && !atBase(SPLIT_MARKER[f]));
  for (const f of old) console.log(`generated-guard: ${f} changed by a PR opened before its split — fine, it is imported into its own source file after merge`);
  const bad = offenders(changed, atBase);
  if (bad.length) {
    console.error('This PR changes generated file(s) — they are rebuilt after merge, so editing them makes the next PRs conflict:');
    for (const f of bad) console.error(`  - ${f}: ${GENERATED[f]}\n    undo it with: git checkout origin/main -- ${f}`);
    process.exit(1);
  }
  console.log('generated-guard: OK (no generated file changed: ' + Object.keys(GENERATED).join(', ') + ')');
}
