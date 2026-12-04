// ci:fast
// Static guard for 20261205320000_nurse_fee_follows_correction.sql (owner 2026-12-04 «يتحسب النسبة للممرض الجديد اللي اتحط في التصحيح»).
// The money path itself is proven on live by tests/nurse-fee-follows-correction-live-rollback.sql (ROLLBACK, real accounts, 13 checks).
const assert = require('assert'), fs = require('fs'), path = require('path');
const read = (f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = read('supabase/migrations/20261205320000_nurse_fee_follows_correction.sql'), r = read('supabase/rollbacks/20261205320000_nurse_fee_follows_correction.rollback.sql');
const live = read('tests/nurse-fee-follows-correction-live-rollback.sql');
assert.match(m, /md5\(prosrc\)[^;]*<> '608741e39884e1de819fae65489e9e1e'/, 'guards the live set_performer body');
assert.match(m, /rename to set_performer_before_reroute/); assert.match(m, /set schema clinic_reception/);
assert.match(r, /rename to clinic_reception_set_performer/); assert.match(r, /'608741e39884e1de819fae65489e9e1e'/, 'rollback checks the body is back');
for (const src of ['doctor_fee_reroute_out', 'doctor_fee_reroute_paid', 'doctor_fee_reroute_in']) assert.ok(m.includes("'" + src + "'"), src);
assert.match(m, /'2120', '5111', unpaid/, 'unpaid: old nurse 2120 → 5111'); assert.match(m, /'1194', '5111', paid/, 'paid: old nurse owes (1194)'); assert.match(m, /'5111', '2120', fee_b/, 'new nurse 5111 → 2120');
assert.match(m, /p\.status in \('pending', 'approved'\)/, 'a pending payout counts as paid');
assert.match(m, /if coalesce\(\(r->>'unchanged'\)::boolean, false\) then return r; end if;/, 'same performer: nothing moves');
assert.match(m, /status = 'ended' and p\.end_date >= p_day/, 'HR end rule');
assert.match(m, /if pa\.doctor_key is null or not clinic_reception\.nurse_key_ok/, 'unit «التمريض» / doctors untouched');
assert.match(m, /revoke all on clinic_reception\.fee_reroutes from public, anon, authenticated/);
assert.match(live, /\nrollback;\s*$/, 'live test ends in ROLLBACK'); assert.match(live, /count\(\*\) = 13/);
assert.ok(live.includes(m.split('\nbegin;')[1].split('\ncommit;')[0].trim().slice(0, 400)), 'live test carries the migration body');
console.log('PASS nurse fee follows correction (static): md5 guard + rename-wrap, 3 sources with the right accounts, paid → 1194, unchanged → nothing, HR end rule, unit untouched, live test in sync');
