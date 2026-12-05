// «دليل الشرح» — one file per help article (main chat + owner 2026-12-04 «عايزين ننجز الموضوع دا بقا»). Every PR used to
// add its article to assets/js/dashboard-help-data.js next to the other articles of its tab (rule 13), so each merge left
// the next PR in conflict. Now the sources are:
//
//   assets/help/articles/<id>.json            ONE article each (the same object as before: id, title, tab, terms, meaning,
//                                              steps, links, reason, owner, fields …). 0001-…0327-<id>.json = the 327 articles
//                                              of 2026-12-04 in their original order.
//   assets/help/fields/<article>-<slug>.json  ONE field-help entry each (match, title, text, article[, tabs]);
//                                              0001-…0069-<article>.json = the 69 of 2026-12-04 in their order.
//   assets/help/_head.js                      the comment line at the top of the generated file.
//
// assets/js/dashboard-help-data.js is GENERATED from them — never edit it in a PR. The "Stamp versions" workflow rebuilds it
// after every merge to main (before stamping its "version"), and CI rebuilds it before the tests, so a PR only adds files.
// Order (CLAUDE.md rule 13, now automatic): a NEW article goes right after the last article with the same "tab" (several new
// ones of one tab: by file name); a new tab goes at the end. New field entries go at the end, by file name. The runtime API
// (window.SSMPDHelpData = {version, articles, fields}) and the bytes of the existing 396 entries are unchanged.
//
//   node scripts/build-help-data.mjs --write    rebuild assets/js/dashboard-help-data.js (keeps its current "version")
//   node scripts/build-help-data.mjs --check    exit 1 if the generated file has an entry with no source file (a direct edit)
import { readFileSync, readdirSync, writeFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { nameBetween } from './build-owner-decisions.mjs';
import { baselineReader } from './generated-baseline.mjs';

const root = new URL('..', import.meta.url).pathname;
export const SRC = 'assets/help';
export const OUT = 'assets/js/dashboard-help-data.js';
const LEGACY = /^\d{4}-/;

const indent = t => t.replace(/\n$/, '').split('\n').map(l => '    ' + l).join('\n');
// Legacy files are kept byte for byte; a new file is written canonically (2-space JSON), whatever its own formatting.
const textOf = (name, raw) => LEGACY.test(name) ? raw : JSON.stringify(JSON.parse(raw), null, 2) + '\n';

export function sources(base = root) {
  const load = sub => readdirSync(join(base, SRC, sub)).filter(f => f.endsWith('.json')).sort().map(f => {
    const raw = readFileSync(join(base, SRC, sub, f), 'utf8');
    let obj;
    try { obj = JSON.parse(raw); } catch (e) { throw new Error(`${SRC}/${sub}/${f}: not valid JSON (${e.message})`); }
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) throw new Error(`${SRC}/${sub}/${f}: must be one JSON object`);
    return { file: `${SRC}/${sub}/${f}`, name: f, obj, text: textOf(f, raw) };
  });
  return { head: readFileSync(join(base, SRC, '_head.js'), 'utf8'), articles: load('articles'), fields: load('fields') };
}

export function order(articles) {
  const legacy = articles.filter(a => LEGACY.test(a.name)), fresh = articles.filter(a => !LEGACY.test(a.name));
  const out = legacy.slice();
  for (const a of fresh) {
    if (a.name !== a.obj.id + '.json') throw new Error(`${a.file}: a new article file is named after its id: ${a.obj.id}.json`);
    let at = -1;
    for (let i = 0; i < out.length; i++) if (out[i].obj.tab === a.obj.tab) at = i;
    out.splice(at < 0 ? out.length : at + 1, 0, a);
  }
  const ids = out.map(a => a.obj.id), dup = ids.filter((id, i) => ids.indexOf(id) !== i);
  if (dup.length) throw new Error('duplicate help article id(s): ' + dup.join(', '));
  return out;
}

export function build(src, version) {
  for (const f of src.fields) if (!f.obj.article || !f.obj.match) throw new Error(f.file + ': a field entry needs "match" and "article"');
  return src.head + 'window.SSMPDHelpData={\n' + `  "version": ${JSON.stringify(version)},\n` + '  "articles": [\n' +
    order(src.articles).map(a => indent(a.text)).join(',\n') + '\n  ],\n  "fields": [\n' +
    src.fields.map(f => indent(f.text)).join(',\n') + '\n  ]\n};\n';
}

export const versionOf = text => (/^  "version": ("[^"]*"),$/m.exec(text || '') || [, '"h-0"'])[1].slice(1, -1);

// Reads the generated file back into its entries: each top-level object of "articles" / "fields", with its raw text
// (dedented by 4, as the source files hold it) so an imported entry keeps its exact bytes.
export function entriesOf(generatedText) {
  const ctx = {};
  new Function('window', generatedText)(ctx);
  const d = ctx.SSMPDHelpData;
  const raws = key => {
    const at = generatedText.indexOf('\n  "' + key + '": [');
    const out = [];
    if (at < 0) return out;
    let i = generatedText.indexOf('[', at) + 1, depth = 0, inStr = false, start = -1;
    for (; i < generatedText.length; i++) {
      const c = generatedText[i];
      if (inStr) { if (c === '\\') i++; else if (c === '"') inStr = false; continue; }
      if (c === '"') { inStr = true; continue; }
      if (c === '{' || c === '[') { if (depth === 0 && c === '{') start = i; depth++; continue; }
      if (c === '}' || c === ']') {
        if (depth === 0) break;                         // the end of this array
        depth--;
        if (depth === 0 && c === '}') {
          const block = '    ' + generatedText.slice(start, i + 1);
          const lines = block.split('\n');
          out.push(lines.every(l => l.startsWith('    ')) ? lines.map(l => l.slice(4)).join('\n') + '\n' : null);
        }
      }
    }
    return out;
  };
  const ar = raws('articles'), fr = raws('fields');
  return {
    articles: d.articles.map((obj, k) => ({ obj, raw: ar[k] && JSON.stringify(JSON.parse(ar[k])) === JSON.stringify(obj) ? ar[k] : JSON.stringify(obj, null, 2) + '\n' })),
    fields: d.fields.map((obj, k) => ({ obj, raw: fr[k] && JSON.stringify(JSON.parse(fr[k])) === JSON.stringify(obj) ? fr[k] : JSON.stringify(obj, null, 2) + '\n' })),
  };
}

// An entry written straight into OUT (an old-style PR, before or after the split) is IMPORTED, never lost (owner rule 11):
//   - an article whose id has a file but different content → that file gets the new content (edited in place);
//   - an article or field entry with no file → a file right where it sits: "<previous file>~NN-<id>.json"
//     ("<previous file>~NN.json" for a field entry), so the rebuild keeps it in the same place;
//   - a field entry of the split (NNNN-…) that is gone while a new one sits at its place → updated in place.
// A split entry (NNNN-…) that is no longer in OUT at all is a problem (removing help needs the owner's order): nothing is written.
const LEG = /^\d{4}-/;
// `baseline` (scripts/generated-baseline.mjs) tells which side changed when a file and its entry in OUT differ: an entry
// whose OUT copy is still the file's text at the baseline means the FILE was edited (a PR's new way) — the file is kept.
export function importPlan(generatedText, src, baseline = null) {
  const got = entriesOf(generatedText), writes = [], problems = [], keep = [];
  const J = JSON.stringify;
  const side = (file, outObj, curObj) => {
    const b = baseline ? baseline(file) : undefined;
    if (b === undefined) return 'out';
    let bo; try { bo = JSON.parse(b); } catch { return 'out'; }
    return J(bo) === J(outObj) ? 'source' : J(bo) === J(curObj) ? 'out' : 'both';
  };
  const take = (x, e) => {   // OUT's entry `e` sits where file `x` is, with other content: which one is the edit?
    const who = side(x.file, e.obj, x.obj);
    if (who === 'source') keep.push({ file: x.file, obj: e.obj, raw: e.raw });
    else if (who === 'both') problems.push(`${x.file} was edited, and its entry in ${OUT} was edited too (the old way): keep one of them by hand`);
    else writes.push({ file: x.file, text: e.raw });
  };
  const plan = (kind, list, items, keyOf, nameFor) => {
    const byKey = new Map(keyOf ? items.map(x => [keyOf(x.obj), x]) : []);
    const byContent = new Map(items.map(x => [JSON.stringify(x.obj), x]));
    const seen = new Set();
    let prev = null, n = 0;
    for (const e of list) {
      const content = JSON.stringify(e.obj);
      let hit = byContent.get(content);
      if (hit) { seen.add(hit); prev = hit; n = 0; continue; }
      const sameKey = keyOf && byKey.get(keyOf(e.obj));
      if (sameKey && !seen.has(sameKey)) { take(sameKey, e); seen.add(sameKey); prev = sameKey; n = 0; continue; }
      if (!keyOf) {   // field entries have no id: the split's next entry after `prev`, if it is gone from OUT, was edited here
        const next = items[prev ? items.indexOf(prev) + 1 : 0];
        if (next && (LEG.test(next.name) || (baseline && baseline(next.file) !== undefined)) && !list.some(x => JSON.stringify(x.obj) === JSON.stringify(next.obj)) && !seen.has(next)) {
          take(next, e); seen.add(next); prev = next; n = 0; continue;
        }
      }
      if (prev && !LEG.test(prev.name)) { problems.push(`${kind} "${keyOf ? keyOf(e.obj) : e.obj.match}" was written straight into ${OUT} after a new-style entry; add it as its own file in ${SRC}/${kind}/`); continue; }
      const stem = prev ? prev.file.replace(/\.json$/, '') : `${SRC}/${kind}/0000`;
      // legacy-ordered files only (a new <id>.json is placed by its tab, not by name)
      const file = nameBetween(stem, nameFor(e.obj) + '.json', prev && prev.file, [...items, ...writes].map(x => x.file).filter(f => LEG.test(f.split('/').pop())));
      writes.push({ file, text: e.raw });
      prev = { file, name: file.split('/').pop() };
    }
    // the split's own files only (an imported '~' file or a new file may just not be in OUT yet: the merge adds it)
    for (const x of items) if (!seen.has(x) && /^\d{4}-[^~]*\.json$/.test(x.name) && !writes.some(w => w.file === x.file))
      problems.push(`${x.file} is no longer in ${OUT} (removing help needs the owner's order, rule 11) — restore it there, or remove the file with the owner's words`);
  };
  plan('articles', got.articles, src.articles, o => o.id, o => '-' + o.id);
  plan('fields', got.fields, src.fields, null, () => '');
  return { writes, problems, keep };
}

// For CI: an entry written straight into OUT is fine (it will be imported after merge); only what cannot be imported fails.
export function check(generatedText, src) { return importPlan(generatedText, src).problems; }

export function applyImport(generatedText, base = root) {
  const plan = importPlan(generatedText, sources(base), baselineReader(base, OUT));
  if (plan.problems.length) return plan;
  for (const w of plan.writes) writeFileSync(join(base, w.file), w.text);
  // proof: the files now give back OUT's entries exactly, in order (leaving out only new files OUT does not have yet)
  // (a kept, edited file counts as its OUT copy here: OUT is older than it, the rebuild below takes the file)
  const asOut = x => { const k = plan.keep.find(k => k.file === x.file); return k ? { ...x, obj: k.obj, text: k.raw } : x; };
  const src0 = sources(base), src = { ...src0, articles: src0.articles.map(asOut), fields: src0.fields.map(asOut) }, got = entriesOf(generatedText);
  const want = new Set(got.articles.map(e => JSON.stringify(e.obj))), wantF = new Set(got.fields.map(e => JSON.stringify(e.obj)));
  const kept = { ...src, articles: src.articles.filter(a => want.has(JSON.stringify(a.obj))), fields: src.fields.filter(f => wantF.has(JSON.stringify(f.obj))) };
  const again = build(kept, versionOf(generatedText));
  const ctx = {}; new Function('window', again)(ctx);
  const same = JSON.stringify(ctx.SSMPDHelpData.articles) === JSON.stringify(got.articles.map(e => e.obj)) && JSON.stringify(ctx.SSMPDHelpData.fields) === JSON.stringify(got.fields.map(e => e.obj));
  if (!same) plan.problems.push(`after importing, ${SRC}/ does not rebuild the entries of ${OUT} in the same order — fix by hand`);
  plan.bytes = again === generatedText;
  return plan;
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const out = join(root, OUT), old = existsSync(out) ? readFileSync(out, 'utf8') : '';
  if (process.argv.includes('--check')) {
    const src = sources(), problems = importPlan(old, src, baselineReader(root, OUT)).problems;
    if (problems.length) { console.error('dashboard-help-data: ' + problems.join('\n- ')); process.exit(1); }
    console.log(`build-help-data: OK (${src.articles.length} articles, ${src.fields.length} field entries)`);
  } else if (process.argv.includes('--write') || process.argv.includes('--import')) {
    // 1. entries written straight into OUT get their own files (nothing is lost); 2. OUT is rebuilt from all files.
    const plan = old ? applyImport(old) : { writes: [], problems: [] };
    if (plan.problems.length) { console.error('build-help-data: NOT rebuilding ' + OUT + ':\n- ' + plan.problems.join('\n- ')); process.exit(1); }
    for (const w of plan.writes) console.log('build-help-data: imported an entry written straight into ' + OUT + ' → ' + w.file);
    for (const k of plan.keep || []) console.log('build-help-data: ' + k.file + ' was edited (newer than ' + OUT + '): kept');
    if (process.argv.includes('--import')) process.exit(0);
    const text = build(sources(), versionOf(old));
    if (text !== old) { writeFileSync(out, text); console.log('build-help-data: wrote ' + OUT); }
    else console.log('build-help-data: ' + OUT + ' already up to date');
  } else process.stdout.write(build(sources(), versionOf(old)));
}
