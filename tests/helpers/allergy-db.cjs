// The prescription-form test database (roles, branch and assistant walls, read-only supervisor wall) + the REAL public.doctor_day of 20261221310000 and its note tables
// (cut from their migrations), then 20261224320000. The journey command is a stub that can be told to refuse. Invented rows only.
const { makeForm, U, P, id, read, WS } = require('./rx-form-db.cjs');
const MIG = 'supabase/migrations/20261224320000_allergy_notes_safety.sql', RB = 'supabase/rollbacks/20261224320000_allergy_notes_safety.rollback.sql';
const cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b, i); if (i < 0 || j < 0) throw Error('allergy-db: ' + a); return s.slice(i, j + b.length) + '\n'; };
const AP = { now: id('7', 1), old: id('7', 2), other: id('7', 3), oldest: id('7', 4), stranger: id('7', 5) };   // today's case; my earlier visit; another doctor's; an earlier one; another patient
async function doctorDay(h) {
  const { db } = h, a = read('supabase/migrations/20261221300000_doctor_day_actions.sql'), b = read('supabase/migrations/20261221310000_doctor_day_icd_rx.sql');
  await h.root();
  await db.exec(`alter table public.admins add column if not exists name text; update public.admins set name = 'حساب ' || role;
    update public.admins set name = 'طبيب تجربة أ' where user_id = '${U.today}'; update public.admins set name = 'طبيب تجربة ب' where user_id = '${U.doc}';
    create or replace function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where user_id = auth.uid() and active and role = r) $$;
    alter table clinic_reception.patients add column name text default 'مريض تجربة', add column file_no text default 'P-1';
    alter table clinic_reception.appointments add column service_id uuid, add column arrived_at timestamptz;
    create table clinic_reception.services(id uuid primary key default gen_random_uuid(), name text);
    alter table clinic_reception.visit_triage add column status text default 'recorded', add column bp_sys int, add column bp_dia int, add column pulse int, add column temp_c numeric, add column spo2 int, add column weight_kg numeric, add column sugar_mgdl int,
      add column chief_complaint text, add column chronic_meds text, add column surgery_note text, add column nursing_note text, add column recorded_at timestamptz, add column chronic_diseases text[] default '{}';
    create function public.report_workspaces(p uuid) returns table(workspace_id uuid) language sql stable as $$ select id from clinic_reception.workspaces where mode = 'live' $$;
    create table clinic_reception.visits(id uuid, appointment_id uuid, opened_at timestamptz, status text); create table clinic_reception.queue_entries(appointment_id uuid, status text, ticket_date date);
    create function clinic_reception.visit_to_collect(v uuid) returns numeric language sql as $$ select 0::numeric $$;
    create table public.t_journey(action text, payload jsonb); create table public.t_stop(why text);
    create function public.clinic_reception_journey_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql as $$ begin
      if exists (select 1 from public.t_stop) then raise exception '%', (select why from public.t_stop limit 1); end if; insert into public.t_journey values (a, p); return '{"ok":true}'; end $$;`);
  await db.exec(cut(a, 'create table clinic_reception.doctor_visit_notes(', '\n);') + cut(a, 'create table clinic_reception.doctor_visit_notes_log(', '\n);') + cut(b, 'do $$\ndeclare t text;', 'end $$;') + cut(b, 'create or replace function public.doctor_day(', '\nend $$;'));
  await db.exec(`revoke all on clinic_reception.doctor_visit_notes, clinic_reception.doctor_visit_notes_log from public, anon, authenticated;
    revoke all on function public.doctor_day(text, jsonb) from public, anon; grant execute on function public.doctor_day(text, jsonb) to authenticated;
    delete from clinic_reception.appointments; insert into clinic_reception.services(id, name) values ('${id('8', 1)}', 'كشف تجربة');
    insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, starts_at, status, service_id) values
      ('${AP.now}','${WS}','${id('9', 1)}','${id('e', 1)}', now(), 'arrived', '${id('8', 1)}'), ('${AP.old}','${WS}','${id('9', 1)}','${id('e', 1)}', now()-interval '20 day', 'completed', '${id('8', 1)}'),
      ('${AP.oldest}','${WS}','${id('9', 1)}','${id('e', 1)}', now()-interval '50 day', 'completed', '${id('8', 1)}'), ('${AP.other}','${WS}','${id('9', 1)}','${id('e', 2)}', now()-interval '10 day', 'completed', '${id('8', 1)}'),
      ('${AP.stranger}','${WS}','${id('9', 2)}','${id('e', 1)}', now()-interval '5 day', 'completed', '${id('8', 1)}');
    insert into clinic_reception.doctor_visit_notes(appointment_id, workspace_id, patient_id, note, diagnosis, author_id)
      select x.a::uuid, '${WS}', x.p::uuid, x.n, x.d, (select id from public.admins where user_id = x.u::uuid) from (values ('${AP.old}','${id('9', 1)}','ملاحظة قديمة','تشخيص قديم','${U.today}'), ('${AP.oldest}','${id('9', 1)}','ملاحظة أقدم','','${U.today}'),
        ('${AP.other}','${id('9', 1)}','ملاحظة طبيب آخر','تشخيص آخر','${U.doc}'), ('${AP.stranger}','${id('9', 2)}','ملاحظة مريض آخر','','${U.today}')) x(a, p, n, d, u);`);
}
async function makeAllergy(opts = {}) { const h = await makeForm(); await doctorDay(h); if (!opts.bare) await h.db.exec(read(MIG)); return h; }
module.exports = { makeAllergy, U, P, AP, id, read, WS, MIG, RB };
