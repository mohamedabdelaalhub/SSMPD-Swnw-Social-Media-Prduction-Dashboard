// The live server's own guards on public.patients, taken word for word from their migrations, for the PGlite run of a live dry-run file: a name of two words
// and no digits, a phone and an age, no duplicate, and a branch that never changes. Without them a dry-run passes here and stops on the server.
const fs = require('node:fs'), read = f => fs.readFileSync(f, 'utf8'), DEF = '00000000-0000-4000-8000-000000000002';
const cut = (s, a, b) => { const i = s.indexOf(a), j = s.indexOf(b, i); if (i < 0 || j < 0) throw Error('live-patient-guards: ' + a); return s.slice(i, j + b.length) + '\n'; };
async function livePatientGuards(db) {
  const psy = read('supabase/migrations/20261017224904_psychology_specialist.sql'), clean = read('supabase/migrations/20261120240000_patient_name_clean_db.sql'), br = read('supabase/migrations/20261210400000_patients_branch.sql');
  await db.exec(`create schema if not exists psychcare; create schema if not exists clinic_finance; create sequence if not exists public.patient_code_seq;
    alter table public.patients alter column id set default gen_random_uuid(); alter table public.patients add column phone text, add column age integer, add column patient_code text unique, add column created_by uuid, add column branch_id uuid default '${DEF}';
    update public.patients set patient_code = id::text; alter table public.patients alter column patient_code set not null, alter column full_name set not null, alter column branch_id set not null;
    create table clinic_finance.branch_list(id uuid primary key, doc_prefix text, is_default boolean, active boolean default true, sort int); insert into clinic_finance.branch_list values ('${DEF}', null, true, true, 1);
    create table if not exists public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create or replace function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where user_id = auth.uid() and active and role = r) $$;
    create or replace function public.default_branch_id() returns uuid language sql stable as $$ select '${DEF}'::uuid $$;
    create or replace function public.my_branch_ids() returns uuid[] language sql stable as $$ select array['${DEF}'::uuid] $$;
    create or replace function public.branch_doc_no(b uuid, k text) returns text language sql as $$ select k || '-' || gen_random_uuid() $$;`);
  if (!(await db.query(`select to_regprocedure('public.patient_branch_ids()') f`)).rows[0].f) await db.exec(`create function public.patient_branch_ids() returns uuid[] language sql stable as $$ select null::uuid[] $$;`);
  await db.exec(cut(psy, 'create function psychcare.phone(', '$$;') + cut(psy, 'create function psychcare.name(', '$$;') + cut(psy, 'create function psychcare.check_basics(', 'end $$;') + cut(psy, 'create function psychcare.patient_basics_guard()', 'end $$;')
    + cut(psy, 'create trigger patient_basics_guard', ';') + cut(clean, 'create function psychcare.clean_name(', 'execute function psychcare.patient_name_clean();')
    + cut(br, 'create function public.patients_branch_stamp()', 'end $$;') + cut(br, 'create trigger patient_aa_branch_stamp', ';'));
}
module.exports = { livePatientGuards };
