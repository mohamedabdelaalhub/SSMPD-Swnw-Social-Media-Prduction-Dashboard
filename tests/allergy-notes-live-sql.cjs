// ci:fast
// The live dry-run (tests/allergy-notes-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite and keeps nothing.
const assert = require('node:assert/strict'), { makeAllergy, read, MIG, RB, U, AP, id } = require('./helpers/allergy-db.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read('tests/allergy-notes-live-rollback.sql');
  assert.ok(s.includes(body(MIG)), 'migration body differs'); assert.ok(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await makeAllergy({ bare: true }), { db } = h; await db.exec(`alter table public.admins add column created_at timestamptz default now(), add column has_archive_access boolean;
    create table if not exists public.admin_extra_roles(admin_id uuid, role text); update public.admins set role='super_admin' where role='general_manager'; update public.admins set role='reception' where role='customer_service'`);
  await require('./helpers/live-patient-guards.cjs').livePatientGuards(db);
  // a small journey like the live one: an unexecuted service refuses the end AFTER the message was queued; otherwise the visit closes
  await db.exec(`create schema if not exists clinic_people; create table if not exists clinic_people.people(admin_id uuid, doctor_key text); insert into clinic_people.people select a.id, k.k from public.admins a, lateral (values ('${U.today}'::uuid, (select doctor_key from clinic_reception.providers where id='${id('e', 1)}')), ('${U.doc}'::uuid, 'other-key')) k(u, k) where a.user_id = k.u;
    create table clinic_reception.orders(id uuid default gen_random_uuid(), visit_id uuid, status text); create table if not exists clinic_reception.outbox(m text); create table if not exists clinic_reception.commands(m text); create table if not exists clinic_reception.audit(m text);
    alter table clinic_reception.appointments add column if not exists ends_at timestamptz; insert into clinic_reception.visits(id, appointment_id, status) values ('${id('c', 1)}','${AP.now}','open'); insert into clinic_reception.orders(visit_id, status) values ('${id('c', 1)}','ordered');
    create or replace function public.clinic_reception_journey_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$ declare v uuid := (select id from clinic_reception.visits where appointment_id = (p->>'appointment_id')::uuid); begin
      insert into clinic_reception.outbox values ('rating'); insert into clinic_reception.audit values (a); if exists (select 1 from clinic_reception.orders where visit_id = v and status = 'ordered') then raise exception 'نفذ الخدمات أو ألغ غير المنفذ منها قبل إنهاء الزيارة'; end if;
      update clinic_reception.visits set status = 'completed' where id = v; return '{"ok":true}'; end $$`);
  const t = (await db.exec(s)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows;
  assert.deepEqual(t.filter(r => !['PASS', 'INFO'].includes(r.result)), []); assert.ok(t.length >= 24, String(t.length)); assert.deepEqual(t.filter(r => /^K/.test(r.step)).map(r => r.step.slice(0, 2)).sort(), ['K1', 'K2', 'K3', 'K4', 'K6', 'K7'], 'the refused end was really tried'); assert.ok(t.filter(r => r.result === 'INFO').length === 5);
  assert.deepEqual((await db.query(`select to_regprocedure('public.patient_allergy_state(uuid)') f, to_regclass('public.patient_allergy_records') t, (select count(*)::int from public.patients) n`)).rows[0], { f: null, t: null, n: 3 });
  console.log('allergy-notes-live-sql: ok (' + t.length + ' steps)'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
