// ci:fast
// A table rule keeps its function by identity: renaming the function (or taking EXECUTE away from authenticated) leaves the rule calling
// something no signed-in account may run, and every read of the table fails (2026-12: 7 tables after 20261218610000). Every migration after
// the fix that renames, moves, drops or revokes a function used in a «create policy» must re-point the rule and say so in a comment line
// «-- policy-checked: <name>». The live check for what text cannot see (loops, format()) is tests/policy-function-grants-live.sql.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

const CUTOFF = '20261224020000';
const noComments = s => s.replace(/--[^\n]*/g, '');
const bare = s => s.replace(/"/g, '').toLowerCase().replace(/^public\./, '');
const NOT_FN = new Set(['using', 'check', 'exists', 'select', 'and', 'or', 'not', 'in', 'any', 'all', 'coalesce', 'array', 'policy', 'on']);

export function policyFunctions(sql) {
  const out = new Set(), text = noComments(sql);
  const chunks = [...text.matchAll(/(create|alter)\s+policy[^;]*;/gi), ...text.matchAll(/\bv_(read|create|update|delete)\s*:?=[^;]*;/gi)].map(m => m[0]);
  for (const c of chunks) for (const m of c.matchAll(/([a-z_][a-z0-9_]*\.)?([a-z_][a-z0-9_]*)\(/gi)) {
    const name = bare((m[1] || '') + m[2]);
    if (!NOT_FN.has(name) && !name.startsWith('auth.')) out.add(name);
  }
  return out;
}

export function brokenBy(sql, used) {
  const text = noComments(sql), bad = new Set();
  const checked = new Set([...sql.matchAll(/^\s*--\s*policy-checked:\s*([A-Za-z0-9_."]+)/gim)].map(m => bare(m[1])));
  const add = n => { n = bare(n); if (used.has(n) && !checked.has(n)) bad.add(n); };
  for (const m of text.matchAll(/alter\s+function\s+([\w."]+)\s*\([^)]*\)\s*(rename\s+to|set\s+schema)/gi)) add(m[1]);
  for (const m of text.matchAll(/drop\s+function\s+(?:if\s+exists\s+)?([\w."]+)/gi)) add(m[1]);
  for (const m of text.matchAll(/revoke\s+[^;]*?\bon\s+function\s+([^;]*?)\bfrom\b([^;]*);/gi)) {
    if (!/\bauthenticated\b/i.test(m[2])) continue;
    for (const f of m[1].matchAll(/([\w."]+)\s*\(/g)) {
      const n = bare(f[1]).replace(/[.]/g, '\\.');
      if (!new RegExp(`grant\\s+[^;]*on\\s+function[^;]*\\b${n}\\s*\\([^;]*\\bto\\b[^;]*authenticated`, 'i').test(text.slice(m.index))) add(f[1]);
    }
  }
  return [...bad];
}

// the checker itself
const used = policyFunctions('create policy a on public.t for select using (public.money_scope() = \'all\' and clinic_x.can(id));');
assert.deepEqual([...used].sort(), ['clinic_x.can', 'money_scope']);
assert.deepEqual(brokenBy('alter function public.money_scope() rename to old_scope;', used), ['money_scope']);
assert.deepEqual(brokenBy('revoke all on function public.money_scope() from authenticated;', used), ['money_scope']);
assert.deepEqual(brokenBy('revoke all on function public.money_scope() from public, authenticated;\ngrant execute on function public.money_scope() to authenticated;', used), []);
assert.deepEqual(brokenBy('-- policy-checked: public.money_scope\nalter function public.money_scope() rename to old_scope;', used), []);
assert.deepEqual(brokenBy('revoke all on function public.money_scope() from public, anon;', used), []);

const root = new URL('../supabase/', import.meta.url);
const list = d => readdirSync(new URL(d, root)).filter(f => f.endsWith('.sql')).map(f => d + f);
const read = f => readFileSync(new URL(f, root), 'utf8');
const all = new Set();
for (const f of ['setup.sql', ...list('live-capture/'), ...list('migrations/')]) for (const n of policyFunctions(read(f))) all.add(n);
assert(all.has('money_scope'));
assert(brokenBy(read('migrations/20261218610000_system_supervisor.sql'), all).includes('money_scope'), 'the guard sees the file that broke the rules');
const bad = list('migrations/').filter(f => f.slice(11, 25) > CUTOFF).flatMap(f => brokenBy(read(f), all).map(n => `${f}: ${n}`));
assert.deepEqual(bad, [], 'a function used in a table rule was renamed / dropped / revoked: re-point the rule, then add «-- policy-checked: <name>»');
console.log('policy-function-guard: ok');
