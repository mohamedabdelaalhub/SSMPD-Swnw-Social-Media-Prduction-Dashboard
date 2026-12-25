// ci:fast
// The live dry-run (tests/followup-plans-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite and keeps nothing.
const assert = require('node:assert/strict'), boot = require('./helpers/reception.cjs'), { randomUUID } = require('crypto'), { install, MIG, RB, read, cairo, JOURNEY } = require('./helpers/followup-plans-db.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read('tests/followup-plans-live-rollback.sql');
  assert.ok(s.includes(body(MIG)), 'migration body differs'); assert.ok(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await boot(['reception_services_packages', 'reception_contracts_controls', 'reception_booking_qty_continuation_no_answer', 'reception_booking_confirm_duration', 'reception_weekly_schedule_walk_in']), { db, as, rpc, id } = h, w = await rpc('clinic_reception_bootstrap'), T = cairo();
  const cmd = (a, p) => rpc('clinic_reception_command', { p_workspace: w, p_action: a, p_payload: p, p_token: randomUUID() }), snap = await rpc('clinic_reception_snapshot', { p_workspace: w, p_from: T, p_to: T }), pr = snap.providers[0];
  await cmd('member', { admin_id: id(3), capabilities: ['view', 'book', 'execute', 'collect'] }); await cmd('availability', { provider_id: pr.id, starts_at: T + 'T00:05:00Z', ends_at: T + 'T21:50:00Z' });
  await cmd('book', { patient_id: snap.patients[0].id, provider_id: pr.id, service_id: snap.services.find(x => x.department === pr.department).id, starts_at: T + 'T12:00:00Z' });
  const run = async f => (await db.exec(read(f))).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows, bad = l => l.filter(r => !['PASS', 'INFO'].includes(r.result));
  // the release order: 20261224320000 is applied, then the dry-run of 360000, then 360000 and the dry-run of 440000 on top of both
  await install(h, { workspace: w, provider: pr.id, barePlans: true, notes: true, before36: async () => {
    await db.exec(`alter table public.admins add column user_id uuid, add column created_at timestamptz default now(); update public.admins set user_id = id; create table public.admin_extra_roles(admin_id uuid, role text); create schema clinic_people; create table clinic_people.people(admin_id uuid, doctor_key text);
      insert into clinic_people.people select admin_id, doctor_key from public.t_doctor_keys; insert into clinic_reception.settings(id) values (true) on conflict do nothing; update clinic_reception.settings set live_enabled = true, cutover_at = now() where id; update clinic_reception.workspaces set mode = 'live' where id = '${w}';
      create or replace function public.my_admin_id() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('test.admin', true), ''))::uuid $$;
      insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, created_by) values ('${w}', '${snap.patients[1].id}', '${pr.id}', current_date + 30, '${id(3)}')`);
    await db.exec(JOURNEY + `create table if not exists clinic_reception.outbox(m text); update clinic_reception.appointments set status = 'arrived'; insert into clinic_reception.visits(id, workspace_id, appointment_id, patient_id, opened_by) select '66000000-0000-4000-8000-000000000001', workspace_id, id, patient_id, created_by from clinic_reception.appointments limit 1;
      insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) select workspace_id, '66000000-0000-4000-8000-000000000001', service_id, provider_id, 1, '{}', created_by from clinic_reception.appointments limit 1`);
    const l = await run('tests/followup-dates-live-rollback.sql'); assert.deepEqual(bad(l), [], '360000 after 320000'); } });
  const t = await run('tests/followup-plans-live-rollback.sql');
  assert.deepEqual(bad(t), []); assert.deepEqual(t.filter(r => /^K/.test(r.step)).map(r => r.step.slice(0, 2)).sort(), ['K1', 'K2', 'K3', 'K4', 'K5', 'K6', 'K7', 'K8'], 'the refused end was really tried'); assert.equal(t.filter(r => /^D\d/.test(r.step)).length, 7); assert.equal(t.filter(r => r.result === 'INFO').length, 4);
  assert.deepEqual((await db.query(`select to_regclass('clinic_reception.care_plans') f, (select count(*)::int from clinic_reception.follow_ups) n`)).rows[0], { f: null, n: 1 });
  console.log('followup-plans-live-sql: ok (' + t.length + ' steps)'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
