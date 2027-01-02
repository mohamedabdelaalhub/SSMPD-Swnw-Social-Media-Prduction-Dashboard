// ci:fast
// The live dry-run (tests/rx-names-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite with the live rules for a patient row, and keeps nothing.
const assert = require('node:assert/strict'), { makeForm, read } = require('./helpers/rx-form-db.cjs'), { livePatientGuards } = require('./helpers/live-patient-guards.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('-- >>> body >>>\n') + 16, x.indexOf('-- <<< body <<<')); }, s = read('tests/rx-names-live-rollback.sql');
  assert.ok(s.includes(body('supabase/migrations/20270103710000_rx_medicine_names.sql')), 'migration body differs'); assert.ok(s.includes(body('supabase/rollbacks/20270103710000_rx_medicine_names.rollback.sql')), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const { db, root } = await makeForm(); await root(); await livePatientGuards(db); await db.exec('create table if not exists auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz); alter table public.admins add column if not exists email text, add column if not exists name text');
  const r = (await db.exec(s)).filter(x => x.fields.some(f => f.name === 'result')).at(-1).rows; assert.deepEqual(r.filter(x => !['PASS', 'INFO'].includes(x.result)), []);
  console.log('steps', r.map(x => x.step.slice(0, 2) + x.result).join(' ')); assert.equal(r.filter(x => x.result === 'PASS').length, 12); assert.equal((await db.query("select to_regclass('public.rx_drug_names') t")).rows[0].t, null);
  console.log('rx-names-live-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
