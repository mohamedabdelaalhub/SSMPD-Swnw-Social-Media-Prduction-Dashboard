// ci:fast
// Owner decisions are one file each (docs/owner-decisions/<NN>-<section>/<file>.md); docs/OWNER-DECISIONS.md is generated
// from them after merge (scripts/build-owner-decisions.mjs, "Stamp versions" workflow), so parallel PRs no longer edit the
// same lines. This keeps: every decision in OWNER-DECISIONS.md has its file (a direct edit fails with the way to do it),
// the files are valid, the build is the file on main, a new decision file alone is fine, and the workflow rebuilds it.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { sources, build, check, OUT, DIR } from '../scripts/build-owner-decisions.mjs';

const root = new URL('..', import.meta.url).pathname;
const src = sources();
const onDisk = readFileSync(root + OUT, 'utf8');
assert.deepEqual(check(onDisk, src), [], 'every decision in ' + OUT + ' has its own file');
const n = src.sections.reduce((k, s) => k + s.entries.length, 0);
assert.ok(n >= 52, 'the 52 decisions of 2026-12-04 are all there (rule 11): ' + n);
assert.deepEqual(src.sections.map(s => s.dir).slice(0, 3), ['01-look-and-use', '02-work-and-accounts', '03-whatsapp-and-ai']);
for (const s of src.sections) for (const e of s.entries) assert.match(e.file, /\/(0000-\d{2}|\d{4}-\d{2}-\d{2}-[a-z0-9-]+)(~\d{2})*\.md$/, 'decision file name: ' + e.file);
// main holds the generated file: on a branch with only NEW decision files it may lag (the merge adds them), never differ otherwise
const built = build(src);
const newOnly = src.sections.flatMap(s => s.entries).filter(e => !onDisk.includes(e.text));
const { importPlan: _plan } = await import('../scripts/build-owner-decisions.mjs');
const pendingImport = _plan(onDisk, src).writes.length;   // lines written the old way (open PRs): imported after merge
if (!newOnly.length && !pendingImport) assert.equal(onDisk, built, OUT + ' is exactly the build of ' + DIR + '/ (run: node scripts/build-owner-decisions.mjs --write)');

// A decision written straight into OWNER-DECISIONS.md (old-style PR, merged before or after the split) is IMPORTED into its
// own file at the same place — never lost (rule 11), and the open PRs of 2026-12-04 do not break. What cannot be imported
// (a decision removed from the file) is a problem and nothing is written.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, cpSync, writeFileSync as wfs, readFileSync as rfs, existsSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { rmSync } from 'node:fs';
const made = [];   // temp copies, removed when the test ends (they used to pile up in /tmp)
process.on('exit', () => { for (const d of made) try { rmSync(d, { recursive: true, force: true }); } catch {} });
const mkTmp = p => { const d = mkdtempSync(p); made.push(d); return d; };
import { importPlan, applyImport } from '../scripts/build-owner-decisions.mjs';
const sec2 = '\n## الشغل والحسابات\n', sec3 = '\n## الواتساب والذكاء الاصطناعي\n';
const firstOf2 = src.sections[1].entries[0].text, secondOf2 = src.sections[1].entries[1].text;
const cases = {
  middle: onDisk.replace(secondOf2, '- **قرار في النص** (اختبار).\n' + secondOf2),
  start: onDisk.replace(sec2 + firstOf2, sec2 + '- **قرار في أول القسم** (اختبار).\n' + firstOf2),
  end: onDisk.replace(sec3, '- **قرار في آخر القسم** (اختبار).\n' + sec3),
  edited: onDisk.replace(secondOf2, '- **نص معدّل** لقرار قديم (اختبار).\n'),
};
for (const [k, text] of Object.entries(cases)) {
  assert.notEqual(text, onDisk, k);
  const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
  wfs(t + '/' + OUT, text);
  const out = execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { encoding: 'utf8' });
  assert.equal(rfs(t + '/' + OUT, 'utf8'), text, k + ': rebuilt with the decision in the same place, byte for byte');
  if (k === 'edited') assert.match(out, /imported/, k), assert.equal(rfs(t + '/' + src.sections[1].entries[1].file, 'utf8'), '- **نص معدّل** لقرار قديم (اختبار).\n', 'an edited legacy decision is updated in its own file');
  else { assert.match(out, /imported a decision .* → docs\/owner-decisions\/02-work-and-accounts\/.*~01\.md|→ docs\/owner-decisions\/02-work-and-accounts\/0000-00~01\.md/, k + ': ' + out); }
  assert.deepEqual(check(text, src), [], k + ': CI does not fail an importable direct edit (open PRs keep working)');
}
// removing a decision is not importable: nothing is written
const removed = onDisk.replace(secondOf2, '');
assert.equal(importPlan(removed, src).problems.length, 1); assert.match(importPlan(removed, src).problems[0], /rule 11/);
{
  const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
  wfs(t + '/' + OUT, removed);
  let failed = false;
  try { execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' }); } catch (e) { failed = /NOT rebuilding/.test(String(e.stderr)); }
  assert.ok(failed, '--write refuses when a decision was removed'); assert.equal(rfs(t + '/' + OUT, 'utf8'), removed, 'left untouched');
}
// a new decision file (PR) not yet in the generated file + a direct addition from another PR: both end up in it
{
  const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
  // (named to sort after every real decision file, whatever dates later PRs add: it must be the last of its section)
  wfs(t + '/' + DIR + '/02-work-and-accounts/9999-12-31-zz-test-new-file.md', '- **قرار بملف جديد** (اختبار).\n');
  wfs(t + '/' + OUT, cases.middle);
  execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' });
  const r = rfs(t + '/' + OUT, 'utf8');
  assert.ok(r.includes('- **قرار في النص** (اختبار).\n' + secondOf2) && r.includes('- **قرار بملف جديد** (اختبار).\n' + sec3), 'both kept, each in its place');
}
// the chats' converter: moves a branch's added decisions into files and gives the big file back its main version
{
  const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
  const g = (...a) => execFileSync('git', a, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
  g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base');
  wfs(t + '/' + OUT, cases.end);
  const out = execFileSync(process.execPath, [t + '/scripts/owner-decision-to-file.mjs', '--base', 'main'], { encoding: 'utf8' });
  assert.match(out, /wrote docs\/owner-decisions\/02-work-and-accounts\/.*~01\.md/);
  assert.equal(rfs(t + '/' + OUT, 'utf8'), onDisk, 'OWNER-DECISIONS.md is back to main');
  execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' });
  assert.equal(rfs(t + '/' + OUT, 'utf8'), cases.end, 'after the merge the rebuild puts the decision exactly where the PR wrote it');
}
// a decision added BEFORE one an earlier import already put right after the same file (main 2026-12-05: «الخروج بدري»
// between 0000-35 and 0000-35~01): its file must still sort between them — "0000-35~00~01.md", not "0000-35~03.md".
{
  const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
  const e = src.sections[1].entries.find(x => /\/0000-\d{2}\.md$/.test(x.file));
  const stem = e.file.replace(/\.md$/, '');
  wfs(t + '/' + stem + '~01.md', '- **قرار مستورد قبل كده** (اختبار).\n');
  wfs(t + '/' + stem + '~02.md', '- **قرار مستورد تاني** (اختبار).\n');
  execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' });
  const placed = rfs(t + '/' + OUT, 'utf8');
  const text = placed.replace(e.text + '- **قرار مستورد قبل كده**', e.text + '- **قرار جديد قبلهم** (اختبار).\n- **قرار مستورد قبل كده**');
  assert.notEqual(text, placed);
  wfs(t + '/' + OUT, text);
  const out = execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { encoding: 'utf8' });
  assert.ok(out.includes(stem + '~00~01.md'), 'named to sort before ' + stem + '~01.md: ' + out);
  assert.equal(rfs(t + '/' + OUT, 'utf8'), text, 'rebuilt byte for byte, the new decision before the earlier import');
}
// A PR that EDITS an existing decision file (the new way) keeps its edit: OUT still holds the file's text at the commit that
// last changed OUT, so the file is the newer side (main chat 2026-12-05, same bug as help article 0288 on #1150).
{
  const gitRepo = () => {
    const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
    const g = (...a) => execFileSync('git', a, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
    g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base'); return { t, g };
  };
  const e2 = src.sections[1].entries[1], newText = '- **نص القرار بعد تعديله في ملفه** (اختبار).\n';
  { // the decision file edited and committed (a PR), OUT untouched: kept, and the rebuild carries it
    const { t, g } = gitRepo();
    wfs(t + '/' + e2.file, newText); g('commit', '-qam', 'edit the decision file');
    const out = execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { encoding: 'utf8' });
    assert.match(out, /was edited \(newer than/, out);
    assert.equal(rfs(t + '/' + e2.file, 'utf8'), newText, 'the edited decision file is kept');
    assert.ok(rfs(t + '/' + OUT, 'utf8').includes(newText) && !rfs(t + '/' + OUT, 'utf8').includes(e2.text), 'and OUT now has the edit');
  }
  { // OUT edited the old way and committed: imported into the file, as before
    const { t, g } = gitRepo();
    wfs(t + '/' + OUT, cases.edited); g('commit', '-qam', 'old-style edit of OUT');
    execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' });
    assert.equal(rfs(t + '/' + e2.file, 'utf8'), '- **نص معدّل** لقرار قديم (اختبار).\n');
  }
  { // both edited: a problem, nothing written
    const { t, g } = gitRepo();
    wfs(t + '/' + OUT, cases.edited); g('commit', '-qam', 'old-style edit of OUT');
    wfs(t + '/' + e2.file, newText); g('commit', '-qam', 'a PR edits the same decision file');
    let msg = '';
    try { execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' }); } catch (e) { msg = String(e.stderr); }
    assert.match(msg, /edited too/); assert.equal(rfs(t + '/' + e2.file, 'utf8'), newText, 'left untouched');
  }
}
// Same for a file of ANY name, not only 0000-NN.md: an imported "~" file or a new-style file edited by a later PR is kept,
// not imported a second time as "<prev>~00~01.md" (HR chat 2026-12-05: 0000-36~01.md showed twice).
{
  const gitRepo = () => {
    const t = mkTmp(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + DIR, t + '/' + DIR, { recursive: true }); cpSync(root + OUT, t + '/' + OUT);
    const g = (...a) => execFileSync('git', a, { cwd: t, stdio: 'pipe', env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' } });
    g('init', '-q', '-b', 'main'); g('add', '.'); g('commit', '-qm', 'base'); return { t, g };
  };
  const files = t => readdirSync(t + '/' + DIR, { recursive: true }).filter(f => f.endsWith('.md')).sort().join();
  const tilde = src.sections.flatMap(s => s.entries).find(e => /~\d{2}\.md$/.test(e.file));
  assert.ok(tilde, 'there is an imported "~" decision file to test with');
  for (const [label, setup] of [
    ['imported ~ file', () => ({ file: tilde.file })],
    ['new-style file', t => { const f = DIR + '/02-work-and-accounts/9999-12-31-zz-test.md'; wfs(t + '/' + f, '- **قرار بملف جديد قبل التعديل** (اختبار).\n'); return { file: f, build: true }; }],
  ]) {
    const { t, g } = gitRepo();
    const { file, build } = setup(t);
    if (build) { execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' }); g('add', '.'); g('commit', '-qm', 'the new file, built (Stamp versions)'); }
    const before = files(t), edited = '- **نص الملف بعد تعديله في PR** (اختبار ' + label + ').\n';
    wfs(t + '/' + file, edited); g('commit', '-qam', 'a PR edits ' + file);
    const out = execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { encoding: 'utf8' });
    assert.doesNotMatch(out, /imported a decision/, label + ': nothing imported: ' + out);
    assert.equal(files(t), before, label + ': no new decision file');
    assert.equal(rfs(t + '/' + file, 'utf8'), edited, label + ': the edit is kept');
    const built = rfs(t + '/' + OUT, 'utf8');
    assert.equal(built.split(edited).length, 2, label + ': the edited decision is in OUT once');
  }
}
const wf = readFileSync(root + '.github/workflows/stamp-versions.yml', 'utf8');
assert.ok(wf.indexOf('node scripts/build-generated.mjs') > 0 && wf.indexOf('node scripts/build-generated.mjs') < wf.indexOf('python3 scripts/stamp-versions.py') && readFileSync(root + 'scripts/build-generated.mjs', 'utf8').includes('build-owner-decisions.mjs'),
  'the Stamp versions workflow rebuilds OWNER-DECISIONS.md after every merge, before stamping');
assert.ok(readFileSync(root + 'CLAUDE.md', 'utf8').includes('docs/owner-decisions/'), 'CLAUDE.md tells chats where new decisions go');
console.log('owner-decisions-files: OK (' + n + ' decisions)');
