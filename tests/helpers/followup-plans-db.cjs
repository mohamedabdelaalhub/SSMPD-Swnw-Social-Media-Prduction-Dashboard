// followup-dates-db.cjs (the real booking / arrive / execute commands and 20261224360000) + the doctors' days off (20261117190000) + the tables of the patient's file, then 20261224440000.
const fs = require('fs'), base = require('./followup-dates-db.cjs');
const MIG = 'supabase/migrations/20261224440000_followup_plans.sql', RB = 'supabase/rollbacks/20261224440000_followup_plans.rollback.sql';
async function install(h, o) {
  await base.install(h, o); const { db } = h; await db.exec('reset role');
  if (!(await db.query("select to_regclass('clinic_reception.schedule_exceptions') t")).rows[0].t) await db.exec(base.read('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(n => n.startsWith('20261117190000'))));
  await db.exec(`create table if not exists public.patient_lab_requests(id uuid primary key default gen_random_uuid(), patient_id uuid, tests jsonb not null default '[]', others_text text not null default '', created_by uuid, created_at timestamptz not null default now());
    create table if not exists public.patient_radiology_requests(id uuid primary key default gen_random_uuid(), patient_id uuid, items jsonb not null default '[]', others_text text not null default '', created_by uuid, created_at timestamptz not null default now());
    create table if not exists public.patient_files(id uuid primary key default gen_random_uuid(), patient_id uuid, category text, uploaded_at timestamptz not null default now());`);
  if (!o.barePlans) await db.exec(base.read(MIG));
}
module.exports = { ...base, install, MIG, RB, MIG36: base.MIG };
