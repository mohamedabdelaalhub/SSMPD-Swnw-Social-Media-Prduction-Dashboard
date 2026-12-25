// On a booted reception database (helpers/reception.cjs: the real book / arrive / cancel commands): the REAL follow-up reminders (20261121120000), the REAL included / fee follow-ups
// (20261128160000), the REAL doctor_day (cut from 20261221300000 / 310000), then 20261224360000. Small live helpers this partial database lacks are stubs. Invented rows only.
// Accounts: 3 reception (made by the harness), 4 the doctor, 5 customer service, 6 nursing, 7 another doctor.
const fs = require('fs'), read = f => fs.readFileSync(f, 'utf8'), mig = n => read('supabase/migrations/' + n);
const MIG = 'supabase/migrations/20261224360000_doctor_followup_dates.sql', RB = 'supabase/rollbacks/20261224360000_doctor_followup_dates.rollback.sql';
const cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b, i); if (i < 0 || j < 0) throw Error('followup-dates-db: ' + a); return s.slice(i, j + b.length) + '\n'; };
const has = async (db, sig) => (await db.query('select to_regprocedure($1) p', [sig])).rows[0].p !== null;
async function install({ db, id }, { workspace, provider, department, bare } = {}) {
  await db.exec('reset role'); const a = mig('20261221300000_doctor_day_actions.sql'), b = mig('20261221310000_doctor_day_icd_rx.sql');
  await db.exec(`alter table public.admins add column if not exists name text;
    insert into public.admins(id, role, active, name) values ('${id(4)}','sono_doctor',true,'طبيب تجربة'),('${id(5)}','customer_service',true,'خدمة عملاء تجربة'),('${id(6)}','nursing',true,'تمريض تجربة'),('${id(7)}','sono_doctor',true,'طبيب آخر');
    alter table clinic_reception.providers add column if not exists doctor_key text; update clinic_reception.providers set doctor_key = 'DA' where id = '${provider}';
    create table public.t_doctor_keys(admin_id uuid, doctor_key text); insert into public.t_doctor_keys values ('${id(4)}','DA'),('${id(7)}','DB');
    create function public.report_my_doctor_keys() returns setof text language sql stable security definer as $$ select doctor_key from public.t_doctor_keys where admin_id = public.my_admin_id() $$;
    create function public.report_workspaces(p uuid) returns table(workspace_id uuid) language sql stable security definer as $$ select '${workspace}'::uuid $$;
    create table if not exists clinic_reception.visit_triage(appointment_id uuid primary key, patient_id uuid, status text default 'recorded', bp_sys int, bp_dia int, pulse int, temp_c numeric, spo2 int, weight_kg numeric, sugar_mgdl int, chief_complaint text, chronic_meds text,
      surgery_note text, nursing_note text, allergies text, chronic_diseases text[] default '{}', recorded_at timestamptz, updated_at timestamptz default now());
    create table if not exists public.patient_medical_profile(patient_id uuid primary key, chronic_conditions jsonb default '[]');
    create table if not exists clinic_reception.queue_entries(appointment_id uuid, status text, ticket_date date);`);
  if (!(await has(db, 'clinic_reception.business_day(timestamptz)'))) await db.exec(`create function clinic_reception.business_day(t timestamptz) returns date language sql stable as $$ select (t at time zone 'Africa/Cairo')::date $$;`);
  if (!(await has(db, 'public.staff_bd_lo(date)'))) await db.exec(`create function public.staff_bd_lo(d date) returns timestamptz language sql stable as $$ select d::timestamp at time zone 'Africa/Cairo' $$;`);
  if (!(await has(db, 'clinic_reception.visit_to_collect(uuid)'))) await db.exec(`create function clinic_reception.visit_to_collect(v uuid) returns numeric language sql as $$ select 0::numeric $$;`);
  if (!(await has(db, 'clinic_reception.today()'))) await db.exec(`create function clinic_reception.today() returns date language sql stable as $$ select (now() at time zone 'Africa/Cairo')::date $$;`);
  if (!(await has(db, 'clinic_reception.consult_kind(text)'))) await db.exec(cut(mig(fs.readdirSync('supabase/migrations').find(n => n.startsWith('20261124210000'))), 'create function clinic_reception.consult_kind', '$$;'));
  if (!(await has(db, 'clinic_reception.serves_service(uuid,text,text)'))) await db.exec(`create function clinic_reception.serves_service(p uuid, d text, c text) returns boolean language sql stable as $$ select exists (select 1 from clinic_reception.providers x where x.id = p and x.department = d) $$;`);
  if (!(await has(db, 'public.clinic_reception_journey_command(uuid,text,jsonb,uuid)'))) await db.exec(`create table public.t_journey(action text, payload jsonb); create table public.t_stop(why text); create function public.clinic_reception_journey_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$ begin
    if exists (select 1 from public.t_stop) then raise exception '%', (select why from public.t_stop limit 1); end if; insert into public.t_journey values (a, p); return '{"ok":true}'; end $$;`);
  await db.exec(mig('20261121120000_reception_follow_ups.sql')); await db.exec(mig('20261128160000_follow_up_visits.sql'));
  await db.exec(cut(a, 'create table clinic_reception.doctor_visit_notes(', '\n);') + cut(a, 'create table clinic_reception.doctor_visit_notes_log(', '\n);') + cut(b, 'do $$\ndeclare t text;', 'end $$;') + cut(a, 'create function clinic_reception.doctor_day_own(', '\n$$;') + cut(b, 'create or replace function public.doctor_day(', '\nend $$;'));
  await db.exec(`revoke all on clinic_reception.doctor_visit_notes, clinic_reception.doctor_visit_notes_log from public, anon, authenticated; revoke all on function public.doctor_day(text, jsonb) from public, anon; grant execute on function public.doctor_day(text, jsonb) to authenticated;`);
  for (const [n, c] of [[5, ['view', 'book']], [6, ['view', 'execute']]]) await db.query('insert into clinic_reception.members(workspace_id, admin_id, capabilities) values ($1,$2,$3) on conflict do nothing', [workspace, id(n), c]);
  if (!bare) await db.exec(read(MIG));
}
const cairo = (t = Date.now()) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(t);
const plus = (day, n) => new Date(Date.parse(day) + n * 864e5).toISOString().slice(0, 10);
// the read-only wall as live (the functions are cut from 20261218610000): public.clinic_reception_follow_ups becomes the masking wrapper and its body moves to ro_inner. Every account's user_id is its id
const PUB = 'public.clinic_reception_follow_ups(uuid,text,jsonb)', INNER = PUB.replace('public', 'ro_inner');
async function wall(db) {
  const s = mig('20261218610000_system_supervisor.sql'), f = n => cut(s, 'create function ' + n + '(', '$$;');
  await db.exec(`reset role; create schema if not exists auth; create table if not exists auth.users(id uuid primary key); alter table auth.users add column if not exists aud text, add column if not exists role text, add column if not exists email text, add column if not exists created_at timestamptz, add column if not exists updated_at timestamptz;
    alter table public.admins add column if not exists user_id uuid; update public.admins set user_id = id where user_id is null; alter table public.admins alter column id set default gen_random_uuid(), add column if not exists email text, add column sup_money boolean not null default false, add column sup_patients boolean not null default false;
    create or replace function auth.uid() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('test.admin', true), ''))::uuid $$;
    create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), nullif(current_setting('test.admin', true), ''))::uuid $$;
    alter table clinic_reception.workspaces add column if not exists training boolean default false, add column if not exists training_archived_at timestamptz;
    ` + ['public.ro_is_sup_user', 'public.is_supervisor', 'public.sup_money', 'public.sup_patients', 'public.ro_mask_patients', 'public.ro_strip_payroll', 'public.ro_shape'].map(f).join('') + `create schema ro_inner; revoke all on schema ro_inner from public, anon, authenticated; create role service_role;
    create table ro_inner.wrapped(sig text primary key, fname text not null, ia text not null, mode text not null, grants text[] not null);` + f('ro_inner.wrap')
    + cut(s, 'alter function clinic_reception.access(uuid, text) rename', ';') + f('clinic_reception.access') + `select ro_inner.wrap('clinic_reception_follow_ups', 'patients');`);
}
const defs = async db => (await db.query(`select md5(pg_get_functiondef(p.f)) d, (select proacl::text from pg_proc where oid = p.f) a from (values ($1::regprocedure), ($2::regprocedure)) p(f)`, [PUB, INNER])).rows;
module.exports = { wall, defs, PUB, INNER, install, MIG, RB, read, cairo, plus };
