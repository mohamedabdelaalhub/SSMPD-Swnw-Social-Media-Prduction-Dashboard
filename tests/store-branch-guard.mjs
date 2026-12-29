// ci:fast
// Stores belong to a branch (the owner, 2026-12-29: the separation is permanent, for any number of branches). A migration that creates or changes a function touching a store table must
// either ask for the store's branch with one of the helpers below, or say why not in a line of the same file:
//     -- store-branch: <schema.function> — <the reason>
// The gaps of today are written in tests/fixtures/store-branch-register.json with the step that closes each; their number may only fall, so DEBT below is lowered with every one closed.
// A branch is never named by its id: the store's branch comes from public.inventory_store_branch() only. The checker is also run on built-in samples.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';

const DEBT = 31;
const AFTER = '20261228180000';   // the last migration before the stores got their branch: everything later is checked
const TABLE = /\b(?:public\.)?inventory_(?:locations|location_staff|lots|movements|requests|request_lines|suppliers|alerts|count_sessions|count_lines|count_schedules|transfers|transfer_lines|transfer_allocations|import_batches|opening_markers|audit_events|supply_access|price_history)\b/i;
const HELPER = /\b(?:inventory_store_(?:branch|act|read)|inventory_branch_(?:act|read)|inventory_read_stores|inventory_location_can|inventory_transfer_can_view|inventory_supply_can_(?:read|request|manage)|post_stock_entry|branch_read_ids|supplier_opening_branch_ok|sees_default_branch)\s*\(/i;
const HELPERS = /^public\.inventory_(?:store_(?:branch|act|read)|branch_(?:act|read)|read_stores)$/;
const BRANCH_ID = /'(?:00000000-0000-4000-8000-000000000002|b0000000-0000-4000-8000-\d{12})'/i;
const full = n => { n = n.replace(/"/g, '').toLowerCase(); return n.includes('.') ? n : 'public.' + n; };
const noComments = s => s.replace(/--[^\n]*/g, '');

export function check(sql) {
  const said = new Map([...sql.matchAll(/^\s*--\s*store-branch:\s*([a-z0-9_."]+)\s*(?:—|--|-|:)\s*(\S.*)$/gim)].map(m => [full(m[1]), m[2].trim()])), bad = [], asks = [];
  let rest = sql;
  for (const m of sql.matchAll(/create\s+(?:or\s+replace\s+)?function\s+([a-z0-9_."]+)\s*\([\s\S]*?\bas\s+(\$[a-z_]*\$)([\s\S]*?)\2/gi)) {
    const name = full(m[1]), body = noComments(m[3]); rest = rest.replace(m[0], '');
    if (HELPERS.test(name)) continue;
    if (HELPER.test(body)) asks.push(name);
    if (!TABLE.test(body)) continue;
    if (BRANCH_ID.test(body)) bad.push(name + ': a branch named by its id');
    if (!HELPER.test(body) && (said.get(name) || '').length < 10) bad.push(name + ': does not ask for the store\'s branch');
  }
  // functions changed line by line (pg_get_functiondef + replace): the new lines that touch a store table
  if (/pg_get_functiondef/i.test(rest) && TABLE.test(noComments(rest)) && !HELPER.test(noComments(rest)) && !said.size) bad.push('a function changed by replace(): does not ask for the store\'s branch');
  return { bad, asks };
}

// ---------- the checker itself
const f = (name, body, note = '') => `${note}\ncreate or replace function ${name}(a uuid) returns int language sql security definer as $$ ${body} $$;`;
assert.equal(check(f('public.x', 'select count(*) from public.inventory_movements')).bad.length, 1);
assert.equal(check(f('x', 'select count(*) from inventory_requests')).bad.length, 1, 'without the schema too');
assert.equal(check(f('public.x', '-- public.inventory_location_can(a, 1)\n select count(*) from public.inventory_movements')).bad.length, 1, 'a comment does not ask');
assert.deepEqual(check(f('public.x', "select count(*) from public.inventory_movements m where public.inventory_location_can(m.location_id, 'view')")).bad, []);
assert.deepEqual(check(f('public.x', 'select count(*) from public.inventory_movements', '-- store-branch: public.x — a yearly total for the owner only')).bad, []);
assert.equal(check(f('public.x', 'select count(*) from public.inventory_movements', '-- store-branch: public.y — a yearly total for the owner only')).bad.length, 1, 'the reason of another function');
assert.equal(check(f('public.x', 'select count(*) from public.inventory_movements', '-- store-branch: public.x — ok')).bad.length, 1, 'no reason');
assert.deepEqual(check(f('public.x', 'select count(*) from public.patients')).bad, []);
assert.equal(check(f('public.x', "select 1 from public.inventory_locations l where public.inventory_store_branch(l.id) = 'b0000000-0000-4000-8000-000000000002'")).bad.length, 1, 'a branch by its id');
assert.equal(check("do $p$ begin execute replace(pg_get_functiondef('a'::regproc), 'x', 'select 1 from public.inventory_lots'); end $p$;").bad.length, 1);

// ---------- the migrations
const dir = new URL('../supabase/migrations/', import.meta.url), files = readdirSync(dir).filter(x => /^\d{14}_.*\.sql$/.test(x) && x.slice(0, 14) > AFTER).sort();
const bad = [], asks = new Set();
for (const x of files) { const r = check(readFileSync(new URL(x, dir), 'utf8')); r.bad.forEach(b => bad.push(x + ': ' + b)); r.asks.forEach(a => asks.add(a)); }
assert.deepEqual(bad, [], 'a store function must ask for the store\'s branch, or say why not (the first lines of tests/store-branch-guard.mjs)');

// ---------- the register
const reg = JSON.parse(readFileSync(new URL('./fixtures/store-branch-register.json', import.meta.url), 'utf8')), names = [...reg.debt, ...reg.fine].map(x => x.function);
assert.equal(new Set(names).size, names.length, 'a function is written once'); assert([...reg.debt, ...reg.fine].every(x => x.why && x.why.length >= 10), 'each with its reason');
assert.deepEqual(reg.debt.filter(x => asks.has(x.function) && !/entry is written/.test(x.why)).map(x => x.function), [], 'closed: take it out of the debt and lower DEBT');
assert.equal(reg.debt.length, DEBT, 'the debt may only fall: a new gap is closed or explained in its migration, never added here');
console.log(`store-branch-guard: ok (${files.length} migration(s), debt ${reg.debt.length})`);
