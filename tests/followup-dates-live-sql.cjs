// ci:fast
// The live dry-run (tests/followup-dates-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite and keeps nothing.
const assert = require('node:assert/strict'), boot = require('./helpers/reception.cjs'), { randomUUID } = require('crypto'), { install, wall, defs, MIG, RB, read, cairo } = require('./helpers/followup-dates-db.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read('tests/followup-dates-live-rollback.sql');
  assert.ok(s.includes(body(MIG)), 'migration body differs'); assert.ok(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await boot(['reception_services_packages', 'reception_contracts_controls', 'reception_booking_qty_continuation_no_answer', 'reception_booking_confirm_duration', 'reception_weekly_schedule_walk_in']), { db, as, rpc, id } = h, w = await rpc('clinic_reception_bootstrap'), T = cairo();
  const cmd = (a, p) => rpc('clinic_reception_command', { p_workspace: w, p_action: a, p_payload: p, p_token: randomUUID() }), snap = await rpc('clinic_reception_snapshot', { p_workspace: w, p_from: T, p_to: T }), pr = snap.providers[0];
  await cmd('member', { admin_id: id(3), capabilities: ['view', 'book', 'execute', 'collect'] }); await cmd('availability', { provider_id: pr.id, starts_at: T + 'T00:05:00Z', ends_at: T + 'T21:50:00Z' });
  await cmd('book', { patient_id: snap.patients[0].id, provider_id: pr.id, service_id: snap.services.find(x => x.department === pr.department).id, starts_at: T + 'T12:00:00Z' });
  await install(h, { workspace: w, provider: pr.id, bare: true });
  await db.exec(`alter table public.admins add column user_id uuid, add column created_at timestamptz default now(); update public.admins set user_id = id; create table public.admin_extra_roles(admin_id uuid, role text); create schema clinic_people; create table clinic_people.people(admin_id uuid, doctor_key text);
    insert into clinic_people.people select admin_id, doctor_key from public.t_doctor_keys; insert into clinic_reception.settings(id) values (true) on conflict do nothing; update clinic_reception.settings set live_enabled = true, cutover_at = now() where id; update clinic_reception.workspaces set mode = 'live' where id = '${w}';
    create or replace function public.my_admin_id() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('test.admin', true), ''))::uuid $$;
    insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, created_by) values ('${w}', '${snap.patients[1].id}', '${pr.id}', current_date + 30, '${id(3)}')`);
  const run = async () => (await db.exec(s)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows, bad = l => l.filter(r => !['PASS', 'INFO'].includes(r.result)), v = l => l.filter(r => /^V/.test(r.step)).map(r => r.step.slice(0, 2));
  // no read-only wall (a local database): the wrapper row says so, as a failure — on the server the wall must be there
  { const l = await run(); assert.deepEqual(bad(l).map(r => [r.step.slice(0, 2), r.actual]), [['V1', 'NO WALL HERE']]); assert.deepEqual(v(l).sort(), ['V1', 'V2']); }
  await wall(db); const before = await defs(db), t = await run(); assert.deepEqual(bad(t), []); assert.deepEqual(await defs(db), before, 'both functions as before'); assert.deepEqual(v(t), ['V1', 'V2', 'V3', 'V4']);
  assert.equal(t.filter(r => /^D\d/.test(r.step)).length, 6); assert.equal(t.filter(r => r.result === 'INFO').length, 2);
  // the version that replaced the wrapper (the fault found on 2026-12-25) and a body that shows the reason are both caught
  const seen = async (a, b) => { assert.ok(s.includes(a)); return bad((await db.exec(s.split(a).join(b))).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows).map(r => r.step.slice(0, 2)); };
  { const l = await seen("then 'ro_inner' else 'public' end;", "then 'public' else 'public' end;"); for (const x of ['V1', 'V3', 'Z1']) assert.ok(l.includes(x), x + ' ' + l); } assert.deepEqual(await seen("case when hide and x.note is not null then '••••' else x.note end", 'x.note'), ['V3']);
  assert.deepEqual((await db.query(`select to_regprocedure('clinic_reception.follow_up_link(uuid,uuid,uuid)') f, (select count(*)::int from clinic_reception.follow_ups) n`)).rows[0], { f: null, n: 1 });
  console.log('followup-dates-live-sql: ok (' + t.length + ' steps)'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
