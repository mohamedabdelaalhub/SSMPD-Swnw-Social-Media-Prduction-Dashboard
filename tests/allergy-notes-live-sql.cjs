// ci:fast
// The live dry-run (tests/allergy-notes-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite and keeps nothing.
const assert = require('node:assert/strict'), { makeAllergy, read, MIG, RB } = require('./helpers/allergy-db.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read('tests/allergy-notes-live-rollback.sql');
  assert.ok(s.includes(body(MIG)), 'migration body differs'); assert.ok(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await makeAllergy({ bare: true }), { db } = h; await db.exec(`alter table public.admins add column created_at timestamptz default now(), add column has_archive_access boolean;
    create table if not exists public.admin_extra_roles(admin_id uuid, role text); update public.admins set role='super_admin' where role='general_manager'; update public.admins set role='reception' where role='customer_service'`);
  await require('./helpers/live-patient-guards.cjs').livePatientGuards(db);
  const t = (await db.exec(s)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows;
  assert.deepEqual(t.filter(r => !['PASS', 'INFO'].includes(r.result)), []); assert.ok(t.length >= 24, String(t.length)); assert.ok(t.filter(r => r.result === 'INFO').length === 5);
  assert.deepEqual((await db.query(`select to_regprocedure('public.patient_allergy_state(uuid)') f, to_regclass('public.patient_allergy_records') t, (select count(*)::int from public.patients) n`)).rows[0], { f: null, t: null, n: 3 });
  console.log('allergy-notes-live-sql: ok (' + t.length + ' steps)'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
