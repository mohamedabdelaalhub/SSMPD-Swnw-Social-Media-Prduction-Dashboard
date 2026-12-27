// The medical-file test database: the REAL supabase/setup.sql, the captured live tables and every migration before `until`, applied to PGlite in order, with small stand-ins for auth / storage /
// cron. A statement that needs something PGlite does not have is skipped, and what the medical file needs is asserted at the end — a missing piece stops the test, it never passes silently.
// Invented accounts and patients only. ~15 seconds, so a test builds it once.
const fs = require('node:fs'), path = require('node:path'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..', '..'), read = f => fs.readFileSync(path.join(ROOT, f), 'utf8');
const id = (a, n) => a.repeat(8) + '-0000-4000-8000-' + String(n).padStart(12, '0');
const STUBS = `create role anon; create role authenticated; create role service_role bypassrls; create role supabase_auth_admin; create role authenticator;
create schema auth; create schema storage; create schema extensions; create schema vault; create schema cron; create schema net; create schema legacy_dashboard; create schema hub; create schema performance_private;
create table auth.users(id uuid primary key default gen_random_uuid(), email text, raw_user_meta_data jsonb, raw_app_meta_data jsonb, created_at timestamptz, last_sign_in_at timestamptz, phone text, banned_until timestamptz, updated_at timestamptz, aud text, role text);
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}') $$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt()->>'sub')::uuid $$; create function auth.role() returns text language sql stable as $$ select auth.jwt()->>'role' $$;
create function auth.email() returns text language sql stable as $$ select auth.jwt()->>'email' $$;
create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects(id uuid default gen_random_uuid() primary key, bucket_id text, name text, owner uuid, metadata jsonb, created_at timestamptz default now()); alter table storage.objects enable row level security;
create function storage.foldername(n text) returns text[] language sql as $$ select string_to_array(n, '/') $$; create function storage.filename(n text) returns text language sql as $$ select n $$; create function storage.extension(n text) returns text language sql as $$ select n $$;
create table vault.secrets(id uuid default gen_random_uuid(), name text, secret text, description text); create view vault.decrypted_secrets as select id, name, secret decrypted_secret from vault.secrets;
create table cron.job(jobid bigint, jobname text, schedule text, command text, active boolean); create function cron.schedule(a text, b text, c text) returns bigint language sql as $$ select 1::bigint $$; create function cron.unschedule(a text) returns boolean language sql as $$ select true $$;
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 1) returns bigint language sql as $$ select 1::bigint $$;
grant usage on schema public, auth, storage, extensions to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role; alter default privileges in schema public grant all on functions to anon, authenticated, service_role; alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;`;
function split(s) {
  const out = []; let i = 0, b = 0;
  while (i < s.length) {
    if (s.startsWith('--', i)) { i = s.indexOf('\n', i); if (i < 0) i = s.length; continue; }
    if (s.startsWith('/*', i)) { i = s.indexOf('*/', i) + 2; continue; }
    if (s[i] === "'") { for (i++; i < s.length; i++) if (s[i] === "'") { if (s[i + 1] === "'") i++; else break; } i++; continue; }
    if (s[i] === '"') { i = s.indexOf('"', i + 1) + 1; continue; }
    const m = s[i] === '$' && /^\$[A-Za-z_0-9]*\$/.exec(s.slice(i, i + 60)); if (m) { i = s.indexOf(m[0], i + m[0].length) + m[0].length; continue; }
    if (s[i] === ';') { out.push(s.slice(b, i + 1)); b = i + 1; } i++;
  }
  if (s.slice(b).trim()) out.push(s.slice(b)); return out;
}
async function base(until) {
  const ext = {}; for (const e of ['pgcrypto', 'pg_trgm', 'uuid_ossp', 'btree_gist', 'unaccent', 'citext']) { try { Object.assign(ext, require('@electric-sql/pglite/contrib/' + e)); } catch { /* optional */ } }
  const db = await PGlite.create({ extensions: ext }); await db.exec(STUBS);
  for (const e of Object.keys(ext)) await db.exec(`create extension if not exists "${e === 'uuid_ossp' ? 'uuid-ossp' : e}"`).catch(() => {});
  const run = async s => { s = s.replace(/^\s*\\.*$/gm, '').replace(/create extension[^;]*;/gi, '').replace(/(alter|create|drop)\s+publication[^;]*;/gi, '').replace(/extensions\.(digest|gen_random_bytes|crypt|gen_salt|hmac)/g, 'public.$1').replace(/create index concurrently/gi, 'create index');
    try { await db.exec(s); return true; } catch { await db.exec('rollback').catch(() => {}); return false; } };
  const loose = async f => { for (const s of split(read(f))) if (!/^\s*(begin|commit)\s*;\s*$/i.test(s)) await run(s); };
  await loose('supabase/setup.sql');
  const cap = fs.readdirSync(path.join(ROOT, 'supabase/live-capture')).filter(f => f.endsWith('.sql')), late = f => /tables|addendum/.test(f) ? 0 : 1;
  for (const f of cap.sort((a, b) => late(a) - late(b) || a.localeCompare(b))) await loose('supabase/live-capture/' + f);
  await loose('supabase/contracting_entities.sql'); await loose('supabase/contracting_entities_v2.sql');
  await db.exec(`alter table public.patient_accounts add column if not exists activation_completed_at timestamptz, add column if not exists login_email text; insert into auth.users(id, email) values ('${id('a', 99)}', 'boss@example.invalid');
    insert into public.admins(id, email, user_id, name, role, active) values ('${id('b', 99)}', 'boss@example.invalid', '${id('a', 99)}', 'مدير تجربة', 'super_admin', true)`);
  for (const f of fs.readdirSync(path.join(ROOT, 'supabase/migrations')).filter(f => f.endsWith('.sql') && f < until).sort()) if (!await run(read('supabase/migrations/' + f))) await loose('supabase/migrations/' + f);
  await db.exec('reset role; select set_config(\'request.jwt.claims\', \'\', false)');
  const miss = (await db.query(`select x from unnest(array['public.psychology_snapshot(uuid)','public.patient_allergy_can(uuid,text)','public.rx_adherence(uuid,uuid,uuid)','public.report_my_doctor_keys()','public.patient_branch_ids()',
    'public.doctor_day_case_patient(uuid)','public.doctor_day(text,jsonb)','public.medical_report_can_write()','public.patient_reception_visits(uuid)']) x where to_regprocedure(x) is null
    union all select x from unnest(array['public.patient_psychology_sessions','public.patient_rx_items','public.patient_allergy_records','clinic_reception.doctor_visit_notes','clinic_reception.visit_triage','clinic_people.people']) x where to_regclass(x) is null`)).rows;
  if (miss.length) throw Error('medfile-db: missing ' + miss.map(r => r.x).join(', '));
  return db;
}
// accounts: key → [role, flags]. Everybody belongs to the default branch unless `zm`.
const PEOPLE = { boss2: ['super_admin'], gm: ['general_manager'], reception: ['reception'], reception_view: ['reception', { has_archive_reception_access: true }], reception_archive: ['reception', { has_archive_access: true }], cs: ['customer_service'],
  cs_review: ['customer_service', { has_archive_review_access: true }], archive: ['page_manager', { has_archive_access: true }], head_nursing: ['head_nursing'], nursing: ['nursing'], assistant: ['doctor_assistant'],
  doctor: ['sono_doctor', { has_archive_view_only: true }], doctor_plain: ['sono_doctor'], doctor_other: ['sono_doctor', { has_archive_view_only: true }], doctor_ref: ['sono_doctor', { has_archive_view_only: true }], psychiatrist: ['sono_doctor', { has_archive_view_only: true }],
  psychologist: ['psychology_specialist'], psychologist_other: ['psychology_specialist'], accountant: ['accountant'], fm: ['financial_manager'], designer: ['designer'], keyed_reception: ['reception'], left_doctor: ['sono_doctor', { active: false }],
  nursing_archive: ['nursing', { has_archive_access: true }], nursing_review: ['nursing', { has_archive_review_access: true }], nursing_head: ['nursing', { has_archive_access: true }] };
const EXTRA = { nursing_head: 'head_nursing' };   // a second role on the same account
const KEYS = { doctor: 'TD1', doctor_plain: 'TD2', doctor_other: 'TD3', psychiatrist: 'TD4', psychologist: 'TD5', psychologist_other: 'TD6', left_doctor: 'TD8', keyed_reception: 'TD7' };
const names = Object.keys(PEOPLE), uid = k => id('a', names.indexOf(k) + 1), aid = k => id('b', names.indexOf(k) + 1);
const P = { one: id('c', 1), two: id('c', 2) }, WS = id('d', 1);
const MED = ['patient_medical_profile', 'patient_visits', 'patient_medical_reports', 'patient_echo_reports', 'patient_dental_reports', 'patient_physio_reports', 'patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests',
  'patient_nutrition_visits', 'patient_speech_profiles', 'patient_speech_sessions', 'patient_psychology_profiles', 'patient_psychology_sessions', 'patient_development_assessments', 'patient_files'];
async function seed(db) {
  await db.exec("set session_replication_role = replica");
  for (const k of names) { const [role, f = {}] = PEOPLE[k], fl = { active: true, ...f }, c = Object.keys(fl);
    await db.exec(`insert into auth.users(id, email) values ('${uid(k)}', '${k}@example.invalid'); insert into public.admins(id, user_id, email, name, role${c.map(x => ', ' + x).join('')}) values ('${aid(k)}', '${uid(k)}', '${k}@example.invalid', 'حساب تجربة ${names.indexOf(k) + 1}', '${role}'${c.map(x => ', ' + fl[x]).join('')});`); }
  for (const [k, r] of Object.entries(EXTRA)) await db.exec(`insert into public.admin_extra_roles(admin_id, role) values ('${aid(k)}', '${r}')`);
  const br = '(select public.default_branch_id())';
  await db.exec(Object.entries(KEYS).map(([k, v], i) => `insert into clinic_people.people(id, admin_id, full_name, doctor_key, kind, status, created_by, branch_id) select '${id('e', i + 1)}', '${aid(k)}', 'طبيب تجربة', '${v}', kind, st, '${aid('boss2')}', ${br} from (select 'doctor' kind, 'active' st) q;`).join('\n'));
  for (const n of [1, 2]) await db.exec(`insert into public.patients(id, patient_code, full_name, phone, age, branch_id) values ('${id('c', n)}', 'P-T-${n}', 'مريض تجربة', '0190000000${n}', 30, ${br})`);
  await db.exec(`insert into clinic_reception.workspaces(id, name, mode, owner_id, branch_id) values ('${WS}', 'تجربة', 'live', '${aid('boss2')}', ${br});
    insert into clinic_reception.patients(id, workspace_id, patient_id, file_no, name, created_by) values ('${id('f', 1)}', '${WS}', '${P.one}', 'P-T-1', 'مريض تجربة', '${aid('boss2')}'), ('${id('f', 2)}', '${WS}', '${P.two}', 'P-T-2', 'مريض تجربة', '${aid('boss2')}');
    insert into clinic_reception.services(id, workspace_id, code, name, department, price, minutes) values ('${id('9', 1)}', '${WS}', 'T1', 'كشف تجربة', 'باطنة', 100, 20);`);
  const dep = { TD1: 'باطنة', TD2: 'باطنة', TD3: 'الصدر والأمراض التنفسية', TD4: 'النفسية والتخاطب', TD5: 'النفسية والتخاطب', TD6: 'النفسية والتخاطب', TD7: 'باطنة', TD8: 'باطنة' };
  for (const [i, k] of Object.keys(dep).entries()) await db.exec(`insert into clinic_reception.providers(id, workspace_id, name, doctor_key, department, branch) values ('${id('8', i + 1)}', '${WS}', 'طبيب تجربة ${i + 1}', '${k}', '${dep[k]}', 'تجربة')`);
  for (const p of ['one', 'two']) { const v = `'${P[p]}'`, b = `'${aid('boss2')}'`;
    await db.exec(`insert into public.patient_medical_profile(patient_id, chronic_conditions) values (${v}, '[]'); insert into public.patient_visits(patient_id, visit_date) values (${v}, now()); insert into public.patient_medical_reports(patient_id, report_date, body_text) values (${v}, current_date, 'x');
      insert into public.patient_echo_reports(patient_id, report_date) values (${v}, current_date); insert into public.patient_dental_reports(patient_id, report_date) values (${v}, current_date); insert into public.patient_physio_reports(patient_id, visit_date) values (${v}, current_date);
      insert into public.patient_prescriptions(patient_id, report_date, rx_text, created_by) values (${v}, current_date, 'x', ${b}); insert into public.patient_lab_requests(patient_id, report_date) values (${v}, current_date); insert into public.patient_radiology_requests(patient_id, report_date) values (${v}, current_date);
      insert into public.patient_nutrition_visits(patient_id, visit_date) values (${v}, current_date); insert into public.patient_speech_profiles(patient_id) values (${v}); insert into public.patient_speech_sessions(patient_id, session_number) values (${v}, 1);
      insert into public.patient_psychology_profiles(patient_id, created_by) values (${v}, ${b}); insert into public.patient_psychology_sessions(patient_id, session_number, specialist_notes, created_by) values (${v}, 1, 'x', ${b});
      insert into public.patient_development_assessments(patient_id, assessment_kind, details, created_by, updated_by) values (${v}, 'behavior', '{}', ${b}, ${b});
      insert into public.patient_files(patient_id, category, file_name, drive_file_id) values (${v}, 'lab_result', 'تجربة.pdf', 'd1-${p}'), (${v}, 'id_document', 'تجربة.pdf', 'd2-${p}');`); }
  await db.exec("set session_replication_role = origin");
}
// an appointment of patient `p` with provider TDn; when: days from now
const appt = (db, p, td, status = 'completed', days = -10) => db.exec(`set session_replication_role = replica; insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
  values ('${WS}', '${id('f', p === 'one' ? 1 : 2)}', '${id('8', td)}', '${id('9', 1)}', now() + interval '${days} day', now() + interval '${days} day' + interval '20 minute', '${status}', '${aid('boss2')}'); set session_replication_role = origin;`);
function api(db) {
  const as = async (k, f) => { await db.exec(`reset role; select set_config('request.jwt.claims', '${JSON.stringify({ sub: uid(k), role: 'authenticated' })}', false); set role authenticated`); try { return await f(); } finally { await db.exec("reset role; select set_config('request.jwt.claims', '', false)"); } };
  const q = async s => (await db.query(s)).rows, val = async s => Object.values((await q(s))[0])[0];
  return { as, q, val, count: (k, t, p = 'one') => as(k, async () => Number(await val(`select count(*) from public.${t} where patient_id = '${P[p]}'`))),
    err: (k, s) => as(k, async () => { await db.exec('begin'); try { const r = await db.query(s); return 'ok ' + (r.affectedRows ?? r.rows.length); } catch (e) { return e.message; } finally { await db.exec('rollback'); } }) };
}
module.exports = { base, seed, api, appt, id, uid, aid, P, WS, MED, PEOPLE, names, read };
