// ci:fast
// The live dry-run (tests/old-visits-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite behind the read-only wall, and keeps nothing.
const assert = require('node:assert/strict'), boot = require('./helpers/reception.cjs'), { install, wall, read, cairo } = require('./helpers/followup-plans-db.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('-- >>> body >>>\n') + 16, x.indexOf('-- <<< body <<<')); }, s = read('tests/old-visits-live-rollback.sql');
  assert.ok(s.includes(body('supabase/migrations/20270103700000_old_patients_suggested.sql')), 'migration body differs'); assert.ok(s.includes(body('supabase/rollbacks/20270103700000_old_patients_suggested.rollback.sql')), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await boot(['reception_services_packages', 'reception_contracts_controls', 'reception_booking_qty_continuation_no_answer', 'reception_booking_confirm_duration', 'reception_weekly_schedule_walk_in']), { db, rpc } = h, w = await rpc('clinic_reception_bootstrap'), T = cairo();
  const snap = await rpc('clinic_reception_snapshot', { p_workspace: w, p_from: T, p_to: T }); await install(h, { workspace: w, provider: snap.providers[0].id });
  await db.exec(`reset role; insert into clinic_reception.settings(id) values (true) on conflict do nothing; update clinic_reception.settings set live_enabled = true, cutover_at = now() where id; update clinic_reception.workspaces set mode = 'live' where id = '${w}'`); await wall(db);
  const r = (await db.exec(s)).filter(x => x.fields.some(f => f.name === 'result')).at(-1).rows; assert.deepEqual(r.filter(x => !['PASS', 'INFO'].includes(x.result)), []);
  assert.deepEqual([r.filter(x => x.result === 'PASS').length, r.filter(x => x.result === 'INFO').length], [20, 4]); assert.equal((await db.query("select to_regclass('clinic_reception.old_visit_events') t")).rows[0].t, null);
  console.log('old-visits-live-sql: ok'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
