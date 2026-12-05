// ci:fast
// Static guard for 20261205390000_home_unit_nurse_fee.sql (owner 2026-12-05 «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦»).
// The money path is proven on live by tests/home-unit-nurse-fee-live-rollback.sql (ROLLBACK, real home order, 10 checks).
const assert = require('assert'), fs = require('fs'), path = require('path');
const read = (f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = read('supabase/migrations/20261205390000_home_unit_nurse_fee.sql'), r = read('supabase/rollbacks/20261205390000_home_unit_nurse_fee.rollback.sql');
const live = read('tests/home-unit-nurse-fee-live-rollback.sql');
assert.match(m, /<> '37881b73460e75f768c576f3faa48598'/, 'guards the live ensure_nurse_contracts body'); assert.match(r, /'37881b73460e75f768c576f3faa48598'/);
assert.match(m, /greatest\(coalesce\(p\.start_date, today\), date '2026-11-01'\)/, 'new nurses: home rows from start date or 2026-11-01');
assert.match(m, /ap\.performer_mode is distinct from 'nurse_alone'/, 'only «ممرض/ة لوحده» bookings'); assert.match(m, /p\.doctor_key is null/, 'only on the unit provider');
assert.match(m, /s\.nursing\)/, 'only nursing services'); assert.match(m, /is_nurse_admin\(o\.performed_by\) then o\.performed_by else ap\.nurse_admin_id/, 'performer first, then booking nurse');
assert.match(m, /'home_unit_nurse_fee', o\.id/); assert.match(m, /'1194', '5111', paid/, 'paid share on the old nurse becomes debt');
assert.match(m, /'home_nurse_retro'/, 'does not double the one-time November posting');
assert.match(m, /if o\.status = 'cancelled'/, 'void → 0'); assert.match(m, /credit_amount/, 'credit notes follow');
assert.match(m, /after update of status, performed_by on clinic_reception\.orders/);
assert.match(live, /\nrollback;\s*$/); assert.match(live, /count\(\*\) = 10/);
assert.ok(live.includes(m.split('\nbegin;')[1].split('\ncommit;')[0].trim().slice(0, 400)), 'live test carries the migration body');
console.log('PASS home unit nurse fee (static): md5 + template date, nurse_alone + unit + nursing only, performer then booking nurse, retro not doubled, void/credit follow, correction moves (paid → 1194), live test in sync');
