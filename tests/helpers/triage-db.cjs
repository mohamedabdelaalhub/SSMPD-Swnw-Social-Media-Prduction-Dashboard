// The pre-examination check on PGlite: the real columns and length limits of the server, and the untouched functions under clinic_reception_nursing.
const fs=require('fs'),path=require('path'),{make,def,id,WS}=require('./patient-safety-db.cjs'),root=path.resolve(__dirname,'../..');
const SQL=`
 create table clinic_reception.visit_triage(appointment_id uuid primary key,workspace_id uuid not null,patient_id uuid not null,nurse_id uuid,status text not null default 'recorded',bp_sys smallint check(bp_sys between 40 and 300),bp_dia smallint check(bp_dia between 20 and 200),pulse smallint,
  temp_c numeric(4,1),spo2 smallint,weight_kg numeric(5,1),sugar_mgdl smallint,on_chronic_meds boolean,chronic_meds text check(length(chronic_meds)<=500),recent_surgery boolean,surgery_note text check(length(surgery_note)<=500),allergies text check(length(allergies)<=300),chronic_diseases text[] not null default '{}',
  chronic_other text check(length(chronic_other)<=300),chief_complaint text check(length(chief_complaint)<=800),nursing_note text check(length(nursing_note)<=800),profile_confirmed_at timestamptz,profile_confirmed_by uuid,revision int not null default 1,recorded_at timestamptz,updated_at timestamptz not null default now(),vital_states jsonb not null default '{}');
 create table clinic_reception.visit_triage_log(id bigint generated always as identity,appointment_id uuid not null,actor_id uuid,action text not null,revision int,snapshot jsonb,at timestamptz not null default now());
 create table public.patient_medical_profile(patient_id uuid primary key,chronic_conditions jsonb,updated_by uuid,updated_at timestamptz);
 create function clinic_reception.access(uuid,text) returns uuid language sql as $$select public.my_admin_id()$$;
 create function clinic_reception.is_nurse(uuid) returns boolean language sql as $$select exists(select 1 from public.admins where id=$1 and role='nursing')$$;
 create function clinic_reception.is_doctor_assistant(uuid) returns boolean language sql as $$select false$$;
 create function clinic_reception.today() returns date language sql as $$select current_date$$;
 create function clinic_reception.vitals_reconcile(uuid,uuid,jsonb,uuid) returns jsonb language sql as $$select '{"consumed":[],"reversed":[],"warnings":[]}'::jsonb$$;
 ${def('vital_keys','vital_fields','vital_states_of','nursing_before_vitals','nursing_before_cost')}
 revoke all on function public.nursing_before_cost(uuid,text,jsonb),clinic_reception.nursing_before_vitals(uuid,text,jsonb) from public;`;
// «no empty check» (20270101100000, its own PR): the file itself when it is in this branch, its copy otherwise
const dir=path.join(root,'supabase/migrations'),own=fs.readdirSync(dir).find(f=>f.endsWith('_triage_not_empty.sql'));
const NOT_EMPTY=fs.readFileSync(own?path.join(dir,own):path.join(__dirname,'triage-not-empty.sql'),'utf8');
module.exports={makeTriage:sql=>make(SQL+(sql||'')),NOT_EMPTY,id,WS};
