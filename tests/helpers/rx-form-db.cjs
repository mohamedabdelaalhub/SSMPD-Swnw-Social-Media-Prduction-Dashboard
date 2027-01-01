// The part A test database + what rx_form_context reads from the reception side (shapes of the real tables, invented rows), then part B's migration.
const { make, U, P, ACC, id, read } = require('./rx-portal-db.cjs');
const MIG = 'supabase/migrations/20261222310000_rx_form_context.sql', RB = 'supabase/rollbacks/20261222310000_rx_form_context.rollback.sql';
const WS = id('d', 1), WT = id('d', 2);
async function reception(db) {
  await db.exec(`create table clinic_reception.providers(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, department text, doctor_key text, active boolean default true);
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(), patient_id uuid);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, provider_id uuid, starts_at timestamptz default now(), status text default 'booked', source text);
  create table clinic_reception.visit_triage(appointment_id uuid, workspace_id uuid, patient_id uuid, allergies text, updated_at timestamptz default now());
  create table public.patient_medical_profile(patient_id uuid primary key, chronic_conditions jsonb);
  create table public.patient_nutrition_visits(id uuid primary key default gen_random_uuid(), patient_id uuid, visit_date date, template_name_snapshot text default '', meals jsonb default '[]');
  create table public.doctor_keys(admin_id uuid, doctor_key text); create table public.t_flags(admin_id uuid, ai boolean default false, scope uuid[]);
  create function clinic_reception.business_day(t timestamptz) returns date language sql stable as $$ select (t at time zone 'Africa/Cairo')::date $$;
  create function public.staff_bd_lo(d date) returns timestamptz language sql stable as $$ select d::timestamp at time zone 'Africa/Cairo' $$;
  create function public.report_my_doctor_keys() returns setof text language sql stable security definer as $$ select doctor_key from public.doctor_keys where admin_id = public.my_admin_id() $$;
  create function public.instinct_not_ai() returns boolean language sql stable security definer as $$ select not coalesce((select ai from public.t_flags where admin_id = public.my_admin_id()), false) $$;
  create function public.patient_branch_ids() returns uuid[] language sql stable security definer as $$ select scope from public.t_flags where admin_id = public.my_admin_id() $$;
  create function public.patient_in_scope(p uuid) returns boolean language sql stable security definer as $$ select p = any(public.patient_branch_ids()) $$;
  create function clinic_reception.doctor_day_own(a uuid) returns boolean language sql stable security definer as $$ select exists (select 1 from clinic_reception.appointments x join clinic_reception.providers pr on pr.id = x.provider_id
    where x.id = a and pr.doctor_key in (select public.report_my_doctor_keys()) and x.starts_at::date = now()::date and x.status <> 'cancelled') $$;
  create policy instinct_ai_block on public.patient_prescriptions as restrictive for all to authenticated using (public.instinct_not_ai()) with check (public.instinct_not_ai());
  create policy patients_branch_scope on public.patient_prescriptions as restrictive for all to authenticated using (public.patient_branch_ids() is null or public.patient_in_scope(patient_id)) with check (public.patient_branch_ids() is null or public.patient_in_scope(patient_id));
  insert into clinic_reception.workspaces values ('${WS}', false, 'live'), ('${WT}', true, 'training');
  insert into clinic_reception.providers(id, workspace_id, name, department, doctor_key) values ('${id('e', 1)}','${WS}','طبيب تجربة أ','تخصص تجريبي أ','DA'), ('${id('e', 2)}','${WS}','طبيب تجربة ب','تخصص تجريبي ب','DB'), ('${id('e', 3)}','${WT}','طبيب تدريب','تدريب','DT');
  insert into clinic_reception.patients(id, patient_id) values ('${id('9', 1)}','${P.one}'), ('${id('9', 2)}','${P.two}'), ('${id('9', 3)}','${P.three}');
  insert into public.t_flags select id from public.admins;
  insert into public.doctor_keys select id, 'DA' from public.admins where user_id = '${U.today}';
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id) values ('${WS}','${id('9', 1)}','${id('e', 1)}');
  grant usage on schema clinic_reception to authenticated; grant select on public.t_flags, public.doctor_keys to authenticated;`);
}
async function makeForm(opts = {}) { const h = await make(); await h.root(); await reception(h.db); if (!opts.bare) await h.db.exec(read(MIG)); return h; }
module.exports = { makeForm, U, P, ACC, id, read, MIG, RB, WS };
