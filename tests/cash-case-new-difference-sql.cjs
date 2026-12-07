// ci:fast
// Static checks for supabase/migrations/20261206300000_cash_case_new_difference.sql (+ rollback + live dry-run).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = R('supabase/migrations/20261206300000_cash_case_new_difference.sql');
const rb = R('supabase/rollbacks/20261206300000_cash_case_new_difference.rollback.sql');
const live = R('tests/cash-case-new-difference-live-rollback.sql');
// one BEFORE INSERT trigger, nothing that rewrites existing cases
assert.match(m, /create trigger cash_case_new_difference before insert on clinic_finance\.cash_cases/);
assert.doesNotMatch(m, /update\s+clinic_finance\.cash_cases/i, 'existing cases must not be rewritten');
assert.doesNotMatch(m, /delete\s+from\s+clinic_finance\.cash_cases/i, 'existing cases must not be deleted');
// collection drawers only, main custody untouched, count must exist
assert.match(m, /r\.treasury_kind = 'collection' and not coalesce\(s\.is_main, false\)/);
assert.match(m, /s\.end_counted is not null/);
// own movements = entries posted before the shift ended (the handover transfer comes after)
assert.match(m, /e\.created_at < coalesce\(s\.ended_at, s\.closed_at\)/);
assert.match(m, /if d is null then return new; end if;/);
assert.match(m, /if d = 0 then return null; end if;/);
// helpers locked down
for (const f of ['shift_own_difference(uuid)', 'cash_case_new_difference()'])
  assert.ok(m.includes(`revoke all on function clinic_finance.${f} from public, anon, authenticated`), f);
assert.match(m, /^begin;/m); assert.match(m, /^commit;/m);
// every caller inserts without RETURNING (RETURN NULL is safe): the six known inserts
const mig = path.join(__dirname, '..', 'supabase/migrations');
for (const f of fs.readdirSync(mig)) {
  const t = fs.readFileSync(path.join(mig, f), 'utf8');
  for (const x of t.match(/insert into clinic_finance\.cash_cases[^;]*;/g) || []) assert.doesNotMatch(x, /returning/i, f);
}
// rollback restores, live test rolls back
assert.match(rb, /drop trigger cash_case_new_difference on clinic_finance\.cash_cases/);
assert.match(rb, /drop function clinic_finance\.shift_own_difference\(uuid\)/);
assert.match(live.trim(), /rollback;$/);
// the live dry-run carries the migration body verbatim (main chat runs it before applying)
const body = m.split('\nbegin;\n')[1].split('\ncommit;')[0].replace("set local lock_timeout = '5s';\n", '').replace(/^\n+|\n+$/g, '');
assert.ok(live.includes(body), 'live test must contain the migration body verbatim');
assert.doesNotMatch(live, /^commit;/m);
assert.ok((live.match(/PASS \d/g) || []).length >= 5);
console.log('cash-case-new-difference-sql: OK');
