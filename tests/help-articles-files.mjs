// ci:fast
// Help articles are one file each (assets/help/articles/<id>.json, field entries in assets/help/fields/); the shared
// assets/js/dashboard-help-data.js is GENERATED from them (scripts/build-help-data.mjs) — after merge by "Stamp versions",
// and in CI before the tests. A PR never edits the generated file (scripts/generated-guard.mjs), so parallel PRs never
// conflict on it. This keeps: every article/field in the generated file has its source file, the build is the file on
// main byte for byte, a new article lands after the last one of its tab (CLAUDE.md rule 13, now automatic), a direct edit
// fails with the new way and is never dropped by --write, and the workflows rebuild it.
import assert from 'node:assert/strict';
import { readFileSync, mkdtempSync, cpSync, writeFileSync, mkdirSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { rmSync } from 'node:fs';
const made = [];   // temp copies, removed when the test ends (they used to pile up in /tmp)
process.on('exit', () => { for (const d of made) try { rmSync(d, { recursive: true, force: true }); } catch {} });
import { execFileSync } from 'node:child_process';
import { sources, build, check, order, versionOf, importPlan, OUT, SRC } from '../scripts/build-help-data.mjs';
import { GENERATED, offenders, SPLIT_MARKER } from '../scripts/generated-guard.mjs';

const root = new URL('..', import.meta.url).pathname;
const src = sources(), onDisk = readFileSync(root + OUT, 'utf8');
assert.deepEqual(check(onDisk, src), [], 'every help article / field entry in ' + OUT + ' has its own file, or can be imported into one');
assert.ok(src.articles.length >= 328 && src.fields.length >= 69, 'all articles and field entries of 2026-12-04 are there (rule 11)');
const fresh = src.articles.filter(a => !/^\d{4}-/.test(a.name)).length + src.fields.filter(f => !/^\d{4}-/.test(f.name)).length;
const pendingImport = importPlan(onDisk, src).writes.length;   // entries written the old way by open PRs: imported after merge
if (!fresh && !pendingImport) assert.equal(build(src, versionOf(onDisk)), onDisk, OUT + ' is exactly the build of ' + SRC + '/ (node scripts/build-help-data.mjs --write)');

// rule 13, automatic: a new article goes right after the last article of its tab; a new tab goes at the end
const mk = (id, tab) => ({ name: id + '.json', file: SRC + '/articles/' + id + '.json', obj: { id, tab }, text: JSON.stringify({ id, tab }, null, 2) + '\n' });
const L = (n, id, tab) => ({ name: String(n).padStart(4, '0') + '-' + id + '.json', obj: { id, tab }, text: '' });
const ord = order([L(1, 'a1', 'A'), L(2, 'b1', 'B'), L(3, 'a2', 'A'), L(4, 'c1', 'C'), mk('a-new', 'A'), mk('a-next', 'A'), mk('z-new', 'Z')]).map(a => a.obj.id);   // sources() gives new files sorted by name
assert.deepEqual(ord, ['a1', 'b1', 'a2', 'a-new', 'a-next', 'c1', 'z-new']);
assert.throws(() => order([L(1, 'a1', 'A'), { ...mk('x', 'A'), name: 'other-name.json' }]), /named after its id/);
assert.throws(() => order([L(1, 'a1', 'A'), mk('a1', 'A')]), /duplicate help article id/);

// An entry written straight into the generated file (old-style PR, before or after the split) is IMPORTED into its own
// file at the same place — never lost (rule 11), open PRs keep working. A removed entry is refused (nothing written).
const tmpRepo = () => { const t = mkdtempSync(tmpdir() + '/help-'); made.push(t); for (const d of ['scripts', SRC]) cpSync(root + d, t + '/' + d, { recursive: true }); mkdirSync(t + '/assets/js', { recursive: true }); return t; };
const a2 = src.articles[1], a3 = src.articles[2], f2 = src.fields[1];
const blk = o => JSON.stringify(o, null, 2).split('\n').map(l => '    ' + l).join('\n');
const raw = x => x.text.replace(/\n$/, '').split('\n').map(l => '    ' + l).join('\n');   // as the entry sits in the file
const cases = {
  'new article in the middle': onDisk.replace(raw(a3) + ',\n', blk({ id: 'written-in-the-big-file', title: 'مقالة', tab: a2.obj.tab, steps: [] }) + ',\n' + raw(a3) + ',\n'),
  'edited article': onDisk.replace(raw(a2), raw(a2).replace(JSON.stringify(a2.obj.title), JSON.stringify('عنوان متعدّل في الملف الكبير'))),
  'new field entry': onDisk.replace(raw(f2), blk({ match: 'خانة جديدة', title: 'خانة جديدة', text: 'شرح', article: f2.obj.article }) + ',\n' + raw(f2)),
};
for (const [k, text] of Object.entries(cases)) {
  assert.notEqual(text, onDisk, k);
  assert.deepEqual(check(text, src), [], k + ': CI does not fail an importable direct edit');
  const t = tmpRepo(); writeFileSync(t + '/' + OUT, text);
  const out = execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { encoding: 'utf8' });
  assert.match(out, /imported an entry/, k);
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), text, k + ': rebuilt with the entry in the same place, byte for byte');
}
{
  const removed = onDisk.replace(raw(a3) + ',\n', '');
  assert.match(check(removed, src)[0], /rule 11/);
  const t = tmpRepo(); writeFileSync(t + '/' + OUT, removed);
  let refused = false;
  try { execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' }); } catch (e) { refused = /NOT rebuilding/.test(String(e.stderr)); }
  assert.ok(refused, '--write refuses when an article was removed'); assert.equal(readFileSync(t + '/' + OUT, 'utf8'), removed, 'left untouched');
}
// the chats' converter: a branch's added article → its own file, dashboard-help-data.js back to main; the rebuild matches
{
  const t = tmpRepo();
  const g = (...x) => execFileSync('git', x, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
  writeFileSync(t + '/' + OUT, onDisk); g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base');
  writeFileSync(t + '/' + OUT, cases['new article in the middle']);
  const out = execFileSync(process.execPath, [t + '/scripts/help-article-to-file.mjs', '--base', 'main'], { encoding: 'utf8' });
  assert.match(out, /wrote assets\/help\/articles\/.*~01-written-in-the-big-file\.json/);
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), onDisk, 'back to main');
  execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' });
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), cases['new article in the middle'], 'after the merge the rebuild puts it exactly where the PR wrote it');
}
{
  const t = tmpRepo();
  // and a NEW source file is picked up by --write, canonically formatted, right after its tab
  writeFileSync(t + '/' + OUT, onDisk);
  const first = src.articles[0].obj;
  writeFileSync(t + '/' + SRC + '/articles/zz-test-new.json', JSON.stringify({ id: 'zz-test-new', title: 'جديد', tab: first.tab, steps: [] }));
  execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' });
  const ctx = {}; new Function('window', readFileSync(t + '/' + OUT, 'utf8'))(ctx);
  const ids = ctx.SSMPDHelpData.articles.map(a => a.id), tabs = ctx.SSMPDHelpData.articles.map(a => a.tab);
  // right after the last article of its tab — or after other new files of that tab that sort before it (real new
  // articles a later PR adds), so the expected place comes from order() over the real files, not from a fixed name
  const want = order(sources(t).articles).map(a => a.obj.id);
  assert.deepEqual(ids, want, 'the generated order is order() of the files');
  const legacyLast = Math.max(...src.articles.filter(a => /^\d{4}-/.test(a.name) && a.obj.tab === first.tab).map(a => want.indexOf(a.obj.id)));
  assert.ok(ids.indexOf('zz-test-new') > legacyLast, 'the new article comes after the articles of its tab');
  assert.ok(ids.slice(legacyLast + 1, ids.indexOf('zz-test-new') + 1).every(id => tabs[ids.indexOf(id)] === first.tab), 'and right after them (only its tab in between)');
  assert.equal(ctx.SSMPDHelpData.version, versionOf(onDisk), '--write keeps the version (stamped after merge)');
  assert.ok(readFileSync(t + '/' + OUT, 'utf8').includes('    {\n      "id": "zz-test-new",\n      "title": "جديد",'), 'new files are written as 2-space JSON like the rest');
}

// an article added BEFORE one an earlier import already put right after the same file (main 2026-12-05): its file must
// still sort between them — "<prev>~00~01-<id>.json", not "<prev>~02-<id>.json".
{
  const t = tmpRepo(); writeFileSync(t + '/' + OUT, onDisk);
  const stem = a2.file.replace(/\.json$/, '');
  writeFileSync(t + '/' + stem + '~01-aa-imported-earlier.json', JSON.stringify({ id: 'aa-imported-earlier', title: 'قديمة', tab: a2.obj.tab, steps: [] }, null, 2) + '\n');
  execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' });
  const placed = readFileSync(t + '/' + OUT, 'utf8');
  const earlier = blk({ id: 'aa-imported-earlier', title: 'قديمة', tab: a2.obj.tab, steps: [] });
  assert.ok(placed.includes(raw(a2) + ',\n' + earlier), 'the earlier import sits right after ' + a2.name);
  const text = placed.replace(raw(a2) + ',\n' + earlier, raw(a2) + ',\n' + blk({ id: 'zz-added-before-it', title: 'جديدة', tab: a2.obj.tab, steps: [] }) + ',\n' + earlier);
  writeFileSync(t + '/' + OUT, text);
  const out = execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { encoding: 'utf8' });
  assert.ok(out.includes(stem + '~00~01-zz-added-before-it.json'), out);
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), text, 'rebuilt byte for byte, the new article before the earlier import');
}

// A PR that EDITS an existing article file (the new way) keeps its edit: OUT still holds the file's text at the commit that
// last changed OUT, so the file is the newer side (main chat 2026-12-05, #1150 lost its edit to 0288-nurse-performer.json).
// An OUT edited the old way is still imported; both edited = a problem, nothing written.
{
  const gitRepo = () => {
    const t = tmpRepo(); writeFileSync(t + '/' + OUT, onDisk);
    const g = (...x) => execFileSync('git', x, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
    g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base'); return { t, g };
  };
  const step = 'خطوة جديدة من PR بيعدّل المقالة';
  const edited = { ...a2.obj, steps: [...(a2.obj.steps || []), step] };
  { // the source file edited and committed (a PR), OUT untouched
    const { t, g } = gitRepo();
    writeFileSync(t + '/' + a2.file, JSON.stringify(edited, null, 2) + '\n'); g('commit', '-qam', 'edit the article file');
    const out = execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { encoding: 'utf8' });
    assert.match(out, /was edited \(newer than/, out);
    assert.deepEqual(JSON.parse(readFileSync(t + '/' + a2.file, 'utf8')), edited, 'the edited article file is kept');
    assert.ok(readFileSync(t + '/' + OUT, 'utf8').includes(JSON.stringify(step)), 'and the rebuild carries the edit into ' + OUT);
  }
  { // the same, not committed yet (a chat running --write before committing)
    const { t } = gitRepo();
    writeFileSync(t + '/' + a2.file, JSON.stringify(edited, null, 2) + '\n');
    execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' });
    assert.deepEqual(JSON.parse(readFileSync(t + '/' + a2.file, 'utf8')), edited);
  }
  { // OUT edited the old way and committed: imported into the file, as before
    const { t, g } = gitRepo();
    writeFileSync(t + '/' + OUT, cases['edited article']); g('commit', '-qam', 'old-style edit of OUT');
    const out = execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { encoding: 'utf8' });
    assert.match(out, /imported an entry/);
    assert.match(readFileSync(t + '/' + a2.file, 'utf8'), /عنوان متعدّل في الملف الكبير/);
  }
  { // both edited (an old-style OUT edit not imported yet, then a PR edits the same file): a problem, nothing written
    const { t, g } = gitRepo();
    writeFileSync(t + '/' + OUT, cases['edited article']); g('commit', '-qam', 'old-style edit of OUT');
    writeFileSync(t + '/' + a2.file, JSON.stringify(edited, null, 2) + '\n'); g('commit', '-qam', 'a PR edits the same article file');
    let msg = '';
    try { execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' }); } catch (e) { msg = String(e.stderr); }
    assert.match(msg, /edited too/);
    assert.deepEqual(JSON.parse(readFileSync(t + '/' + a2.file, 'utf8')), edited, 'left untouched');
  }
}
// Any file name, not only NNNN-…: an imported "~" article or a new-style field entry edited by a later PR keeps its edit and
// is not imported a second time (HR chat 2026-12-05, the same gap in owner decisions).
{
  const gitRepo = () => {
    const t = tmpRepo(); writeFileSync(t + '/' + OUT, onDisk);
    const g = (...x) => execFileSync('git', x, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
    g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base'); return { t, g };
  };
  const names = t => ['articles', 'fields'].flatMap(k => readdirSync(t + '/' + SRC + '/' + k)).sort().join();
  const tildeArticle = src.articles.find(a => a.name.includes('~'));
  const cases2 = [['new-style field entry', t => {
    const f = SRC + '/fields/' + f2.obj.article + '-zz-test.json';
    writeFileSync(t + '/' + f, JSON.stringify({ match: 'خانة تجربة', title: 'خانة تجربة', text: 'قبل', article: f2.obj.article }, null, 2) + '\n');
    return { f, build: true, edit: o => ({ ...o, text: 'بعد التعديل في PR' }) };
  }]];
  if (tildeArticle) cases2.push(['imported ~ article', () => ({ f: tildeArticle.file, edit: o => ({ ...o, title: 'عنوان بعد التعديل في PR' }) })]);
  for (const [label, setup] of cases2) {
    const { t, g } = gitRepo();
    const { f, build, edit } = setup(t);
    if (build) { execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { stdio: 'pipe' }); g('add', '.'); g('commit', '-qm', 'built'); }
    const before = names(t), now = edit(JSON.parse(readFileSync(t + '/' + f, 'utf8')));
    writeFileSync(t + '/' + f, JSON.stringify(now, null, 2) + '\n'); g('commit', '-qam', 'a PR edits ' + f);
    const out = execFileSync(process.execPath, [t + '/scripts/build-help-data.mjs', '--write'], { encoding: 'utf8' });
    assert.doesNotMatch(out, /imported an entry/, label + ': ' + out);
    assert.equal(names(t), before, label + ': no new file');
    assert.deepEqual(JSON.parse(readFileSync(t + '/' + f, 'utf8')), now, label + ': the edit is kept');
    const ctx = {}; new Function('window', readFileSync(t + '/' + OUT, 'utf8'))(ctx);
    const all = [...ctx.SSMPDHelpData.articles, ...ctx.SSMPDHelpData.fields].map(o => JSON.stringify(o));
    assert.equal(all.filter(x => x === JSON.stringify(now)).length, 1, label + ': in ' + OUT + ' once');
  }
}

// the guard and the workflows
assert.deepEqual(offenders(['assets/help/articles/x.json', 'docs/owner-decisions/02-work-and-accounts/2026-12-05-x.md', 'tests/a.cjs']), []);
assert.deepEqual(offenders(['assets/js/dashboard-help-data.js', 'assets/js/dashboard-help-fields.js', 'docs/dashboard-help-fields.json', 'docs/OWNER-DECISIONS.md', 'index.html', 'tests/index-assets.txt']), Object.keys(GENERATED), 'a PR whose base has the split may not edit the generated files');
assert.deepEqual(offenders(['assets/js/dashboard-help-data.js', 'assets/js/dashboard-help-fields.js', 'docs/dashboard-help-fields.json', 'docs/OWNER-DECISIONS.md', 'index.html', 'tests/index-assets.txt'], () => false), [], 'a PR opened before the split may (its edit is imported, or the file rebuilt, after merge)');
assert.deepEqual(Object.keys(SPLIT_MARKER).sort(), Object.keys(GENERATED).sort(), 'every generated file has its split marker');
const tests = readFileSync(root + '.github/workflows/tests.yml', 'utf8'), fast = readFileSync(root + '.github/workflows/fast-lane.yml', 'utf8');
const stamp = readFileSync(root + '.github/workflows/stamp-versions.yml', 'utf8');
assert.equal((tests.match(/fetch-depth: 30\b/g) || []).length, 2, 'feature-syntax and the shards fetch the base side too (scripts/generated-baseline.mjs needs the commit that last changed the generated files)');
assert.equal((tests.match(/node scripts\/build-generated\.mjs/g) || []).length, 2, 'feature-syntax and every shard rebuild the generated files before testing');
assert.ok(tests.includes('node scripts/generated-guard.mjs --base') && fast.includes('node scripts/generated-guard.mjs --base') && fast.includes('node scripts/build-generated.mjs'));
assert.ok(stamp.indexOf('run: npm ci') > 0 && stamp.indexOf('run: npm ci') < stamp.indexOf('node scripts/build-generated.mjs'), 'the stamp job installs the npm packages (typescript, for the help-field inventory) before rebuilding');
assert.ok(stamp.indexOf('node scripts/build-generated.mjs') > 0 && stamp.indexOf('node scripts/build-generated.mjs') < stamp.indexOf('python3 scripts/stamp-versions.py'), 'rebuilt after merge, before the version stamp');
const gen = readFileSync(root + 'scripts/build-generated.mjs', 'utf8');
assert.ok(gen.indexOf('build-help-data.mjs') < gen.indexOf('build-dashboard-help.py') && gen.indexOf('build-dashboard-help.py') < gen.indexOf('build-owner-decisions.mjs'), 'help data first (the fields build reads it), then fields, then owner decisions');
console.log('help-articles-files: OK (' + src.articles.length + ' articles, ' + src.fields.length + ' field entries)');
