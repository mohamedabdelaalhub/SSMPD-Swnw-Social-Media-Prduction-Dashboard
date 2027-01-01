// ci:fast
// Every new table and every new function of the app says at which level it lives: entity, branch, or shared (20261229500000_entity_level_base.sql, owner 2026-12-29).
// Checked in that migration and every later one:
//   1. a table: the same file calls branch_rule_set('schema.table', 'rule', 'note') with entity | branch | parent | workspace | shared | technical. «shared» needs a note.
//      «debt» is only for tables older than the register. On a server or a test without the register, guard the call:
//        do $$ begin if to_regprocedure('public.branch_rule_set(text,text,text)') is not null then perform public.branch_rule_set('public.x', 'branch'); end if; end $$;
//   2. a SECURITY DEFINER function of the schema public that the app may call: its text uses one of the scope helpers below, or the file has a line
//        -- scope-decision: public.name = own | shared | role | delegated     (own rows only / shared data / decided by the role / checked in a function it calls)
//   3. no branch or entity is known by its id, and no «the live workspace» without its branch. A line that needs one: -- fixed-id: reason   or   -- live-workspace: reason
//   4. fixed branch ids in assets/js and supabase/functions may only become fewer (FIXED_IDS).
// Other tests that keep their own list (a module test) use the same words. The full state of the tables is in the database: public.branch_rule_report().
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

const FIRST = '20261229500000', FIXED_IDS = 12;
const RULES = ['entity', 'branch', 'parent', 'workspace', 'shared', 'technical'], DECISIONS = ['own', 'shared', 'role', 'delegated'];
const HELPER = /\b(my_branch_ids|can_see_branch|branch_read_ids|active_branch_id|write_branch_id|patient_branch_ids|patient_branch_ok|patient_in_scope|visible_branches|branch_visible|in_branches|branch_scope_\w+|ws_branch|entity_of|entity_branches|my_entity_ids|inventory_store_(?:read|act)|inventory_branch_(?:read|act)|inventory_location_can)\s*\(/;
const ID = /(?:b0000000|00000000)-0000-4000-8000-00000000000[1-9]/g;
const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), bare = s => s.replace(/"/g, '').toLowerCase(), full = s => (bare(s).includes('.') ? bare(s) : 'public.' + bare(s));
const code = s => s.replace(/--[^\n]*/g, '');

export function problems(sql) {
  const text = sql.replace(/\r/g, ''), plain = code(text), out = [];
  const rules = new Map([...plain.matchAll(/branch_rule_set\(\s*'([^']+)'\s*,\s*'([^']*)'\s*(?:,\s*'((?:[^']|'')*)')?/gi)].map(m => [full(m[1]), [m[2], (m[3] || '').trim()]]));
  for (const m of plain.matchAll(/create\s+(?:unlogged\s+)?table\s+(?:if\s+not\s+exists\s+)?([A-Za-z0-9_."]+)/gi)) {
    const n = full(m[1]), r = rules.get(n);
    if (!r) out.push(`table ${n}: no branch_rule_set`);
    else if (!RULES.includes(r[0])) out.push(`table ${n}: «${r[0]}» is not a rule for a new table`);
    else if (r[0] === 'shared' && r[1].length < 3) out.push(`table ${n}: shared needs a note`);
  }
  const said = new Map([...text.matchAll(/^\s*--\s*scope-decision:\s*([A-Za-z0-9_."]+)\s*=\s*(\S+)/gim)].map(m => [full(m[1]), m[2].toLowerCase()]));
  for (const m of plain.matchAll(/create\s+(?:or\s+replace\s+)?function\s+([A-Za-z0-9_."]+)\s*\(/gi)) {
    const n = full(m[1]), rest = plain.slice(m.index), a = rest.match(/\bas\s+(\$[A-Za-z_]*\$)/i);
    if (!n.startsWith('public.') || !a) continue;
    const from = a.index + a[0].length, end = rest.indexOf(a[1], from), head = rest.slice(0, a.index), body = rest.slice(from, end < 0 ? undefined : end);
    if (!/security\s+definer/i.test(head) || /returns\s+(event_)?trigger/i.test(head)) continue;
    const name = `(?:public\\.)?${esc(n.slice(7))}\\s*\\(`, on = verb => new RegExp(`${verb}[^;]*\\bfunction\\b[^;]*\\b${name}[^;]*\\b(?:from|to)\\b[^;]*\\b(?:authenticated|anon)\\b`, 'i');
    const closed = new RegExp(`revoke[^;]*\\bfunction\\b[^;]*\\b${name}[^;]*\\bfrom\\b[^;]*\\bauthenticated\\b`, 'i').test(plain) && !on('grant').test(plain);
    if (closed || HELPER.test(body)) continue;
    const d = said.get(n);
    if (!d) out.push(`function ${n}: no scope helper and no scope-decision`);
    else if (!DECISIONS.includes(d)) out.push(`function ${n}: «${d}» is not a scope-decision`);
  }
  if (plain.match(ID) && !/^\s*--\s*fixed-id:\s*\S{3}/im.test(text)) out.push('a branch is known by its id');
  for (const m of plain.matchAll(/clinic_reception\.workspaces[^;]*?\bmode\s*=\s*'live'[^;]*/gi)) if (!/branch/i.test(m[0]) && !/\bid\s*=/i.test(m[0]) && !/^\s*--\s*live-workspace:\s*\S{3}/im.test(text)) { out.push('«the live workspace» without its branch'); break; }
  return out;
}

// the checker itself
const F = (n, body, tail = '') => `create function public.${n}(a uuid) returns int language sql security definer as $$ ${body} $$;\n${tail}`, G = n => `grant execute on function public.${n}(uuid) to authenticated;`;
const same = (sql, want, why) => assert.deepEqual(problems(sql), want, why);
same('create table public.t(id int);', ['table public.t: no branch_rule_set']);
same("create table t(id int); select public.branch_rule_set('public.t', 'branch');", []);
same("create table public.t(id int);\n-- select public.branch_rule_set('public.t', 'branch');", ['table public.t: no branch_rule_set'], 'a comment is not a decision');
same("create table public.t(id int); select public.branch_rule_set('public.t', 'debt');", ['table public.t: «debt» is not a rule for a new table']);
same("create table public.t(id int); select public.branch_rule_set('public.t', 'shared');", ['table public.t: shared needs a note']);
same("create table public.t(id int); do $$ begin if true then perform public.branch_rule_set('public.t', 'shared', 'one list'); end if; end $$;", []);
same('create temp table x(id int);', [], 'temp tables are not checked');
same(F('f', 'select 1', G('f')), ['function public.f: no scope helper and no scope-decision']);
same(F('f', 'select 1'), ['function public.f: no scope helper and no scope-decision'], 'no revoke = the app may call it');
same(F('f', 'select 1', 'revoke all on function public.f(uuid) from public, anon, authenticated;'), [], 'not for the app');
same(F('f', 'select 1', 'revoke all on function public.f(uuid) from public, anon, authenticated;\n' + G('f')), ['function public.f: no scope helper and no scope-decision']);
same(F('f', 'select 1 where public.can_see_branch(a)', G('f')), []);
same(F('f', 'select 1 -- can_see_branch(a)\n', G('f')), ['function public.f: no scope helper and no scope-decision'], 'a helper in a comment does not count');
same('-- scope-decision: public.f = own\n' + F('f', 'select 1', G('f')), []);
same('-- scope-decision: public.f = later\n' + F('f', 'select 1', G('f')), ['function public.f: «later» is not a scope-decision']);
same("select 'b0000000-0000-4000-8000-000000000002';", ['a branch is known by its id']);
same("-- fixed-id: the first rows\nselect 'b0000000-0000-4000-8000-000000000002';", []);
same("select id from clinic_reception.workspaces where mode = 'live';", ['«the live workspace» without its branch']);
same("select id from clinic_reception.workspaces w where w.mode = 'live' and w.branch_id = b;", []);
same("select 1 from clinic_reception.workspaces where id = w and mode = 'live';", []);

const root = new URL('../', import.meta.url), dir = new URL('supabase/migrations/', root);
const files = readdirSync(dir).filter(f => f.endsWith('.sql') && f.slice(0, 14) >= FIRST).sort();
assert(files.length > 0, 'the register migration is here');
const bad = files.flatMap(f => problems(readFileSync(new URL(f, dir), 'utf8')).map(p => `${f}: ${p}`));
assert.deepEqual(bad, [], 'each new table and function says its level; the rules are at the top of tests/branch-rules-guard.mjs');

let n = 0;
const walk = d => { for (const e of readdirSync(d, { withFileTypes: true })) { const u = new URL(e.name + (e.isDirectory() ? '/' : ''), d); if (e.isDirectory()) walk(u); else if (/\.(js|ts|mjs)$/.test(e.name)) n += (readFileSync(u, 'utf8').match(ID) || []).length; } };
walk(new URL('assets/js/', root)); walk(new URL('supabase/functions/', root));
assert(n <= FIXED_IDS, `fixed branch ids in the code: ${n}, at most ${FIXED_IDS}. Take the branch from the document or the settings`);
console.log(`branch-rules-guard: ok (${files.length} migration(s) from ${FIRST}, ${n} fixed ids of ${FIXED_IDS})`);
