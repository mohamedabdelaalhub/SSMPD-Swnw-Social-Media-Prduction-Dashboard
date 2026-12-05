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
import { baselineReader } from './generated-baseline.mjs';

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

// Reads the generated file back into sections of decision texts (to find decisions written straight into it).
export function parse(generatedText, src) {
  const problems = [], sections = [];
  if (!generatedText.startsWith(src.header)) { problems.push('the top of ' + OUT + ' was edited: edit ' + DIR + '/_header.md instead'); return { sections, problems }; }
  let sec = null, cur = null;
  const flush = () => { if (cur && cur.length && sec) sec.entries.push(cur.join('\n') + '\n'); cur = null; };
  for (const line of generatedText.slice(src.header.length).split('\n')) {
    if (line.startsWith('## ')) { flush(); sec = { title: line + '\n', entries: [] }; sections.push(sec); continue; }
    if (line.startsWith('- ')) { flush(); cur = [line]; continue; }
    if (line === '') { flush(); continue; }
    if (cur) cur.push(line); else problems.push('a line outside any decision in ' + OUT + ': ' + line.slice(0, 100));
  }
  flush();
  return { sections, problems };
}

// A decision written straight into OUT (an old-style PR, before or after the split) is IMPORTED, never lost (owner rule 11):
//   - a decision with no file gets one right where it sits: "<previous file in that section>~NN.md" (sorts just after it);
//   - a legacy 0000-NN.md whose text was changed in OUT at that same place is updated in place.
// Anything else (a decision removed from OUT, a section that has no folder) is a problem: nothing is written.
// A file for an entry that sits right after `prev` in the generated file: "<prev>~NN<suffix>", and it must SORT between `prev`
// and the next file that already exists (the build reads the files in name order). When "~01" is already taken by the
// entry that comes after it (a decision added before an earlier import), go one level down: "<prev>~00~01".
export function nameBetween(stem, suffix, prev, taken) {
  const all = [...new Set(taken)].sort();
  const next = all.find(f => prev ? f > prev : true);
  for (;;) {
    for (let n = 1; n < 100; n++) {
      const name = stem + '~' + String(n).padStart(2, '0') + suffix;
      if (next && !(name < next)) break;
      if (!all.includes(name)) return name;
    }
    stem += '~00';
  }
}

// `baseline` (scripts/generated-baseline.mjs): a decision file whose text at the baseline is still what OUT holds was edited
// since (a PR's new way) — the file is kept, not overwritten with OUT's older copy.
export function importPlan(generatedText, src, baseline = null) {
  const { sections, problems } = parse(generatedText, src);
  const writes = [], keep = [];
  if (problems.length) return { writes, problems };
  for (const s of sections) {
    const folder = src.sections.find(f => f.title === s.title);
    if (!folder) { problems.push('section "' + s.title.trim() + '" has no folder in ' + DIR + '/ (add the folder with its _section.md first)'); continue; }
    const byText = new Map(folder.entries.map(e => [e.text, e]));
    const inOut = new Set(s.entries);
    const orphans = folder.entries.filter(e => !inOut.has(e.text) && /\/0000-\d{2}\.md$/.test(e.file));   // the split's own files, missing from OUT (a new or imported file may just not be in OUT yet)
    let prev = null, n = 0;
    for (const text of s.entries) {
      const known = byText.get(text);
      if (known) { prev = known.file; n = 0; continue; }
      // edited in place? the next file in file order right after `prev`, when its text is not in OUT and it is either a
      // legacy orphan or a file that already existed when OUT was last built (any name: an imported "~" file or a new-style
      // file edited by a later PR — HR chat 2026-12-05, 0000-36~01.md came back as a second copy 0000-36~00~01.md)
      const next = folder.entries[prev ? folder.entries.findIndex(e => e.file === prev) + 1 : 0];
      const nb = next && baseline ? baseline(next.file) : undefined;
      if (next && !inOut.has(next.text) && (orphans.includes(next) || nb !== undefined)) {
        const b = nb;
        if (b !== undefined && b === text) keep.push({ file: next.file, text });             // the file was edited: keep it
        else if (b !== undefined && b !== next.text) problems.push(next.file + ' was edited, and its decision in ' + OUT + ' was edited too (the old way): keep one of them by hand');
        else writes.push({ file: next.file, text });                                         // OUT was edited: import
        if (orphans.includes(next)) orphans.splice(orphans.indexOf(next), 1);
        prev = next.file; n = 0; continue;
      }
      const stem = prev ? prev.replace(/\.md$/, '') : DIR + '/' + folder.dir + '/0000-00';
      const name = nameBetween(stem, '.md', prev, [...folder.entries.map(e => e.file), ...writes.map(w => w.file)]);
      writes.push({ file: name, text });
      prev = name;
    }
    for (const o of orphans) problems.push('the decision in ' + o.file + ' is no longer in ' + OUT + ' (removing a decision needs the owner\'s order, rule 11) — restore it there or remove the file in the same PR with the owner\'s words');
  }
  return { writes, problems, keep };
}

// For CI: a decision written straight into OUT is fine (it will be imported); only what cannot be imported is a problem.
export function check(generatedText, src) { return importPlan(generatedText, src).problems; }

export function applyImport(generatedText, base = root) {
  const plan = importPlan(generatedText, sources(base), baselineReader(base, OUT));
  if (plan.problems.length) return plan;
  for (const w of plan.writes) writeFileSync(join(base, w.file), w.text);
  // proof: the files now give back exactly OUT (leaving out only new files that OUT does not have yet; a kept, edited
  // file counts as its OUT copy here — OUT is older than it, the rebuild takes the file)
  const src0 = sources(base), asOut = e => { const k = plan.keep.find(k => k.file === e.file); return k ? { ...e, text: k.text } : e; };
  const src = { ...src0, sections: src0.sections.map(s => ({ ...s, entries: s.entries.map(asOut) })) }, inOut = new Set(parse(generatedText, src).sections.flatMap(s => s.entries));
  const again = build({ ...src, sections: src.sections.map(s => ({ ...s, entries: s.entries.filter(e => inOut.has(e.text)) })) });
  if (again !== generatedText) plan.problems.push('after importing, ' + DIR + '/ does not rebuild ' + OUT + ' exactly (a decision was moved between sections?) — fix by hand');
  return plan;
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const old = existsSync(join(root, OUT)) ? readFileSync(join(root, OUT), 'utf8') : '';
  if (process.argv.includes('--write') || process.argv.includes('--import')) {
    // 1. decisions written straight into OUT get their own files (nothing is lost); 2. OUT is rebuilt from all files.
    const plan = old ? applyImport(old) : { writes: [], problems: [] };
    if (plan.problems.length) { console.error('build-owner-decisions: NOT rebuilding ' + OUT + ':\n- ' + plan.problems.join('\n- ')); process.exit(1); }
    for (const w of plan.writes) console.log('build-owner-decisions: imported a decision written straight into ' + OUT + ' → ' + w.file);
    for (const k of plan.keep || []) console.log('build-owner-decisions: ' + k.file + ' was edited (newer than ' + OUT + '): kept');
    if (process.argv.includes('--import')) process.exit(0);
    const out = build(sources());
    if (old !== out) { writeFileSync(join(root, OUT), out); console.log('build-owner-decisions: wrote ' + OUT); }
    else console.log('build-owner-decisions: ' + OUT + ' already up to date');
  } else if (process.argv.includes('--check')) {
    const src = sources(), problems = importPlan(old, src, baselineReader(root, OUT)).problems;
    if (problems.length) { console.error('OWNER-DECISIONS: ' + problems.join('\n- ')); process.exit(1); }
    console.log('build-owner-decisions: OK (' + src.sections.reduce((n, s) => n + s.entries.length, 0) + ' decisions in ' + src.sections.length + ' sections)');
  } else process.stdout.write(build(sources()));
}
