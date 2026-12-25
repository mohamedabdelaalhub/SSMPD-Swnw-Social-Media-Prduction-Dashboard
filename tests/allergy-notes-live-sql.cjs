// ci:fast
// The live dry-run (tests/allergy-notes-live-rollback.sql) holds the migration and the rollback word for word, passes every step on PGlite and keeps nothing.
const assert = require('node:assert/strict'), { makeAllergy, read, MIG, RB, U, AP, id, WS } = require('./helpers/allergy-db.cjs');
(async () => {
  const body = f => { const x = read(f); return x.slice(x.indexOf('\nbegin;\n') + 8, x.lastIndexOf('\ncommit;')); }, s = read('tests/allergy-notes-live-rollback.sql');
  assert.ok(s.includes(body(MIG)), 'migration body differs'); assert.ok(s.includes(body(RB)), 'rollback body differs'); assert.match(s, /\nrollback;\s*$/); assert.doesNotMatch(s, /^commit;/m);
  const h = await makeAllergy({ bare: true }), { db } = h; await db.exec(`alter table public.admins add column created_at timestamptz default now(), add column has_archive_access boolean;
    create table if not exists public.admin_extra_roles(admin_id uuid, role text); update public.admins set role='super_admin' where role='general_manager'; update public.admins set role='reception' where role='customer_service'`);
  await require('./helpers/live-patient-guards.cjs').livePatientGuards(db);
  // what the throwaway visit of the K rows needs: accounts, the HR file that links the doctor, and a small desk (walk_in / arrive / order_cancel as the real ones answer). Then a small journey
  // like the live one: an unexecuted service refuses the end AFTER the message was queued; otherwise the visit closes. The real ones run in the live dry-run.
  await db.exec(`create schema if not exists auth; create table if not exists auth.users(id uuid primary key); alter table auth.users add column if not exists aud text, add column if not exists role text, add column if not exists email text, add column if not exists created_at timestamptz, add column if not exists updated_at timestamptz;
    alter table public.admins alter column id set default gen_random_uuid(), add column if not exists email text; create schema if not exists clinic_people; create table clinic_people.people(admin_id uuid, doctor_key text unique, full_name text, kind text, created_by uuid);
    insert into clinic_people.people(admin_id, doctor_key) select a.id, k.k from public.admins a, lateral (values ('${U.today}'::uuid, (select doctor_key from clinic_reception.providers where id='${id('e', 1)}')), ('${U.doc}'::uuid, 'other-key')) k(u, k) where a.user_id = k.u;
    create or replace function public.report_my_doctor_keys() returns setof text language sql stable security definer as $$ select doctor_key from clinic_people.people where admin_id = public.my_admin_id() $$;
    alter table clinic_reception.workspaces add column if not exists branch_id uuid; update clinic_reception.workspaces set branch_id = public.default_branch_id(); create table clinic_reception.members(workspace_id uuid, admin_id uuid, capabilities text[]);
    alter table clinic_reception.providers add column if not exists branch text; alter table clinic_reception.patients add column if not exists workspace_id uuid, add column if not exists phone text, add column if not exists created_by uuid;
    alter table clinic_reception.services add column workspace_id uuid default '${WS}', add column department text default 'تخصص تجريبي أ', add column price numeric default 100, add column active boolean default true, add column requires_device boolean default false, add column bom jsonb default '[]', add column minutes int default 20;
    alter table clinic_reception.appointments add column if not exists ends_at timestamptz; alter table clinic_reception.visits alter column id set default gen_random_uuid();
    create table clinic_reception.orders(id uuid default gen_random_uuid(), visit_id uuid, status text); create table clinic_reception.outbox(appointment_id uuid, kind text); create table clinic_reception.commands(actor_id uuid, action text); create table clinic_reception.audit(actor_id uuid, action text);
    create table clinic_reception.journey_events(appointment_id uuid, event_type text); create table public.t_desk(broken boolean default false); insert into public.t_desk values (false);
    create function public.clinic_reception_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$ declare v uuid; begin
      if (select broken from public.t_desk) then raise exception 'المركز مقفول اليوم ده'; end if;
      if a = 'walk_in' then insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, status) values (w, (p->>'patient_id')::uuid, (p->>'provider_id')::uuid, (p->>'service_id')::uuid, now(), 'booked') returning id into v;
      elsif a = 'arrive' then update clinic_reception.appointments set status = 'arrived' where id = (p->>'id')::uuid; insert into clinic_reception.visits(appointment_id, status) values ((p->>'id')::uuid, 'open') returning id into v; insert into clinic_reception.orders(visit_id, status) values (v, 'ordered');
      elsif a = 'order_cancel' then update clinic_reception.orders set status = 'cancelled' where id = (p->>'id')::uuid and status = 'ordered' returning id into v; else raise exception 'unknown'; end if;
      return jsonb_build_object('id', v); end $$;
    create or replace function public.clinic_reception_journey_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$ declare ap uuid := (p->>'appointment_id')::uuid; v uuid := (select id from clinic_reception.visits where appointment_id = ap and status = 'open'); begin
      insert into clinic_reception.outbox values (ap, 'rating'); insert into clinic_reception.audit values (public.my_admin_id(), a); insert into clinic_reception.commands values (public.my_admin_id(), a); insert into clinic_reception.journey_events values (ap, a);
      if v is null or exists (select 1 from clinic_reception.orders where visit_id = v and status = 'ordered') then raise exception 'نفذ الخدمات أو ألغ غير المنفذ منها قبل إنهاء الزيارة'; end if;
      update clinic_reception.visits set status = 'completed' where id = v; update clinic_reception.appointments set status = 'completed' where id = ap; return '{"ok":true}'; end $$`);
  const run = async () => (await db.exec(s)).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows, bad = l => l.filter(r => !['PASS', 'INFO'].includes(r.result)), ks = l => l.filter(r => /^K[1-9]/.test(r.step)).map(r => r.step.slice(0, 2) + (r.step.includes('real open visit') ? '+' : '')).sort(), ALL = ['K1', 'K2', 'K3', 'K4', 'K6', 'K7', 'K9'];
  // nobody has an open visit (after closing): the rows run on the throwaway one all the same, as PASS / FAIL
  const night = await run(); assert.deepEqual(bad(night), [], 'after closing'); assert.deepEqual(ks(night), ALL, 'the refused end is tried with no open visit at all');
  // the desk refuses everything: that is a FAILURE with its reason, never a quiet INFO
  await db.exec('update public.t_desk set broken = true'); const shut = bad(await run()); assert.equal(shut.length, 1); assert.match(shut[0].step + shut[0].actual, /^K0 a throwaway visit.*blocked after 1 services: P0001 المركز مقفول/); await db.exec('update public.t_desk set broken = false');
  // an old ending that loses the text (the fault the owner reported) is caught by the rows
  const old = (await db.exec(s.replace("if p_action = 'done' and own and coalesce(p->>'keep', '') = 'true' then", 'if false then'))).filter(r => r.fields.some(f => f.name === 'result')).at(-1).rows; assert.ok(bad(old).some(r => /^K/.test(r.step)), 'the K rows can fail');
  // the day: a doctor's real open visit is tried too
  await db.exec(`insert into clinic_reception.visits(id, appointment_id, status) values ('${id('c', 1)}','${AP.now}','open'); insert into clinic_reception.orders(visit_id, status) values ('${id('c', 1)}','ordered')`);
  const t = await run();
  assert.deepEqual(bad(t), []); assert.ok(t.length >= 24, String(t.length)); assert.deepEqual(ks(t), ALL.flatMap(k => [k, k + '+']), 'the refused end was really tried on both'); assert.ok(t.filter(r => r.result === 'INFO').length === 6);
  assert.deepEqual((await db.query(`select to_regprocedure('public.patient_allergy_state(uuid)') f, to_regclass('public.patient_allergy_records') t, (select count(*)::int from public.patients) n`)).rows[0], { f: null, t: null, n: 3 });
  console.log('allergy-notes-live-sql: ok (' + t.length + ' steps)'); process.exit(0);
})().catch(e => { console.error(e.message, e.stack.split('\n').filter(l => /tests/.test(l)).slice(0, 2).join('\n')); process.exit(1); });
