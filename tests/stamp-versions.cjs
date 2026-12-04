// ci:fast
// scripts/stamp-versions.py computes every `?v=` and the help-guide "version" from file content, on a release
// staging copy (see docs/NO-MERGE-CONFLICTS.md). This test proves the cache still breaks correctly:
//   - a changed file gets a new stamp; untouched files keep theirs;
//   - a file that loads a changed file (help loader -> help data) gets a new stamp too, all the way up to index.html;
//   - a reference to a missing file, or running on a git checkout, stops the build (non-zero exit);
//   - on a copy of the real repository: the guard still passes, every help article is still there, and the
//     repository itself is not touched.
const fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert'), vm = require('vm');
const { spawnSync } = require('child_process');
const root = path.join(__dirname, '..');
const script = path.join(root, 'scripts', 'stamp-versions.py');
const run = dir => spawnSync('python3', [script, dir], { encoding: 'utf8' });
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'stamp-'));
const put = (dir, rel, text) => { const p = path.join(dir, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text); };
const get = (dir, rel) => fs.readFileSync(path.join(dir, rel), 'utf8');
const stampOf = (text, ref) => (text.match(new RegExp(ref.replace(/[.]/g, '\\.') + '\\?v=([A-Za-z0-9._-]+)')) || [])[1];

try {
  // ---- synthetic site -------------------------------------------------------------------------------------------
  const site = path.join(tmp, 'site');
  put(site, 'index.html', '<link href="assets/css/a.css?v=old-1"><script src="assets/js/a.js?v=old-1"></script>\n<script src="assets/js/dashboard-help.js?v=old-2"></script>\n');
  put(site, 'assets/css/a.css', 'body{}');
  put(site, 'assets/js/a.js', 'var a=1;');
  put(site, 'assets/js/dashboard-help.js', "var DATA_FILES=['assets/js/dashboard-help-data.js?v=old-3'];var dyn='x.css?v='+VERSION;");
  put(site, 'assets/js/dashboard-help-data.js', 'window.SSMPDHelpData={\n  "version": "manual-1",\n  "articles": [{"id":"one"}]\n};\n');
  let r = run(site);
  assert.strictEqual(r.status, 0, r.stderr);
  const first = get(site, 'index.html'), loader1 = get(site, 'assets/js/dashboard-help.js');
  for (const ref of ['assets/css/a.css', 'assets/js/a.js', 'assets/js/dashboard-help.js']) assert.match(stampOf(first, ref), /^h-[0-9a-f]{12}$/, ref);
  assert.match(stampOf(loader1, 'assets/js/dashboard-help-data.js'), /^h-[0-9a-f]{12}$/);
  assert.match(get(site, 'assets/js/dashboard-help-data.js'), /"version": "h-[0-9a-f]{12}"/);
  assert.ok(loader1.includes("'x.css?v='+VERSION"), 'dynamic ?v= must be left alone');

  // idempotent
  r = run(site); assert.strictEqual(r.status, 0, r.stderr);
  assert.strictEqual(get(site, 'index.html'), first, 'second run must change nothing');

  // change a.js only -> only its stamp moves
  put(site, 'assets/js/a.js', 'var a=2;');
  r = run(site); assert.strictEqual(r.status, 0, r.stderr);
  const second = get(site, 'index.html');
  assert.notStrictEqual(stampOf(second, 'assets/js/a.js'), stampOf(first, 'assets/js/a.js'), 'changed file must get a new stamp');
  assert.strictEqual(stampOf(second, 'assets/css/a.css'), stampOf(first, 'assets/css/a.css'), 'untouched file keeps its stamp');
  assert.strictEqual(stampOf(second, 'assets/js/dashboard-help.js'), stampOf(first, 'assets/js/dashboard-help.js'));

  // change a help article -> help version, loader reference and index reference to the loader all move
  const v1 = get(site, 'assets/js/dashboard-help-data.js').match(/"version": "([^"]+)"/)[1];
  put(site, 'assets/js/dashboard-help-data.js', 'window.SSMPDHelpData={\n  "version": "' + v1 + '",\n  "articles": [{"id":"one"},{"id":"two"}]\n};\n');
  r = run(site); assert.strictEqual(r.status, 0, r.stderr);
  assert.notStrictEqual(get(site, 'assets/js/dashboard-help-data.js').match(/"version": "([^"]+)"/)[1], v1, 'help version follows content');
  assert.notStrictEqual(stampOf(get(site, 'assets/js/dashboard-help.js'), 'assets/js/dashboard-help-data.js'), stampOf(loader1, 'assets/js/dashboard-help-data.js'));
  assert.notStrictEqual(stampOf(get(site, 'index.html'), 'assets/js/dashboard-help.js'), stampOf(second, 'assets/js/dashboard-help.js'), 'parent of a changed file must change too');

  // failures stop the build
  put(site, 'broken.html', '<script src="assets/js/gone.js?v=1"></script>');
  r = run(site); assert.notStrictEqual(r.status, 0, 'missing file must fail'); assert.match(r.stderr, /missing file/);
  fs.rmSync(path.join(site, 'broken.html'));
  fs.mkdirSync(path.join(site, '.git'));
  r = run(site); assert.notStrictEqual(r.status, 0, 'git checkout must be refused');
  r = spawnSync('python3', [script, '--release-copy-with-git', site], { encoding: 'utf8' });
  assert.strictEqual(r.status, 0, 'explicit flag allows a staging copy that keeps .git: ' + r.stderr);
  fs.rmSync(path.join(site, '.git'), { recursive: true });
  assert.notStrictEqual(run(path.join(tmp, 'nope')).status, 0, 'missing dir must fail');

  // ---- copy of the real repository ------------------------------------------------------------------------------
  const stage = path.join(tmp, 'stage');
  const skip = new Set(['.git', 'node_modules', 'docs', 'video-worker', 'security_backups', 'supabase']);
  fs.cpSync(root, stage, { recursive: true, filter: src => {
    const rel = path.relative(root, src); const top = rel.split(path.sep)[0];
    if (skip.has(top)) return false;
    if (top === 'tests' || top === 'test') return rel === top || ['tests/index-assets-guard.cjs', 'tests/index-assets.txt'].includes(rel.split(path.sep).join('/'));
    return true;
  } });
  const before = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  r = run(stage); assert.strictEqual(r.status, 0, r.stderr);
  assert.strictEqual(fs.readFileSync(path.join(root, 'index.html'), 'utf8'), before, 'the repository itself must not change');
  const staged = get(stage, 'index.html');
  const manual = (staged.match(/\?v=(?!h-[0-9a-f]{12}\b)[A-Za-z0-9._-]+/g) || []);
  assert.deepStrictEqual(manual, [], 'every literal ?v= in index.html is content-stamped');
  const g = spawnSync(process.execPath, [path.join(stage, 'tests', 'index-assets-guard.cjs')], { encoding: 'utf8' });
  assert.strictEqual(g.status, 0, 'index-assets-guard on the stamped copy: ' + g.stderr + g.stdout);
  const articles = dir => { const ctx = { window: {} }; vm.runInNewContext(fs.readFileSync(path.join(dir, 'assets/js/dashboard-help-data.js'), 'utf8'), ctx); return JSON.parse(JSON.stringify(ctx.window.SSMPDHelpData.articles.map(a => a.id))); };
  const repoIds = articles(root), stagedIds = articles(stage);
  assert.ok(repoIds.length > 100, 'help guide unexpectedly small: ' + repoIds.length);
  assert.deepStrictEqual(stagedIds, repoIds, 'every help article must still be there, in the same order');
  console.log('stamp-versions: OK (' + repoIds.length + ' help articles kept)');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
