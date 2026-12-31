// ci:fast
// 20261231580000: the date in the customer's booking messages is in words, not «2026-12-31 20:55», and «المريض» is never said to the customer.
// The REAL functions (20261103, the live capture) and the REAL meetings.when_txt (20261215700000), on invented rows.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const name = '20261231580000_customer_message_dates', rd = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const M = rd(`supabase/migrations/${name}.sql`), RB = rd(`supabase/rollbacks/${name}.rollback.sql`), L = rd('tests/customer-message-dates-live-rollback.sql');
const part = (s, n) => s.split(`-- >>> ${n} >>>\n`)[1].split(`\n-- <<< ${n} <<<`)[0], fn = (f, head) => { const s = rd(f), i = s.search(head), a = s.slice(i), q = /as (\$\w*\$)/i.exec(a)[1]; assert(i >= 0, String(head)); return a.slice(0, a.indexOf(q, a.indexOf(q) + q.length) + q.length) + ';'; };
(async () => {
  assert.equal(part(L, 'body'), part(M, 'body')); assert.equal(part(L, 'rollback'), part(RB, 'rollback')); assert.match(L, /\nrollback;\s*$/); assert(!/\bcommit;/i.test(L));
  const db = new PGlite(), one = async (q, a) => (await db.query(q, a)).rows[0], id = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
  await db.exec(`create schema clinic_reception; create schema clinic_people; create schema meetings;
    create table clinic_reception.workspaces(id uuid, owner_id uuid); create table clinic_reception.patients(id uuid, name text); create table clinic_reception.providers(id uuid, name text, doctor_key text);
    create table clinic_people.people(doctor_key text, status text, phone text, updated_at timestamptz); create table clinic_reception.queue_entries(appointment_id uuid, workspace_id uuid, provider_id uuid, status text);
    create table clinic_reception.appointments(id uuid, workspace_id uuid, patient_id uuid, provider_id uuid, service_id uuid, starts_at timestamptz, arrived_at timestamptz, status text, created_by uuid, source text, source_evidence text, package_id uuid, package_visit_no int, device_id uuid);
    create table clinic_reception.visits(id uuid, appointment_id uuid); create table clinic_reception.journey_events(id uuid default gen_random_uuid(), workspace_id uuid, appointment_id uuid, visit_id uuid, patient_id uuid, provider_id uuid, event_type text, actor_id uuid, source text, idempotency_key text unique, metadata jsonb);
    create table msgs(n serial, kind text, body text, version text);
    create function clinic_reception.queue_journey_message(uuid, uuid, text, text, text, uuid, jsonb) returns void language sql as $$ insert into msgs(kind, body, version) values ($3, $4, $5) $$;
    create function clinic_reception.access(uuid, text) returns uuid language sql as $$ select '${id(9)}'::uuid $$;
    create function public.clinic_reception_command(uuid, text, jsonb, uuid) returns jsonb language sql as $$ update clinic_reception.appointments set starts_at = ($3 ->> 'starts_at')::timestamptz where id = ($3 ->> 'id')::uuid returning '{}'::jsonb $$;`);
  await db.exec(fn('supabase/migrations/20261215700000_meetings_schedule_invites.sql', /create function meetings\.time_txt/) + fn('supabase/migrations/20261215700000_meetings_schedule_invites.sql', /create function meetings\.when_txt/) +
    fn('supabase/migrations/20261103_reception_doctor_and_booking_notifications.sql', /create or replace function clinic_reception\.queue_appointment_communications/i) + fn('supabase/live-capture/20261107_public_a.sql', /create or replace function public\.clinic_reception_journey_reschedule\(/i) +
    `create trigger t after insert or update on clinic_reception.appointments for each row execute function clinic_reception.queue_appointment_communications();
     insert into clinic_reception.workspaces values ('${id(1)}', '${id(9)}'); insert into clinic_reception.patients values ('${id(2)}', 'اسم تجريبي'); insert into clinic_reception.providers values ('${id(3)}', 'د تجربة', 'k'); insert into clinic_people.people values ('k', 'active', '000', now());`);
  const defs = async () => (await db.query("select proname, md5(pg_get_functiondef(oid)) d from pg_proc where proname in ('queue_appointment_communications','clinic_reception_journey_reschedule') order by 1")).rows.map(r => r.d).join();
  const book = (n, at, p = id(2)) => db.query("insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, starts_at, status) values ($1,$2,$3,$4,$5::timestamptz,'booked')", [id(n), id(1), p, id(3), at]);
  const last = async k => (await one('select body, version from msgs where kind = $1 order by n desc limit 1', [k]));
  const before = await defs(); await book(10, '2026-12-31 20:55 Africa/Cairo'); assert.equal((await last('confirmation')).body, 'تم تأكيد حجزك في عيادات سونو: اسم تجريبي، 2026-12-31 20:55، د تجربة.', 'the fault'); const doctor = (await last('doctor_booking')).body.replace(/\d+\.$/, '');
  await db.exec(part(M, 'body')); await assert.rejects(db.exec(part(M, 'body')), /مختلف عن المتوقع/, 'a second run changes nothing');
  await book(11, '2026-12-31 20:55 Africa/Cairo'); const c = await last('confirmation'); assert.equal(c.body, 'تم تأكيد حجزك في عيادات سونو: اسم تجريبي، يوم الخميس 31 ديسمبر الساعة 8:55 م، د تجربة.');
  assert.match(c.version, /:booked$/); assert.equal((await last('doctor_booking')).body.replace(/\d+\.$/, ''), doctor, 'the doctor\'s own message is as it was');
  await book(12, '2027-01-02 00:05 Africa/Cairo', id(99)); assert.equal((await last('confirmation')).body, 'تم تأكيد حجزك في عيادات سونو: يوم السبت 2 يناير الساعة 12:05 ص، د تجربة.', 'no name: never «المريض»');
  await db.query("update clinic_reception.appointments set starts_at = '2027-01-01 12:00 Africa/Cairo' where id = $1", [id(11)]); assert.equal((await last('reschedule')).body, 'تم تحديث حجزك في عيادات سونو: اسم تجريبي، يوم الجمعة 1 يناير الساعة 12:00 م، د تجربة.');
  await db.query("select public.clinic_reception_journey_reschedule($1,$2,'2027-01-03 09:30 Africa/Cairo',$3)", [id(1), id(11), id(77)]); assert.equal((await last('reschedule')).body, 'تم تعديل موعدك في سونو إلى يوم الأحد 3 يناير الساعة 9:30 ص.');
  await db.exec(part(RB, 'rollback')); assert.equal(await defs(), before, 'letter for letter');
  console.log('PASS customer messages say the day and time in words; doctor messages, versions and rollback as before');
})().catch(e => { console.error(e); process.exit(1); });
