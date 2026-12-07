// For a branch that added a script/stylesheet the old way — a line straight in index.html (and tests/index-assets.txt) —
// this moves each new line into its own file under assets/index/ ("after" = the line just before it, nothing lost) and
// gives index.html and tests/index-assets.txt back their main versions, so the PR only adds files (scripts/build-index.mjs).
//
//   git fetch origin main && git merge origin/main      # the branch must already have the split (assets/index/)
//   node scripts/index-asset-to-file.mjs [--base origin/main]
//   git add assets/index index.html tests/index-assets.txt && git commit -m "index.html: own file"
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { applyImport, OUT, LIST, DIR } from './build-index.mjs';

const root = new URL('..', import.meta.url).pathname;
const i = process.argv.indexOf('--base'), base = i > 0 ? process.argv[i + 1] : 'origin/main';
if (!existsSync(join(root, DIR, '_page.html'))) { console.error('This branch has no ' + DIR + '/ yet: merge origin/main first.'); process.exit(2); }
const plan = applyImport(readFileSync(join(root, OUT), 'utf8'));
if (plan.problems.length) { console.error('Could not convert:\n- ' + plan.problems.join('\n- ')); process.exit(1); }
if (!plan.writes.length) console.log('Nothing to convert: every line of ' + OUT + ' already has its file.');
for (const w of plan.writes) console.log('wrote ' + w.file);
for (const f of [OUT, LIST]) writeFileSync(join(root, f), execFileSync('git', ['show', base + ':' + f], { cwd: root, encoding: 'utf8', maxBuffer: 1 << 28 }));
console.log(OUT + ' and ' + LIST + ' are back to their ' + base + ' versions — commit the new file(s) and these two.');
