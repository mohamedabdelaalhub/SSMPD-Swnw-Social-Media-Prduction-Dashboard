// «قرارات المالك» — one file per decision (main chat + owner 2026-12-04 «عايزين ننجز الموضوع دا بقا»): every PR used to
// append to the same section of docs/OWNER-DECISIONS.md, so each merge left the next PR in conflict. Now:
//
//   docs/owner-decisions/_header.md                    the top of the file (title + how to use it)
//   docs/owner-decisions/<NN>-<section>/_section.md    the section heading ("## ...")
//   docs/owner-decisions/<NN>-<section>/<file>.md      ONE decision each (a "- ..." bullet, any indented lines under it)
//
// A new decision = a NEW file `YYYY-MM-DD-<short-english-slug>.md` in the right section folder. Never edit
// docs/OWNER-DECISIONS.md: it is GENERATED from these files (sections by folder name, decisions by file name — the
// 0000-NN files are the decisions that existed on 2026-12-04, in their original order) after every merge to main by the
// "Stamp versions" workflow, and by anyone with:
//
//   node scripts/build-owner-decisions.mjs --write     regenerate docs/OWNER-DECISIONS.md
//   node scripts/build-owner-decisions.mjs --check     exit 1 if a decision is in OWNER-DECISIONS.md but has no file
import { readFileSync, readdirSync, writeFileSync, existsSync, statSync } from 'node:fs';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
export const DIR = 'docs/owner-decisions';
export const OUT = 'docs/OWNER-DECISIONS.md';

export function sources(base = root) {
  const dir = join(base, DIR);
  const read = f => readFileSync(f, 'utf8');
  const sections = readdirSync(dir).filter(d => /^\d{2}-[a-z0-9-]+$/.test(d) && statSync(join(dir, d)).isDirectory()).sort()
    .map(d => ({
      dir: d,
      title: read(join(dir, d, '_section.md')),
      entries: readdirSync(join(dir, d)).filter(f => f.endsWith('.md') && f !== '_section.md').sort()
        .map(f => ({ file: `${DIR}/${d}/${f}`, text: read(join(dir, d, f)) })),
    }));
  return { header: read(join(dir, '_header.md')), sections };
}

export function build(src) {
  for (const s of src.sections) for (const e of s.entries) {
    if (!/^- /.test(e.text)) throw new Error(e.file + ': a decision file must start with "- " (one bullet)');
    if (!e.text.endsWith('\n') || /\n\n/.test(e.text)) throw new Error(e.file + ': one decision, ending with one newline, no blank lines');
  }
  return src.header + src.sections.map(s => s.title + s.entries.map(e => e.text).join('')).join('\n');
}

// Every decision in the generated file must come from a file (a direct edit of OWNER-DECISIONS.md would be lost by the
// next regeneration, so it fails here with the way to do it instead). New files not yet in it are fine: the merge adds them.
export function check(generatedText, src) {
  const known = new Set(src.sections.flatMap(s => s.entries.map(e => e.text)));
  const titles = new Set(src.sections.map(s => s.title.trim()));
  const problems = [];
  if (!generatedText.startsWith(src.header)) problems.push('the top of ' + OUT + ' was edited: edit ' + DIR + '/_header.md instead');
  const body = generatedText.slice(src.header.length).split('\n');
  let cur = null;
  for (const line of body) {
    if (line.startsWith('## ')) { flush(cur); if (!titles.has(line.trim())) problems.push('section "' + line + '" has no folder in ' + DIR + '/'); cur = null; continue; }
    if (line.startsWith('- ')) { flush(cur); cur = [line]; continue; }
    if (line === '') { flush(cur); cur = null; continue; }
    if (cur) cur.push(line);
    else problems.push('a line outside any decision in ' + OUT + ': ' + line.slice(0, 100));
  }
  flush(cur);
  function flush(lines) {
    if (!lines || !lines.length) return;
    const text = lines.join('\n') + '\n';
    if (!known.has(text)) problems.push('this decision is in ' + OUT + ' but has no file in ' + DIR + '/<section>/ — add it as a NEW file YYYY-MM-DD-<slug>.md there and leave ' + OUT + ' alone (it is generated after merge):\n    ' + lines[0].slice(0, 140));
    lines.length = 0;
  }
  return problems;
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const src = sources();
  const out = build(src);
  if (process.argv.includes('--write')) {
    const old = existsSync(join(root, OUT)) ? readFileSync(join(root, OUT), 'utf8') : '';
    // Never drop a decision (owner rule 11): if one was written straight into OUT (an old-style PR merged after the
    // split), refuse to rebuild and say which — it must get its own file first.
    const lost = old ? check(old, src) : [];
    if (lost.length) { console.error('build-owner-decisions: NOT rebuilding ' + OUT + ' — it holds decisions with no file (they would be lost):\n- ' + lost.join('\n- ')); process.exit(1); }
    if (old !== out) { writeFileSync(join(root, OUT), out); console.log('build-owner-decisions: wrote ' + OUT); }
    else console.log('build-owner-decisions: ' + OUT + ' already up to date');
  } else if (process.argv.includes('--check')) {
    const problems = check(readFileSync(join(root, OUT), 'utf8'), src);
    if (problems.length) { console.error('OWNER-DECISIONS: ' + problems.join('\n- ')); process.exit(1); }
    console.log('build-owner-decisions: OK (' + src.sections.reduce((n, s) => n + s.entries.length, 0) + ' decisions in ' + src.sections.length + ' sections)');
  } else process.stdout.write(out);
}
