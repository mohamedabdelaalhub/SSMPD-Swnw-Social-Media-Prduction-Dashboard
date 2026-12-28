// ci:fast
// The one-time script supabase/ops/20261227_settled_surplus_reverse_*: the dry run, the apply file and the live test hold the same body; no file carries a real
// value; only the apply and its undo commit. What it posts is proven by tests/settled-surplus-reverse-live-rollback.sql on a full schema.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8'), P = 'supabase/ops/20261227_settled_surplus_reverse_', cut = (s, m) => s.split(`-- >>> ${m} >>>\n`)[1].split(`-- <<< ${m} <<<`)[0];
const apply = R(P + 'apply.sql'), dry = R(P + 'dryrun.sql'), undo = R(P + 'rollback.sql'), live = R('tests/settled-surplus-reverse-live-rollback.sql');
assert.equal(cut(dry, 'body'), cut(apply, 'body')); assert.equal(cut(live, 'body'), cut(apply, 'body')); assert.equal(cut(live, 'undo'), cut(undo, 'undo'));
const last = s => s.trim().split('\n').pop(); assert.deepEqual([apply, dry, undo, live].map(last), ['commit;', 'rollback;', 'commit;', 'rollback;']);
for (const s of [apply, dry, undo]) { for (const m of s.matchAll(/set_config\('ssmpd\.(\w+)', '([^']*)'/g)) assert.equal(m[2], m[1] === 'owner_confirmed' ? 'no' : '', m[1] + ' is empty in the repo'); }
(async () => {
  const db = new PGlite();
  await db.exec('create schema clinic_finance; create table clinic_finance.cash_cases(id uuid); create table clinic_finance.shifts(id uuid); create table clinic_finance.entries(id uuid); create table clinic_finance.audit(id uuid)');
  for (const s of [apply, dry, undo]) { await assert.rejects(db.exec(s), /كلمة المالك/, 'as committed, the file refuses to run'); await db.exec('rollback'); }
  console.log('settled surplus reverse files: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
