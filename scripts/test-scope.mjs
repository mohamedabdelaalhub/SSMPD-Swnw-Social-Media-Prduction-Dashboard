// «اختبارات الموديول بس» (owner 2026-12-04, after every module moved into assets/js/<module>/): a PR that touches ONE
// module runs that module's tests plus the shared guards, instead of all ~970 test files. Anything shared → full suite.
// main itself always runs the full suite after every merge (tests.yml, push) and goes red → main-red issue + revert PR.
//
//   node scripts/test-scope.mjs --base origin/main     → prints the verdict; in CI writes scope/module/tests outputs
//   node scripts/test-scope.mjs --full                 → scope=full (push to main)
//
// The module's tests come from the modules map: every test file that names a file in assets/js/<module>/ (or the
// module's CSS of the same name), plus every test the PR adds or changes, plus SHARED_GUARDS.
// Full suite when ANY changed file is outside these: assets/js/<one module>/…, that module's CSS (same file name),
// index.html lines that only point at that module's files, test files (not helpers/fixtures), docs/, *.md, help text.
// So a shared screen file, config.js, a migration (supabase/), a workflow (.github/), scripts/, server/, package files,
// images, other pages, or two modules at once → full.
import { execFileSync } from 'node:child_process';
import { readdirSync, readFileSync, existsSync, statSync, appendFileSync } from 'node:fs';
import { join, basename } from 'node:path';
import { MODULES } from './modules-map.mjs';

const root = new URL('..', import.meta.url).pathname;
export const SHARED_GUARDS = [
  'test/smoke.js',
  'tests/cache-assets.cjs',
  'tests/dashboard-help-coverage.cjs',
  'tests/english-digits-guard.cjs',
  'tests/help-article-placement.cjs',
  'tests/index-assets-guard.cjs',
  'tests/index-version-tokens.cjs',
  'tests/live-rollback-fixtures.mjs',
  'tests/modules-map.cjs',
  'tests/stamp-versions.cjs',
];
// Help text (owner rule 6 makes nearly every UI PR touch these): they add the help guards, they do not force full.
// scripts/build-dashboard-help.py only regenerates those help files (help-field rules), checked by the same help guards.
export const HELP_TEXT = /^(assets\/js\/dashboard-help-(data|fields)\.js|docs\/dashboard-help-fields\.json|scripts\/build-dashboard-help\.py|assets\/help\/(articles|fields)\/[A-Za-z0-9._-]+\.json)$/;
// tests/x.cjs itself (it is added to the run), docs, markdown. A test HELPER or fixture (tests/helpers/…, tests/*.html)
// can be used by many tests → full.
const NEUTRAL = /^tests?\/[^/]+\.(cjs|mjs|js)$|^docs\/|\.md$|^tests\/index-assets\.txt$/;
const HELP_GUARDS = ['tests/dashboard-help-dom.cjs', 'tests/dashboard-help-fields-dom.cjs', 'tests/help-articles-files.mjs'];

export const moduleKeys = () => MODULES.map(m => m[0]);

// files: changed paths; indexLines: changed (+/-) lines of index.html; moduleFiles(mod) → its file names
export function decide(files, indexLines, moduleFiles) {
  const keys = new Set(moduleKeys());
  const mods = new Set(), full = [];
  const stemOf = f => basename(f).replace(/\.(js|css)$/, '');
  for (const f of files) {
    const m = /^assets\/js\/([a-z][a-z0-9-]*)\/[^/]+\.js$/.exec(f);
    if (m && keys.has(m[1])) { mods.add(m[1]); continue; }
    if (HELP_TEXT.test(f) || NEUTRAL.test(f) || f === 'index.html') continue;
    // assets/index/<file name>.json (one line of index.html): counts for the module that owns that script / stylesheet
    const ix = /^assets\/index\/([A-Za-z0-9._-]+\.(js|css))\.json$/.exec(f);
    if (ix) {
      const owner = [...keys].find(k => moduleFiles(k).some(n => n === ix[1] || stemOf(n) + '.css' === ix[1]));
      if (owner) { mods.add(owner); continue; }
    }
    const css = /^assets\/css\/([^/]+)\.css$/.exec(f);
    if (css) {
      const owner = [...keys].find(k => moduleFiles(k).some(n => stemOf(n) === css[1]));
      if (owner) { mods.add(owner); continue; }
    }
    full.push(f);
  }
  if (files.includes('index.html')) {
    const ok = l => /assets\/js\/([a-z][a-z0-9-]*)\//.test(l) && [...mods].some(k => l.includes('assets/js/' + k + '/'))
      || [...mods].some(k => moduleFiles(k).some(n => l.includes('assets/css/' + stemOf(n) + '.css')));
    const other = indexLines.filter(l => l.trim() && !ok(l));
    if (other.length) full.push('index.html (' + other.length + ' changed line(s) not about this module)');
  }
  if (full.length) return { scope: 'full', reasons: full.map(f => 'shared / not a module file: ' + f) };
  if (mods.size > 1) return { scope: 'full', reasons: ['more than one module: ' + [...mods].sort().join(', ')] };
  return { scope: 'module', module: [...mods][0] || '', reasons: [] };
}

// Tests for one module: every test naming one of its files (js, or css of the same name), the changed tests, guards.
export function moduleTests(mod, moduleFileNames, testFiles, read, changed) {
  const stems = mod ? moduleFileNames.map(n => n.replace(/\.js$/, '')) : [];
  const picked = new Set(SHARED_GUARDS.filter(t => testFiles.includes(t)));
  for (const f of changed) if (testFiles.includes(f)) picked.add(f);
  if (changed.some(f => HELP_TEXT.test(f))) HELP_GUARDS.filter(t => testFiles.includes(t)).forEach(t => picked.add(t));
  if (stems.length) {
    // "reception-owed.js", "reception-owed.css", or a bare name in a loader list: 'reception/reception-owed' + '.js'
    const re = new RegExp('(^|[^A-Za-z0-9_-])(' + stems.map(s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|') + ')(\\.(js|css)\\b|[\'"`])');
    for (const t of testFiles) if (re.test(read(t))) picked.add(t);
  }
  return [...picked].sort();
}

const git = a => execFileSync('git', a, { cwd: root, encoding: 'utf8' });
const listTests = () => ['test', 'tests'].flatMap(d => readdirSync(join(root, d))
  .filter(f => !f.startsWith('.') && /\.(cjs|mjs|js)$/.test(f)).map(f => d + '/' + f)).sort();
const filesOf = mod => { const d = join(root, 'assets/js', mod); return existsSync(d) && statSync(d).isDirectory() ? readdirSync(d).filter(f => f.endsWith('.js')) : []; };

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const out = (k, v) => { if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `${k}=${v}\n`); };
  const i = process.argv.indexOf('--base');
  let v, files = [];
  if (process.argv.includes('--full') || i < 0) v = { scope: 'full', reasons: ['push to main / no PR base: always the full suite'] };
  else {
    const range = process.argv[i + 1] + '...HEAD';
    files = git(['diff', '--name-only', range]).split('\n').filter(Boolean);
    const idx = files.includes('index.html') ? git(['diff', '-U0', range, '--', 'index.html']).split('\n')
      .filter(l => /^[+-]/.test(l) && !/^(\+\+\+|---)/.test(l)).map(l => l.slice(1)) : [];
    v = files.length ? decide(files, idx, filesOf) : { scope: 'full', reasons: ['no changed files'] };
  }
  const all = listTests();
  console.log('Changed files (' + files.length + '):' + (files.length ? '\n  ' + files.join('\n  ') : ''));
  if (v.scope === 'full') {
    console.log('\nTEST SCOPE: FULL (' + all.length + ' test files)');
    v.reasons.forEach(r => console.log('  - ' + r));
    out('scope', 'full'); out('module', ''); out('tests', '');
  } else {
    const tests = moduleTests(v.module, filesOf(v.module), all, t => readFileSync(join(root, t), 'utf8'), files);
    console.log('\nTEST SCOPE: MODULE ' + (v.module || '(none: tests/docs only)') + ' — ' + tests.length + ' of ' + all.length + ' test files');
    console.log('  ' + tests.join('\n  '));
    out('scope', 'module'); out('module', v.module); out('tests', JSON.stringify(tests));
  }
}
