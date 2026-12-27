// The live dry-run (tests/medical-file-history-live-rollback.sql) holds the migration and the rollback word for word, passes every step on the real schema in PGlite, can fail, and keeps nothing.
const assert = require('node:assert/strict'), { base, seed, api, read } = require('./helpers/medfile-db.cjs');
const MIG = 'supabase/migrations/20261227170000_medical_file_history.sql', RB = 'supabase/rollbacks/20261227170000_medical_file_history.rollback.sql', F = 'tests/medical-file-history-live-rollback.sql';
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read(F);
  assert(s.includes(body(MIG)), 'migration body differs'); assert(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const db = await base('20261227170000'); await seed(db); const { val } = api(db), rows = async x => (await db.exec(x)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows;
  const t = await rows(s); if (process.env.SHOW) console.table(t); assert.deepEqual(t.filter(r => r.result === 'FAIL'), []);
  assert.deepEqual([t.filter(r => r.result === 'PASS').length, t.filter(r => r.result === 'INFO').length], [28, 3]);
  // a reader that forgot one rule is caught, failures first
  const failed = async (from, to) => { assert(s.includes(from), from); const w = await rows(s.replace(from, () => to)); assert.equal(w[0].result, 'FAIL'); return w.filter(r => r.result === 'FAIL').map(r => r.step.split(' ').slice(0, 2).join(' ')).sort(); };
  assert.deepEqual(await failed('psy := public.can_manage_all_content() or (archive and not closed) or treats_psy', 'psy := file_ok'), ['R1 cs', 'R1 nurse_archive', 'R1 reception', 'R1 reception_archive', 'R1 referred', 'R1b what']);
  assert.deepEqual(await failed('speech := public.can_manage_all_content() or (archive and not closed) or treats', 'speech := file_ok'), ['R1 cs', 'R1 nurse_archive', 'R1 reception', 'R1 reception_archive', 'R1 referred', 'R1b what']);
  assert.deepEqual(await failed('beh := (archive and not closed)', 'beh := archive'), ['R1 nurse_archive', 'R1 reception_archive', 'R1b what']);
  assert.deepEqual(await failed(" or public.has_role('nursing')) and not", ') and not'), ['R1 nurse_archive', 'R1b what']);
  assert.equal(await val(`select count(*) from public.admins where email like 'medhist-%'`), 0); assert.equal(await val(`select to_regclass('public.medical_history')`), null);
  console.log('medical-file-history-live-sql: OK (' + t.length + ' rows)'); process.exit(0);
})().catch(e => { console.error(e.message, e.where || '', (e.query || '').slice(0, 200)); process.exit(1); });
