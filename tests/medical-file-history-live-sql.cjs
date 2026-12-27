// The live dry-run (tests/medical-file-history-live-rollback.sql) holds the migration and the rollback word for word, passes every step on the real schema in PGlite, can fail, and keeps nothing.
const assert = require('node:assert/strict'), { base, seed, api, read } = require('./helpers/medfile-db.cjs');
const MIG = 'supabase/migrations/20261227170000_medical_file_history.sql', RB = 'supabase/rollbacks/20261227170000_medical_file_history.rollback.sql', F = 'tests/medical-file-history-live-rollback.sql';
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read(F);
  assert(s.includes(body(MIG)), 'migration body differs'); assert(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const db = await base('20261227170000'); await seed(db); const { val } = api(db), rows = async x => (await db.exec(x)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows;
  const t = await rows(s); if (process.env.SHOW) console.table(t); assert.deepEqual(t.filter(r => r.result === 'FAIL'), []);
  assert.deepEqual([t.filter(r => r.result === 'PASS').length, t.filter(r => r.result === 'INFO').length], [24, 3]);
  const wrong = await rows(s.replace('(archive and not desk) or treats_psy', 'file_ok')); assert.equal(wrong[0].result, 'FAIL', 'a reader that forgot reception is caught, failures first'); assert.equal(wrong.filter(r => r.result === 'FAIL').length, 3);
  assert.equal(await val(`select count(*) from public.admins where email like 'medhist-%'`), 0); assert.equal(await val(`select to_regclass('public.medical_history')`), null);
  console.log('medical-file-history-live-sql: OK (' + t.length + ' rows)'); process.exit(0);
})().catch(e => { console.error(e.message, e.where || '', (e.query || '').slice(0, 200)); process.exit(1); });
