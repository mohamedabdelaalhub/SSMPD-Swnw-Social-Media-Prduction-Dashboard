// o.notes: with the drug allergy and the dated notes (20261224320000) applied first, the release order 320000 → 360000 → 440000.
// followup-dates-db.cjs (the real booking / arrive / execute commands and 20261224360000) + the doctors' days off (20261117190000) + the tables of the patient's file, then 20261224440000.
const fs = require('fs'), base = require('./followup-dates-db.cjs');
const MIG = 'supabase/migrations/20261224440000_followup_plans.sql', RB = 'supabase/rollbacks/20261224440000_followup_plans.rollback.sql';
const NOTES = 'supabase/migrations/20261224320000_allergy_notes_safety.sql';
// what 20261224320000 asks for that the reception database does not have (small stubs: this doctor's case of today, no branch wall, not the assistant)
async function notes({ db }) {
  await db.exec(`reset role; alter table clinic_reception.visit_triage add column if not exists workspace_id uuid;
    create function public.instinct_not_ai() returns boolean language sql stable as $$ select true $$; create function public.patient_branch_ids() returns uuid[] language sql stable as $$ select null::uuid[] $$; create function public.patient_in_scope(p uuid) returns boolean language sql stable as $$ select true $$;
    create function public.is_assigned_doctor_for_patient(p uuid) returns boolean language sql stable as $$ select false $$;
    create function public.doctor_day_case_patient(p uuid) returns boolean language sql stable security definer as $$ select exists (select 1 from clinic_reception.appointments a join clinic_reception.patients r on r.id = a.patient_id where r.patient_id = p and clinic_reception.doctor_day_own(a.id)) $$;
    ${['has_archive_access', 'has_archive_review_access', 'can_access_leads', 'can_manage_all_content'].map(f => `create or replace function public.${f}() returns boolean language sql stable as $f$ select false $f$;`).join(' ')}
    ` + base.read(NOTES));
}
// the journey as the live one works, for the end of a visit: the rating message is queued, then an unexecuted service refuses the end; otherwise the visit and the booking are closed
const JOURNEY = `create or replace function public.clinic_reception_journey_command(w uuid, a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$ declare v uuid := (select id from clinic_reception.visits where appointment_id = (p->>'appointment_id')::uuid); begin
  if exists (select 1 from public.t_stop) then raise exception '%', (select why from public.t_stop limit 1); end if; insert into public.t_journey values (a, p); insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id) values (w, public.my_admin_id(), a, v);
  if a = 'visit_complete' and v is not null then
    if not exists (select 1 from clinic_reception.visits where id = v and status = 'open') or exists (select 1 from clinic_reception.orders where visit_id = v and status = 'ordered') then raise exception 'نفذ الخدمات أو ألغ غير المنفذ منها قبل إنهاء الزيارة'; end if;
    update clinic_reception.visits set status = 'completed', closed_at = now() where id = v; update clinic_reception.appointments set status = 'completed' where id = (p->>'appointment_id')::uuid; end if; return '{"ok":true}'; end $$;`;
async function install(h, o) {
  await base.install(h, o.notes ? { ...o, bare: true } : o); const { db } = h; if (o.notes) { await notes(h); if (o.before36) await o.before36(); await db.exec(base.read(base.MIG)); } await db.exec('reset role');
  if (!(await db.query("select to_regclass('clinic_reception.schedule_exceptions') t")).rows[0].t) await db.exec(base.read('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(n => n.startsWith('20261117190000'))));
  await db.exec(`create table if not exists public.patient_lab_requests(id uuid primary key default gen_random_uuid(), patient_id uuid, tests jsonb not null default '[]', others_text text not null default '', created_by uuid, created_at timestamptz not null default now());
    create table if not exists public.patient_radiology_requests(id uuid primary key default gen_random_uuid(), patient_id uuid, items jsonb not null default '[]', others_text text not null default '', created_by uuid, created_at timestamptz not null default now());
    create table if not exists public.patient_files(id uuid primary key default gen_random_uuid(), patient_id uuid, category text, uploaded_at timestamptz not null default now());`);
  if (!o.barePlans) await db.exec(base.read(MIG));
}
// visits every n days for some calendar months after a day, the last day counted, as the screen and the server count them: the number depends on the day the test
// runs (every 14 days for 6 months = 13 visits, or 12 from 31/12). A month without that day ends on its last day.
const visitsIn = (day, every, months) => {
  const [y, m, d] = day.split('-').map(Number), last = new Date(Date.UTC(y, m + months, 0)).getUTCDate(), stop = new Date(Date.UTC(y, m - 1 + months, Math.min(d, last))).toISOString().slice(0, 10);
  let n = 0; while (base.plus(day, every * (n + 1)) <= stop) n++; return n;
};
module.exports = { ...base, visitsIn, install, JOURNEY, MIG, RB, MIG36: base.MIG, RB36: base.RB, NOTES, RBNOTES: NOTES.replace('migrations', 'rollbacks').replace('.sql', '.rollback.sql') };
