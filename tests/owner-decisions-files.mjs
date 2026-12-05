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
for (const s of src.sections) for (const e of s.entries) assert.match(e.file, /\/(0000-\d{2}|\d{4}-\d{2}-\d{2}-[a-z0-9-]+)\.md$/, 'decision file name: ' + e.file);
// main holds the generated file: on a branch with only NEW decision files it may lag (the merge adds them), never differ otherwise
const built = build(src);
const newOnly = src.sections.flatMap(s => s.entries).filter(e => !onDisk.includes(e.text));
if (!newOnly.length) assert.equal(onDisk, built, OUT + ' is exactly the build of ' + DIR + '/ (run: node scripts/build-owner-decisions.mjs --write)');

// a direct edit of OWNER-DECISIONS.md fails with the new way; a new decision FILE is fine before the merge rebuilds
const direct = onDisk.replace(/\n## الشغل والحسابات\n/, '\n- **قرار اتكتب في الملف الكبير مباشرة**\n\n## الشغل والحسابات\n');
const p = check(direct, src);
assert.equal(p.length, 1); assert.match(p[0], /add it as a NEW file YYYY-MM-DD-<slug>\.md/);
assert.match(check(onDisk.replace('# قرارات المالك', '# قرارات'), src)[0], /_header\.md/);
const withNew = { ...src, sections: src.sections.map((s, i) => i ? s : { ...s, entries: [...s.entries, { file: DIR + '/' + s.dir + '/2026-12-05-example.md', text: '- **مثال** قرار جديد (2026-12-05).\n' }] }) };
assert.deepEqual(check(onDisk, withNew), [], 'a new decision file before the merge is fine');
const rebuilt = build(withNew);
assert.ok(rebuilt.includes('- **مثال** قرار جديد (2026-12-05).\n\n## الشغل والحسابات'), 'a new file goes at the end of its own section');
assert.throws(() => build({ ...src, sections: [{ ...src.sections[0], entries: [{ file: 'x.md', text: 'no bullet\n' }] }] }), /must start with "- "/);
assert.throws(() => build({ ...src, sections: [{ ...src.sections[0], entries: [{ file: 'x.md', text: '- a\n\n- b\n' }] }] }), /one decision/);

// --write never drops a decision written straight into the generated file (an old-style PR merged after the split)
import { execFileSync } from 'node:child_process';
import { mkdtempSync, cpSync, writeFileSync as wfs, readFileSync as rfs } from 'node:fs';
import { tmpdir } from 'node:os';
{
  const t = mkdtempSync(tmpdir() + '/od-'); cpSync(root + 'scripts', t + '/scripts', { recursive: true }); cpSync(root + 'docs', t + '/docs', { recursive: true });
  wfs(t + '/' + OUT, direct);
  let failed = false;
  try { execFileSync(process.execPath, [t + '/scripts/build-owner-decisions.mjs', '--write'], { stdio: 'pipe' }); } catch (e) { failed = /would be lost/.test(String(e.stderr)); }
  assert.ok(failed, '--write refuses to rebuild while a decision has no file');
  assert.equal(rfs(t + '/' + OUT, 'utf8'), direct, 'the generated file is left untouched (nothing lost)');
}
const wf = readFileSync(root + '.github/workflows/stamp-versions.yml', 'utf8');
assert.ok(wf.indexOf('node scripts/build-generated.mjs') > 0 && wf.indexOf('node scripts/build-generated.mjs') < wf.indexOf('python3 scripts/stamp-versions.py') && readFileSync(root + 'scripts/build-generated.mjs', 'utf8').includes('build-owner-decisions.mjs'),
  'the Stamp versions workflow rebuilds OWNER-DECISIONS.md after every merge, before stamping');
assert.ok(readFileSync(root + 'CLAUDE.md', 'utf8').includes('docs/owner-decisions/'), 'CLAUDE.md tells chats where new decisions go');
console.log('owner-decisions-files: OK (' + n + ' decisions)');
