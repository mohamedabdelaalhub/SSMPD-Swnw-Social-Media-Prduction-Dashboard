// For a branch that added (or changed) owner decisions the old way — straight in docs/OWNER-DECISIONS.md — this moves them
// into their own files under docs/owner-decisions/<section>/ (same place, nothing lost) and gives OWNER-DECISIONS.md back
// its main version, so the PR only adds files and no longer conflicts (docs/NO-MERGE-CONFLICTS.md phase 3).
//
//   git fetch origin main && git merge origin/main      # the branch must already have the split (docs/owner-decisions/)
//   node scripts/owner-decision-to-file.mjs [--base origin/main]
//   git add docs/owner-decisions docs/OWNER-DECISIONS.md && git commit -m "Owner decision: own file"
//
// After the merge, "Stamp versions" rebuilds OWNER-DECISIONS.md with the decision in the same place.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { applyImport, OUT, DIR } from './build-owner-decisions.mjs';

const root = new URL('..', import.meta.url).pathname;
const i = process.argv.indexOf('--base'), base = i > 0 ? process.argv[i + 1] : 'origin/main';
if (!existsSync(join(root, DIR, '_header.md'))) { console.error('This branch has no ' + DIR + '/ yet: merge origin/main first.'); process.exit(2); }
const text = readFileSync(join(root, OUT), 'utf8');
const plan = applyImport(text);
if (plan.problems.length) { console.error('Could not convert:\n- ' + plan.problems.join('\n- ')); process.exit(1); }
if (!plan.writes.length) console.log('Nothing to convert: every decision in ' + OUT + ' already has its file.');
for (const w of plan.writes) console.log('wrote ' + w.file);
const mainVersion = execFileSync('git', ['show', base + ':' + OUT], { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 /* the generated file passed 1 MiB (Node's default) */ });
writeFileSync(join(root, OUT), mainVersion);
console.log(OUT + ' is back to its ' + base + ' version — commit the new file(s) and this file.');
