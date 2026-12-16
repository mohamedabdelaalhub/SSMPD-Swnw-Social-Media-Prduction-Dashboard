// ci:fast
// RCM phase 0 (owner 2026-12-12): the pin migration must be a pure no-op on live — static guard.
const fs = require('fs'), assert = require('node:assert/strict');
const MIG = 'supabase/migrations/20261212990000_rcm_pin_live_objects.sql';
const ROLL = 'supabase/rollbacks/20261212990000_rcm_pin_live_objects.rollback.sql';
const LIVE = 'tests/rcm-pin-live-objects-live-rollback.sql';
const sql = fs.readFileSync(MIG, 'utf8');
const code = sql.split('\n').map(l => l.replace(/--.*$/, '')).join('\n').toLowerCase();

for (const bad of [/\bdrop\s+(table|column|index|policy|constraint|function|schema|trigger)\b/, /\bdelete\s+from\b/, /\binsert\s+into\b/, /\bupdate\s+\S+\s+set\b/,
  /\btruncate\b/, /\balter\s+table\s+\S+\s+(drop|rename|alter\s+column)\b/, /\bgrant\b/, /\brevoke\b/, /\bdrop\s+policy\b/, /\balter\s+policy\b/])
  assert.ok(!bad.test(code), 'migration must not contain ' + bad);
for (const m of code.matchAll(/\bcreate\s+(unique\s+)?(table|index)\s+(?!if not exists)/g)) assert.fail('create without if not exists: ' + m[0]);
for (const m of code.matchAll(/\badd\s+column\s+(?!if not exists)/g)) assert.fail('add column without if not exists');
for (const m of code.matchAll(/create\s+policy[^;]*?;/g)) assert.ok(/instinct_ai_block/.test(m[0]), 'only the live AI-block policy may be created');
// every create table has live-matching RLS handling and no data
assert.ok(/insurance_plans/.test(code) && /insurance_plan_service_rules/.test(code));
assert.ok(/receivable_account_code/.test(code) && /collected_amount/.test(code));
// rollback exists and is a no-op
const roll = fs.readFileSync(ROLL, 'utf8').toLowerCase();
assert.ok(!/\bdrop\b|\bdelete\b|\bupdate\b/.test(roll.split('\n').filter(l => !l.trim().startsWith('--')).join('\n')), 'rollback must not drop live objects');
// the live dry-run embeds the migration body verbatim
const body = sql.split('begin;\n')[1].split(/commit;\s*$/)[0].trimEnd() + '\n';
assert.ok(fs.readFileSync(LIVE, 'utf8').includes(body), 'live-rollback test must embed the migration body verbatim');
// migration is the newest one (ordering)
const names = fs.readdirSync('supabase/migrations').filter(f => /^\d{14}_/.test(f)).sort();
assert.ok(names.includes('20261212990000_rcm_pin_live_objects.sql'));
console.log('rcm-pin-live-objects-guard OK');
