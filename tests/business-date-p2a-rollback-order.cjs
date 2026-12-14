// ci:fast
// «يوم الشغل» rollbacks are last-in-first-out: 20261214260000 (reports, phase 2a) is built on 20261214240000 (work_day / business_day),
// so the 20261214240000 rollback refuses while the phase-2a saved-defs table exists; the phase-2a rollback says the order in its header.
const fs = require('fs'), path = require('path'), assert = require('assert');
const R = p => fs.readFileSync(path.join(__dirname, '..', 'supabase/rollbacks', p), 'utf8');
const p1 = R('20261214240000_business_date.rollback.sql');
assert.ok(/to_regclass\('clinic_finance\.business_date_p2a_saved_defs'\) is not null then\s+raise exception/.test(p1), '20261214240000 rollback refuses while 20261214260000 is applied');
assert.ok(p1.indexOf('order guard') > 0 && p1.indexOf('order guard') < p1.indexOf('drop function') && p1.indexOf('order guard') < p1.indexOf('execute r.def'),
  '20261214240000: the guard sits in the first DO block, before anything is restored or dropped');
const p2a = R('20261214260000_business_date_reports_p2a.rollback.sql');
assert.ok(/BEFORE 20261214240000/.test(p2a), 'the phase-2a rollback names the order');
assert.ok(p2a.indexOf('is distinct from r.patched') < p2a.indexOf('execute r.def'), 'phase 2a: a later change is refused before anything is restored');
console.log('PASS rollback order: 20261214260000 → 20261214240000');
