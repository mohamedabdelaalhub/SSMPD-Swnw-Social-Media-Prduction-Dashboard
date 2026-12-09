// ci:fast
// index.html (and tests/index-assets.txt) are GENERATED from assets/index/ — one file per line of the page
// (scripts/build-index.mjs, main chat 7 + owner 2026-12-07). This keeps: the build is index.html byte for byte, every line
// of the page has its file, a new file lands right after its "after" (load order), two new files with the same "after"
// do not conflict, a line written straight into index.html (old-style PR) is imported at its place, a deleted file is a
// rule-11 problem (never a silent drop), the converter, and the workflows.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, cpSync, mkdirSync, rmSync, unlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { sources, build, order, tokensOf, listOf, parsePage, importPlan, DIR, OUT, LIST } from '../scripts/build-index.mjs';

const root = new URL('..', import.meta.url).pathname;
const made = [];
process.on('exit', () => { for (const d of made) try { rmSync(d, { recursive: true, force: true }); } catch {} });

const html = readFileSync(root + OUT, 'utf8'), src = sources();
const lines = parsePage(html).runs.flatMap(r => r.lines);
assert.ok(src.entries.length >= 480, 'all 480 lines of 2026-12-07 have their file (rule 11): ' + src.entries.length);
const pending = src.entries.filter(e => !lines.some(p => p.name === e.name)).length;   // new files the merge adds
if (!pending) {
  assert.equal(build(src, tokensOf(html)), html, OUT + ' is exactly the build of ' + DIR + '/ (node scripts/build-index.mjs --write)');
  assert.equal(listOf(html), readFileSync(root + LIST, 'utf8'), LIST + ' is the list of ' + OUT);
}

// a new file goes right after its "after", before the line that was already there; two with the same "after": by name
const runs = order(src), body = runs.get('body').map(e => e.name);
const anchor = 'finance-intermediate.js', nextOld = body[body.indexOf(anchor) + 1];
assert.ok(anchor && nextOld, 'the test anchor is in the page');
const add = (name, after) => ({ file: `${DIR}/${name}.json`, name, obj: { src: 'assets/js/finance/' + name, after }, text: '' });
const withNew = { ...src, entries: [...src.entries, add('zz-b.js', anchor), add('zz-a.js', anchor)] };
const b2 = order(withNew).get('body').map(e => e.name);
assert.deepEqual(b2.slice(b2.indexOf(anchor), b2.indexOf(anchor) + 4), [anchor, 'zz-a.js', 'zz-b.js', nextOld], 'right after its "after", before what was there; same "after" → by name');
assert.equal(b2.length, body.length + 2, 'nothing else moves');
assert.deepEqual(b2.filter(n => !n.startsWith('zz-')), body, 'the other lines keep their order');
assert.ok(build(withNew, tokensOf(html)).includes('<script src="assets/js/finance/zz-a.js?v=1"></script>'), 'a new line gets ?v=1 (stamped after merge)');
assert.throws(() => order({ ...src, entries: [...src.entries, add('zz-x.js', 'no-such-file.js')] }), /is not a line of the page/);

// temp copies: an old-style edit of index.html is imported at its place; a deleted file is a problem
const repo = (withGit) => {
  const t = mkdtempSync(tmpdir() + '/idx-'); made.push(t);
  cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true });
  mkdirSync(t + '/tests'); writeFileSync(t + '/' + OUT, html); writeFileSync(t + '/' + LIST, readFileSync(root + LIST, 'utf8'));
  const g = (...a) => execFileSync('git', a, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
  if (withGit) { g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base'); }
  return { t, g };
};
const run = (t, ...a) => execFileSync(process.execPath, [t + '/scripts/build-index.mjs', ...a], { encoding: 'utf8', stdio: 'pipe' });
const anchorLine = lines.find(p => p.name === anchor), anchorText = `<script src="${anchorLine.src}?v=${anchorLine.v}"></script>`;
const oldStyle = html.replace(anchorText + '\n', anchorText + '\n<script src="assets/js/finance/old-style-line.js?v=1"></script>\n');
assert.notEqual(oldStyle, html);
for (const withGit of [false, true]) {
  const { t, g } = repo(withGit);
  writeFileSync(t + '/' + OUT, oldStyle); if (withGit) g('commit', '-qam', 'old-style edit');
  const out = run(t, '--write');
  assert.match(out, /imported a line written straight into index\.html → assets\/index\/old-style-line\.js\.json/);
  assert.deepEqual(JSON.parse(readFileSync(t + '/' + DIR + '/old-style-line.js.json', 'utf8')), { src: 'assets/js/finance/old-style-line.js', after: anchor });
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), oldStyle, 'rebuilt with the line in the same place, byte for byte');
  assert.ok(readFileSync(t + '/' + LIST, 'utf8').includes('assets/js/finance/old-style-line.js\n'), LIST + ' rebuilt too');
}
{ // a PR deletes a line's file: a problem, nothing rebuilt (with the baseline); without git the line is simply kept
  const { t, g } = repo(true);
  unlinkSync(t + '/' + DIR + '/' + nextOld + '.json'); g('commit', '-qam', 'delete a file');
  let err = ''; try { run(t, '--write'); } catch (e) { err = String(e.stderr); }
  assert.match(err, /was deleted: index\.html would stop loading/);
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), html, 'index.html left untouched');
}
{ // a shallow clone whose edge commit added a file before Stamp rebuilt index.html (CI on #1305, depth-2 merge ref on
  // #1300's merge): the edge commit has no parent, so git blames it for index.html — not a baseline, the file is new
  const { t, g } = repo(true);
  writeFileSync(t + '/' + DIR + '/zz-new-sheet.css.json', JSON.stringify({ src: 'assets/css/zz-new-sheet.css', after: anchor }, null, 2) + '\n');
  g('add', '.'); g('commit', '-qm', 'a PR adds a stylesheet file (merged, Stamp not run yet)');
  const s = mkdtempSync(tmpdir() + '/idx-shallow-'); made.push(s); rmSync(s, { recursive: true, force: true });
  execFileSync('git', ['clone', '-q', '--depth', '1', 'file://' + t, s], { stdio: 'pipe' });
  const out = run(s, '--write');
  assert.doesNotMatch(out, /no longer loaded/);
  assert.ok(readFileSync(s + '/' + OUT, 'utf8').includes('<link rel="stylesheet" href="assets/css/zz-new-sheet.css?v=1">'), 'the new file is built into ' + OUT);
}
{ // the converter: the branch's direct line → its own file; index.html and the list back to main
  const { t, g } = repo(true);
  writeFileSync(t + '/' + OUT, oldStyle);
  const out = execFileSync(process.execPath, [t + '/scripts/index-asset-to-file.mjs', '--base', 'main'], { encoding: 'utf8' });
  assert.match(out, /wrote assets\/index\/old-style-line\.js\.json/);
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), html, 'index.html back to main');
  g('add', '.'); g('commit', '-qm', 'converted');
  run(t, '--write');
  assert.equal(readFileSync(t + '/' + OUT, 'utf8'), oldStyle, 'after the merge the rebuild puts the line exactly where the PR wrote it');
}

// the guard and the workflows
const { GENERATED, SPLIT_MARKER } = await import('../scripts/generated-guard.mjs');
for (const f of [OUT, LIST]) assert.ok(GENERATED[f] && SPLIT_MARKER[f] === DIR + '/_page.html', f + ' is guarded');
assert.ok(readFileSync(root + 'scripts/build-generated.mjs', 'utf8').includes('scripts/build-index.mjs'), 'CI and Stamp rebuild index.html');
assert.ok(/git add -A [^\n]*assets\/index/.test(readFileSync(root + '.github/workflows/stamp-versions.yml', 'utf8')), 'Stamp commits imported index lines');
console.log('index-split: OK (' + src.entries.length + ' lines of ' + OUT + ', ' + [...runs.keys()].join('/') + ')');
