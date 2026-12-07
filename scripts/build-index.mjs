// index.html — one file per script / stylesheet (main chat 7 + owner 2026-12-07, after measuring: 12 of 71 PRs had to
// resolve a conflict in index.html and 10 in tests/index-assets.txt — two PRs adding next to each other, or a PR adding a
// line next to one the "Stamp versions" commit had just re-stamped). Same idea as assets/help and docs/owner-decisions:
//
//   assets/index/_page.html        the page, with one marker per run of asset lines: <!-- @assets head-top -->, …
//   assets/index/<name>.json       ONE line of the page each, named after the asset's file name:
//                                    {"src": "assets/js/finance/finance-cash.js", "after": "finance-accounts.js"}
//                                  "after" = the name of the line it loads right after (load order!); the first line of a
//                                  run has {"run": "<run>"} instead. A line that is not a plain local script/stylesheet
//                                  (CDN script, icon) keeps its exact text: {"line": "<script async src=…></script>", …}.
//
// index.html and tests/index-assets.txt are GENERATED — never edit them in a PR (scripts/generated-guard.mjs). A new
// script/stylesheet = one new file with "after". Two new files with the same "after" both go right after it (by name),
// before the line that was already there. The ?v= stamps are kept from the current index.html (a new line gets ?v=1);
// "Stamp versions" computes them after merge, as before.
//
//   node scripts/build-index.mjs --write   import lines written straight into index.html (old-style PRs), then rebuild
//   node scripts/build-index.mjs --check   problems only (a line removed from index.html, a broken "after")
//   node scripts/build-index.mjs --split   one-time: create assets/index/ from the current index.html
import { readFileSync, writeFileSync, existsSync, readdirSync, mkdirSync } from 'node:fs';
import { join, basename } from 'node:path';
import { baselineReader } from './generated-baseline.mjs';

const root = new URL('..', import.meta.url).pathname;
export const DIR = 'assets/index';
export const OUT = 'index.html';
export const LIST = 'tests/index-assets.txt';
const PAGE = DIR + '/_page.html';
const MARK = /^<!-- @assets ([a-z-]+) -->$/;

// one line of index.html → {name, src?|line?, v?}
const SCRIPT = /^<script src="([^"?]+)\?v=([^"]+)"><\/script>$/, STYLE = /^<link rel="stylesheet" href="([^"?]+)\?v=([^"]+)">$/;
export function parseLine(text) {
  let m = SCRIPT.exec(text) || STYLE.exec(text);
  if (m && /^assets\/.+\.(js|css)$|^[a-z][a-z0-9-]*\.js$/.test(m[1])) return { name: basename(m[1]), src: m[1], v: m[2] };
  const u = /(?:src|href)="([^"?]+)/.exec(text);
  if (u && /^<(script|link)\b/.test(text)) return { name: basename(u[1]), line: text };
  return null;
}
export function lineOf(e, tokens) {
  if (e.obj.line) return e.obj.line;
  const v = tokens.get(e.obj.src) || '1';
  return e.obj.src.endsWith('.css') ? `<link rel="stylesheet" href="${e.obj.src}?v=${v}">` : `<script src="${e.obj.src}?v=${v}"></script>`;
}

export function sources(base = root) {
  const page = readFileSync(join(base, PAGE), 'utf8');
  const entries = readdirSync(join(base, DIR)).filter(f => f.endsWith('.json')).sort().map(f => {
    const raw = readFileSync(join(base, DIR, f), 'utf8');
    let obj; try { obj = JSON.parse(raw); } catch (e) { throw new Error(`${DIR}/${f}: not valid JSON (${e.message})`); }
    const name = f.slice(0, -5);
    if (!obj.src === !obj.line) throw new Error(`${DIR}/${f}: needs exactly one of "src" or "line"`);
    if (obj.src && basename(obj.src) !== name) throw new Error(`${DIR}/${f}: a file is named after its asset: ${basename(obj.src)}.json`);
    if (!obj.after === !obj.run) throw new Error(`${DIR}/${f}: needs "after" (the line it loads after) — or "run" for the first line of a run`);
    return { file: `${DIR}/${f}`, name, obj, text: raw };
  });
  return { page, entries };
}

// entries in page order, per run. A line goes right after its "after"; several lines after the same one: the smaller
// chain first (a newly added line before the line that was already there), then by name.
export function order(src) {
  const by = new Map(src.entries.map(e => [e.name, e]));
  const kids = new Map(), runs = new Map();
  for (const e of src.entries) {
    if (e.obj.run) { if (runs.has(e.obj.run)) throw new Error(`two first lines for run "${e.obj.run}": ${runs.get(e.obj.run).file}, ${e.file}`); runs.set(e.obj.run, e); continue; }
    if (!by.has(e.obj.after)) throw new Error(`${e.file}: "after": "${e.obj.after}" is not a line of the page (no ${DIR}/${e.obj.after}.json)`);
    (kids.get(e.obj.after) || kids.set(e.obj.after, []).get(e.obj.after)).push(e);
  }
  const size = new Map(), sz = (e, seen = new Set()) => {
    if (size.has(e.name)) return size.get(e.name);
    if (seen.has(e.name)) throw new Error(`"after" goes round in a circle at ${e.file}`);
    seen.add(e.name);
    let n = 1; for (const k of kids.get(e.name) || []) n += sz(k, seen);
    size.set(e.name, n); return n;
  };
  const out = new Map(), placed = new Set();
  for (const [run, first] of runs) {
    const list = [], stack = [first];
    while (stack.length) {
      const e = stack.pop(); list.push(e); placed.add(e.name);
      const ks = (kids.get(e.name) || []).slice().sort((a, b) => sz(a) - sz(b) || (a.name < b.name ? -1 : 1));
      for (let i = ks.length - 1; i >= 0; i--) stack.push(ks[i]);
    }
    out.set(run, list);
  }
  const lost = src.entries.filter(e => !placed.has(e.name));
  if (lost.length) throw new Error('not reachable from the first line of any run (an "after" circle?): ' + lost.map(e => e.file).join(', '));
  return out;
}

// the ?v= stamps of the current index.html, by src
export function tokensOf(html) {
  const t = new Map();
  for (const l of (html || '').split('\n')) { const p = parseLine(l); if (p && p.src) t.set(p.src, p.v); }
  return t;
}

export function build(src, tokens) {
  const runs = order(src);
  const used = new Set();
  const html = src.page.split('\n').map(l => {
    const m = MARK.exec(l); if (!m) return l;
    if (!runs.has(m[1])) throw new Error(`${PAGE}: marker for run "${m[1]}" but no ${DIR} file has "run": "${m[1]}"`);
    used.add(m[1]);
    return runs.get(m[1]).map(e => lineOf(e, tokens)).join('\n');
  }).join('\n');
  for (const r of runs.keys()) if (!used.has(r)) throw new Error(`run "${r}" has no marker in ${PAGE}`);
  return html;
}

// tests/index-assets.txt: every local js/css the page loads, sorted (LC_ALL=C), as tests/index-assets-guard.cjs reads it
export function listOf(html) {
  const loaded = new Set(html.match(/assets\/[a-z]+\/(?:[a-z][a-z0-9-]*\/)?[A-Za-z0-9._-]+\.(?:js|css)/g) || []);
  return [...loaded].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0)).join('\n') + '\n';
}

// index.html → runs of parsed lines (page lines that are not assets stay in the skeleton)
export function parsePage(html) {
  const lines = html.split('\n'), runs = [], page = [];
  let cur = null;
  const RUN_NAMES = ['head-top', 'head', 'body'];
  for (const l of lines) {
    const p = parseLine(l);
    if (p) { if (!cur) { cur = { name: RUN_NAMES[runs.length] || 'run-' + (runs.length + 1), lines: [] }; runs.push(cur); page.push(`<!-- @assets ${cur.name} -->`); } cur.lines.push(p); }
    else { cur = null; page.push(l); }
  }
  return { page: page.join('\n'), runs };
}

// Lines written straight into index.html (an old-style PR) are IMPORTED into their own file, at the same place; a line
// whose file was edited since index.html was last built is kept (the file is newer); a line no longer in index.html whose
// file existed when it was last built is a problem (removing a script needs the owner's order, rule 11).
export function importPlan(html, src, baseline = null) {
  const writes = [], problems = [], keep = [];
  const { runs } = parsePage(html);
  const by = new Map(src.entries.map(e => [e.name, e])), inHtml = new Set();
  for (const r of runs) {
    let prev = null;
    for (const p of r.lines) {
      inHtml.add(p.name);
      const have = by.get(p.name);
      if (!have) {
        // its file existed when index.html was last built → the PR deleted it: a removal (rule 11), not a new line
        if (baseline && baseline(`${DIR}/${p.name}.json`) !== undefined) {
          problems.push(`${DIR}/${p.name}.json was deleted: ${OUT} would stop loading ${p.src || p.name} (removing a script/stylesheet needs the owner's order, rule 11) — put the file back, or remove it with the owner's words`);
          prev = p.name; continue;
        }
        const obj = p.src ? { src: p.src } : { line: p.line };
        Object.assign(obj, prev ? { after: prev } : { run: r.name });
        writes.push({ file: `${DIR}/${p.name}.json`, text: JSON.stringify(obj, null, 2) + '\n' });
      } else if (p.line && have.obj.line !== p.line) {
        const b = baseline ? baseline(have.file) : undefined;
        const was = b === undefined ? undefined : JSON.parse(b).line;
        if (was === p.line) keep.push(have.file);
        else if (was !== undefined && was !== have.obj.line) problems.push(`${have.file} was edited, and its line in ${OUT} was edited too (the old way): keep one of them by hand`);
        else writes.push({ file: have.file, text: JSON.stringify({ ...have.obj, line: p.line }, null, 2) + '\n' });
      }
      prev = p.name;
    }
  }
  for (const e of src.entries) if (!inHtml.has(e.name)) {
    const existed = baseline ? baseline(e.file) !== undefined : false;
    if (existed) problems.push(`${e.file} is no longer loaded by ${OUT} (removing a script/stylesheet needs the owner's order, rule 11) — put it back, or remove the file with the owner's words`);
  }
  return { writes, problems, keep };
}

export function applyImport(html, base = root) {
  const plan = importPlan(html, sources(base), baselineReader(base, OUT));
  if (plan.problems.length) return plan;
  for (const w of plan.writes) writeFileSync(join(base, w.file), w.text);
  // proof: the files give back index.html's own lines in the same order (lines of new files not in it yet left out;
  // a kept, edited file counts as its old line)
  const src = sources(base), { runs } = parsePage(html), tokens = tokensOf(html);
  const inHtml = new Set(runs.flatMap(r => r.lines.map(p => p.name)));
  const kept = new Set(plan.keep);
  const ordered = order(src);
  for (const r of runs) {
    const got = (ordered.get(r.name) || []).filter(e => inHtml.has(e.name)).map(e => kept.has(e.file) ? null : lineOf(e, tokens));
    const want = r.lines.map(p => (by => kept.has(by) ? null : (p.line || lineOf({ obj: { src: p.src } }, tokens)))(`${DIR}/${p.name}.json`));
    if (JSON.stringify(got) !== JSON.stringify(want)) { plan.problems.push(`after importing, ${DIR}/ does not give back the lines of ${OUT} in the same order (run "${r.name}") — a line was moved in ${OUT}? set its "after" in its file`); break; }
  }
  return plan;
}

// one-time split of the current index.html
export function split(html, base = root) {
  const { page, runs } = parsePage(html);
  mkdirSync(join(base, DIR), { recursive: true });
  writeFileSync(join(base, PAGE), page);
  const names = new Set();
  for (const r of runs) {
    let prev = null;
    for (const p of r.lines) {
      if (names.has(p.name)) throw new Error('two lines with the same file name: ' + p.name);
      names.add(p.name);
      const obj = p.src ? { src: p.src } : { line: p.line };
      Object.assign(obj, prev ? { after: prev } : { run: r.name });
      writeFileSync(join(base, DIR, p.name + '.json'), JSON.stringify(obj, null, 2) + '\n');
      prev = p.name;
    }
  }
  return { runs: runs.map(r => [r.name, r.lines.length]), files: names.size };
}

const isMain = process.argv[1] && new URL(import.meta.url).pathname === process.argv[1];
if (isMain) {
  const out = join(root, OUT), old = existsSync(out) ? readFileSync(out, 'utf8') : '';
  if (process.argv.includes('--split')) {
    const r = split(old);
    console.log('build-index: split ' + OUT + ' into ' + r.files + ' files in ' + DIR + '/ (' + r.runs.map(x => x.join(': ')).join(', ') + ')');
  } else if (process.argv.includes('--check')) {
    const p = importPlan(old, sources(), baselineReader(root, OUT));
    if (p.problems.length) { console.error('build-index: ' + p.problems.join('\n- ')); process.exit(1); }
    console.log('build-index: OK');
  } else {
    const plan = applyImport(old);
    if (plan.problems.length) { console.error('build-index: NOT rebuilding ' + OUT + ':\n- ' + plan.problems.join('\n- ')); process.exit(1); }
    for (const w of plan.writes) console.log('build-index: imported a line written straight into ' + OUT + ' → ' + w.file);
    for (const k of plan.keep) console.log('build-index: ' + k + ' was edited (newer than ' + OUT + '): kept');
    const html = build(sources(), tokensOf(old));
    if (html !== old) { writeFileSync(out, html); console.log('build-index: wrote ' + OUT); } else console.log('build-index: ' + OUT + ' already up to date');
    const list = listOf(html), lp = join(root, LIST);
    if (!existsSync(lp) || readFileSync(lp, 'utf8') !== list) { writeFileSync(lp, list); console.log('build-index: wrote ' + LIST); } else console.log('build-index: ' + LIST + ' already up to date');
  }
}
