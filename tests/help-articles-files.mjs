// ci:fast
// Help articles are one file each (assets/help/articles/<id>.json, field entries in assets/help/fields/); the shared
// assets/js/dashboard-help-data.js is GENERATED from them (scripts/build-help-data.mjs) — after merge by "Stamp versions",
// and in CI before the tests. A PR never edits the generated file (scripts/generated-guard.mjs), so parallel PRs never
// conflict on it. This keeps: every article/field in the generated file has its source file, the build is the file on
// main byte for byte, a new article lands after the last one of its tab (CLAUDE.md rule 13, now automatic), a direct edit
// fails with the new way and is never dropped by --write, and the workflows rebuild it.
import assert from 'node:assert/strict';
import { readFileSync, mkdtempSync, cpSync, writeFileSync, mkdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { sources, build, check, order, versionOf, OUT, SRC } from '../scripts/build-help-data.mjs';
import { GENERATED, offenders } from '../scripts/generated-guard.mjs';

const root = new URL('..', import.meta.url).pathname;
const src = sources(), onDisk = readFileSync(root + OUT, 'utf8');
assert.deepEqual(check(onDisk, src), [], 'every help article / field entry in ' + OUT + ' has its own file');
assert.ok(src.articles.length >= 328 && src.fields.length >= 69, 'all articles and field entries of 2026-12-04 are there (rule 11)');
const fresh = src.articles.filter(a => !/^\d{4}-/.test(a.name)).length + src.fields.filter(f => !/^\d{4}-/.test(f.name)).length;
if (!fresh) assert.equal(build(src, versionOf(onDisk)), onDisk, OUT + ' is exactly the build of ' + SRC + '/ (node scripts/build-help-data.mjs --write)');

// rule 13, automatic: a new article goes right after the last article of its tab; a new tab goes at the end
const mk = (id, tab) => ({ name: id + '.json', file: SRC + '/articles/' + id + '.json', obj: { id, tab }, text: JSON.stringify({ id, tab }, null, 2) + '\n' });
const L = (n, id, tab) => ({ name: String(n).padStart(4, '0') + '-' + id + '.json', obj: { id, tab }, text: '' });
const ord = order([L(1, 'a1', 'A'), L(2, 'b1', 'B'), L(3, 'a2', 'A'), L(4, 'c1', 'C'), mk('a-new', 'A'), mk('a-next', 'A'), mk('z-new', 'Z')]).map(a => a.obj.id);   // sources() gives new files sorted by name
assert.deepEqual(ord, ['a1', 'b1', 'a2', 'a-new', 'a-next', 'c1', 'z-new']);
assert.throws(() => order([L(1, 'a1', 'A'), { ...mk('x', 'A'), name: 'other-name.json' }]), /named after its id/);
assert.throws(() => order([L(1, 'a1', 'A'), mk('a1', 'A')]), /duplicate help article id/);

// a direct edit of the generated file: --check names it, --write refuses (nothing is lost)
const direct = onDisk.replace('  "articles": [\n', '  "articles": [\n    {\n      "id": "written-in-the-big-file",\n      "tab": "x"\n    },\n');
const p = check(direct, src);
assert.equal(p.length, 1); assert.match(p[0], /assets\/help\/articles\/written-in-the-big-file\.json/);
{
  const t = mkdtempSync(tmpdir() + '/help-');
  for (const d of ['scripts', SRC]) cpSync(root + d, t + '/' + d, { recursive: true });
  mkdirSync(t + '/assets/js', { recursive: true }); writeFileSync(t + '/' + OUT, direct);
  let refused = false;
  try { execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' }); } catch (e) { refused = /would be lost/.test(String(e.stderr)); }
  assert.ok(refused, '--write refuses while an entry has no file'); assert.equal(readFileSync(t + '/' + OUT, 'utf8'), direct, 'left untouched');
  // and a NEW source file is picked up by --write, canonically formatted, right after its tab
  writeFileSync(t + '/' + OUT, onDisk);
  const first = src.articles[0].obj;
  writeFileSync(t + '/' + SRC + '/articles/zz-test-new.json', JSON.stringify({ id: 'zz-test-new', title: 'جديد', tab: first.tab, steps: [] }));
  execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' });
  const ctx = {}; new Function('window', readFileSync(t + '/' + OUT, 'utf8'))(ctx);
  const ids = ctx.SSMPDHelpData.articles.map(a => a.id), tabs = ctx.SSMPDHelpData.articles.map(a => a.tab);
  assert.equal(ids.indexOf('zz-test-new'), tabs.lastIndexOf(first.tab), 'the new article is the last of its tab');
  assert.equal(ctx.SSMPDHelpData.version, versionOf(onDisk), '--write keeps the version (stamped after merge)');
  assert.ok(readFileSync(t + '/' + OUT, 'utf8').includes('    {\n      "id": "zz-test-new",\n      "title": "جديد",'), 'new files are written as 2-space JSON like the rest');
}

// the guard and the workflows
assert.deepEqual(offenders(['assets/help/articles/x.json', 'docs/owner-decisions/02-work-and-accounts/2026-12-05-x.md', 'tests/a.cjs']), []);
assert.deepEqual(offenders(['assets/js/dashboard-help-data.js', 'assets/js/dashboard-help-fields.js', 'docs/dashboard-help-fields.json', 'docs/OWNER-DECISIONS.md']), Object.keys(GENERATED));
const tests = readFileSync(root + '.github/workflows/tests.yml', 'utf8'), fast = readFileSync(root + '.github/workflows/fast-lane.yml', 'utf8');
const stamp = readFileSync(root + '.github/workflows/stamp-versions.yml', 'utf8');
assert.equal((tests.match(/node scripts\/build-generated\.mjs/g) || []).length, 2, 'feature-syntax and every shard rebuild the generated files before testing');
assert.ok(tests.includes('node scripts/generated-guard.mjs --base') && fast.includes('node scripts/generated-guard.mjs --base') && fast.includes('node scripts/build-generated.mjs'));
assert.ok(stamp.indexOf('node scripts/build-generated.mjs') > 0 && stamp.indexOf('node scripts/build-generated.mjs') < stamp.indexOf('python3 scripts/stamp-versions.py'), 'rebuilt after merge, before the version stamp');
const gen = readFileSync(root + 'scripts/build-generated.mjs', 'utf8');
assert.ok(gen.indexOf('build-help-data.mjs') < gen.indexOf('build-dashboard-help.py') && gen.indexOf('build-dashboard-help.py') < gen.indexOf('build-owner-decisions.mjs'), 'help data first (the fields build reads it), then fields, then owner decisions');
console.log('help-articles-files: OK (' + src.articles.length + ' articles, ' + src.fields.length + ' field entries)');
