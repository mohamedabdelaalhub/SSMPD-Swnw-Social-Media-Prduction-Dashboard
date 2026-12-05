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

// The generated file may LAG the sources (a PR adds a file; the merge rebuilds) but must never hold an entry that has no
// source file: that is a direct edit, and the next rebuild would drop it (owner rule 11) — so it fails with the new way.
export function check(generatedText, src) {
  const ctx = {};
  new Function('window', generatedText)(ctx);
  const d = ctx.SSMPDHelpData, problems = [];
  const art = new Map(src.articles.map(a => [a.obj.id, JSON.stringify(a.obj)]));
  for (const a of d.articles) {
    if (!art.has(a.id)) problems.push(`help article "${a.id}" is in ${OUT} but has no file — add it as ${SRC}/articles/${a.id}.json (same JSON object) and do not edit ${OUT} (it is generated after merge)`);
    else if (art.get(a.id) !== JSON.stringify(a)) problems.push(`help article "${a.id}" was edited in ${OUT} — edit its file in ${SRC}/articles/ instead (${OUT} is generated)`);
  }
  const fl = new Set(src.fields.map(f => JSON.stringify(f.obj)));
  for (const f of d.fields) if (!fl.has(JSON.stringify(f))) problems.push(`help field "${f.match}" (${f.article}) is in ${OUT} but has no file — add it as ${SRC}/fields/${f.article}-<slug>.json and do not edit ${OUT}`);
  return problems;
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const out = join(root, OUT), old = existsSync(out) ? readFileSync(out, 'utf8') : '';
  const src = sources();
  if (process.argv.includes('--check')) {
    const problems = check(old, src);
    if (problems.length) { console.error('dashboard-help-data: ' + problems.join('\n- ')); process.exit(1); }
    console.log(`build-help-data: OK (${src.articles.length} articles, ${src.fields.length} field entries)`);
  } else {
    const text = build(src, versionOf(old));
    if (process.argv.includes('--write')) {
      // Never drop an article (owner rule 11): an old-style direct edit of OUT must get its own file first.
      const lost = old ? check(old, src) : [];
      if (lost.length) { console.error('build-help-data: NOT rebuilding ' + OUT + ' — it holds help entries with no file (they would be lost):\n- ' + lost.join('\n- ')); process.exit(1); }
      if (text !== old) { writeFileSync(out, text); console.log('build-help-data: wrote ' + OUT); }
      else console.log('build-help-data: ' + OUT + ' already up to date');
    } else process.stdout.write(text);
  }
}
