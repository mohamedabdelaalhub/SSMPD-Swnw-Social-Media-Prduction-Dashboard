// ci:fast
// Stacked doctor-payout / doctor-dues wrappers (20261214170000 → 20261214220000 → 20261214240000) must be rolled back last-in-first-out.
const fs = require('fs'), path = require('path'), assert = require('assert');
const R = p => fs.readFileSync(path.join(__dirname, '..', 'supabase/rollbacks', p), 'utf8');
const w = R('20261214220000_doctor_waiver_followup.rollback.sql');
assert.ok(/to_regclass\('clinic_finance\.business_date_saved_defs'\) is not null then\s+raise exception/.test(w), '1447 rollback refuses while 20261214240000 is applied');
const e = R('20261214170000_exceptional_discount_doctor_waiver.rollback.sql');
assert.ok(/to_regclass\('clinic_reception\.waiver_followup_saved_defs'\) is not null then\s+raise exception/.test(e), '1443 rollback refuses while 20261214220000 is applied');
// the guard sits inside the first DO block, before anything is dropped
for (const [n, s] of [['1447', w], ['1443', e]]) assert.ok(s.indexOf('order guard') < s.indexOf('drop function'), n + ': guard before the first drop');
console.log('PASS rollback order guards: 20261214240000 → 20261214220000 → 20261214170000');
