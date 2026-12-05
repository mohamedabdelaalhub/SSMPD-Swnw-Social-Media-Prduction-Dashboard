// For a branch that added or changed help articles / field entries the old way — straight in
// assets/js/dashboard-help-data.js — this moves them into their own files under assets/help/ (same place, nothing lost)
// and gives dashboard-help-data.js back its main version, so the PR only adds files (docs/NO-MERGE-CONFLICTS.md phase 3).
//
//   git fetch origin main && git merge origin/main      # the branch must already have the split (assets/help/)
//   node scripts/help-article-to-file.mjs [--base origin/main]
//   git add assets/help assets/js/dashboard-help-data.js && git commit -m "Help: own file"
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { applyImport, OUT, SRC } from './build-help-data.mjs';

const root = new URL('..', import.meta.url).pathname;
const i = process.argv.indexOf('--base'), base = i > 0 ? process.argv[i + 1] : 'origin/main';
if (!existsSync(join(root, SRC, '_head.js'))) { console.error('This branch has no ' + SRC + '/ yet: merge origin/main first.'); process.exit(2); }
const plan = applyImport(readFileSync(join(root, OUT), 'utf8'));
if (plan.problems.length) { console.error('Could not convert:\n- ' + plan.problems.join('\n- ')); process.exit(1); }
if (!plan.writes.length) console.log('Nothing to convert: every entry in ' + OUT + ' already has its file.');
for (const w of plan.writes) console.log('wrote ' + w.file);
writeFileSync(join(root, OUT), execFileSync('git', ['show', base + ':' + OUT], { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 /* the generated file passed 1 MiB (Node's default) */ }));
console.log(OUT + ' is back to its ' + base + ' version — commit the new file(s) and this file.');
