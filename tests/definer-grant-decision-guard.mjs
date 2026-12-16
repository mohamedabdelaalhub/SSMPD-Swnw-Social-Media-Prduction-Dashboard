// ci:fast
// SECURITY guard (20261216120000, owner «صلح نقاط الأمان»): every migration AFTER 20261216120000 must make an explicit grant decision for
// what it creates, so a new object never silently inherits the defaults again:
//   * a SECURITY DEFINER function → a «revoke … on function <name>» or «grant execute on function <name>» in the same file;
//   * a table → a «revoke … on … <name> … from» in the same file.
// An object handled in a loop / format() can be declared with a comment line «-- grant-decision: <name>». Older migrations are not checked
// (the live state of their objects was fixed by 20261216120000 itself). The checker is also run on built-in samples below.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

const CUTOFF = '20261216120000';
const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const bare = s => s.replace(/"/g, '').toLowerCase();

export function missingDecisions(sql) {
  const text = sql.replace(/\r/g, '');
  const declared = new Set([...text.matchAll(/^\s*--\s*grant-decision:\s*([A-Za-z0-9_."]+)/gim)].map(m => bare(m[1])));
  const has = (name, re) => declared.has(bare(name)) || re.test(text);
  const out = [];
  for (const m of text.matchAll(/create\s+(?:or\s+replace\s+)?function\s+([A-Za-z0-9_."]+)\s*\(/gi)) {
    const rest = text.slice(m.index);
    const head = rest.slice(0, (rest.search(/\bas\s+\$[A-Za-z_]*\$/i) + 1 || 2000));
    if (!/security\s+definer/i.test(head)) continue;
    const n = esc(bare(m[1]));
    if (!has(m[1], new RegExp(`(revoke[^;]*on\\s+function\\s+"?${n}"?\\s*\\(|grant\\s+execute\\s+on\\s+function\\s+"?${n}"?\\s*\\()`, 'i'))) out.push('function ' + bare(m[1]));
  }
  for (const m of text.matchAll(/create\s+table\s+(?:if\s+not\s+exists\s+)?([A-Za-z0-9_."]+)/gi)) {
    const n = esc(bare(m[1]));
    if (!has(m[1], new RegExp(`revoke[^;]*\\bon\\b[^;]*${n}\\b[^;]*\\bfrom\\b`, 'i'))) out.push('table ' + bare(m[1]));
  }
  return out;
}

// the checker itself
assert.deepEqual(missingDecisions(`create function public.f(a int) returns int language sql security definer as $$ select 1 $$;`), ['function public.f']);
assert.deepEqual(missingDecisions(`create function public.f(a int) returns int language sql security definer as $$ select 1 $$;
revoke all on function public.f(int) from public, anon;`), []);
assert.deepEqual(missingDecisions(`create or replace function public.g() returns int language sql security definer set search_path = pg_catalog as $f$ select 1 $f$;
grant execute on function public.g() to authenticated;`), []);
assert.deepEqual(missingDecisions(`create function public.h() returns int language sql as $$ select 1 $$;`), [], 'invoker functions are not checked');
assert.deepEqual(missingDecisions(`create table public.t(id int);`), ['table public.t']);
assert.deepEqual(missingDecisions(`create table if not exists clinic_x.t(id int);\nrevoke all on clinic_x.t, clinic_x.u from public, anon, authenticated;`), []);
assert.deepEqual(missingDecisions(`-- grant-decision: public.k\ncreate function public.k() returns int language sql security definer as $$ select 1 $$;`), []);
assert.deepEqual(missingDecisions(`create temp table x(id int);`), [], 'temp tables are not checked');

// the real migrations after the cutoff
const dir = new URL('../supabase/migrations/', import.meta.url);
const files = readdirSync(dir).filter(f => f.endsWith('.sql') && f.slice(0, 14) > CUTOFF).sort();
const bad = [];
for (const f of files) for (const m of missingDecisions(readFileSync(new URL(f, dir), 'utf8'))) bad.push(`${f}: ${m}`);
assert.deepEqual(bad, [], 'every new SECURITY DEFINER function / table needs an explicit revoke / grant in its migration (or «-- grant-decision: <name>»)');
// the cutoff migration itself is clean too
assert.deepEqual(missingDecisions(readFileSync(new URL(`${CUTOFF}_lock_definer_execute_anon.sql`, dir), 'utf8')), []);
console.log(`definer-grant-decision-guard: ok (${files.length} migration(s) after ${CUTOFF})`);
