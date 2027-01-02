// ci:fast
// 20270104140000: «حفظ وإبلاغ الدكتور» with nothing written, or with one of the two pressure numbers, is refused; a pressed «رفض» / «متعملش» is an answer; a draft may stay half written.
const assert=require('node:assert/strict'),{make,def,mig,rollback,id,WS}=require('./helpers/round-two-db.cjs');
const M='triage_not_empty',N=id(11);
(async()=>{const {db,val,as,fns,file}=await make(`
 insert into public.admins values('${N}','ممرضة','n@test','nursing');
 create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid,name text,file_no text);
 create table clinic_reception.appointments(id uuid primary key,workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz default now(),status text default 'booked');
 create table clinic_reception.visit_triage(appointment_id uuid primary key,workspace_id uuid not null,patient_id uuid not null,nurse_id uuid,status text not null default 'recorded',bp_sys smallint,bp_dia smallint,pulse smallint,
  temp_c numeric(4,1),spo2 smallint,weight_kg numeric(5,1),sugar_mgdl smallint,on_chronic_meds boolean,chronic_meds text,recent_surgery boolean,surgery_note text,allergies text,chronic_diseases text[] not null default '{}',
  chronic_other text,chief_complaint text,nursing_note text,profile_confirmed_at timestamptz,profile_confirmed_by uuid,revision int not null default 1,recorded_at timestamptz,updated_at timestamptz not null default now(),vital_states jsonb not null default '{}');
 create table clinic_reception.visit_triage_log(id bigint generated always as identity,appointment_id uuid not null,actor_id uuid,action text not null,revision int,snapshot jsonb,at timestamptz not null default now());
 create table public.patient_medical_profile(patient_id uuid primary key,chronic_conditions jsonb,updated_by uuid,updated_at timestamptz);
 create function clinic_reception.access(uuid,text) returns uuid language sql as $$select public.my_admin_id()$$;
 create function clinic_reception.is_nurse(uuid) returns boolean language sql as $$select true$$;
 create function clinic_reception.is_doctor_assistant(uuid) returns boolean language sql as $$select false$$;
 create function clinic_reception.today() returns date language sql as $$select current_date$$;
 create function clinic_reception.vitals_reconcile(uuid,uuid,jsonb,uuid) returns jsonb language sql as $$select '{"consumed":[],"reversed":[],"warnings":[]}'::jsonb$$;
 ${def('clinic_reception.vital_keys','clinic_reception.vital_fields','clinic_reception.vital_states_of','clinic_reception.nursing_before_vitals','public.nursing_before_cost')}
 revoke all on function clinic_reception.nursing_before_vitals(uuid,text,jsonb),public.nursing_before_cost(uuid,text,jsonb) from public;`);
 let n=100;await as(N);
 const visit=async()=>{const a=id(++n);await db.query('insert into clinic_reception.appointments(id,workspace_id,patient_id) values($1,$2,$3)',[a,WS,id(50)]);return a;};
 const save=async(p,a)=>val('select public.nursing_before_cost($1,$2,$3::jsonb) r',[WS,'triage_save',JSON.stringify({appointment_id:a||await visit(),status:'recorded',chronic_diseases:[],on_chronic_meds:null,allergies:null,...p})]);
 assert.equal((await save({})).status,'recorded','the fault: an empty check');assert.equal((await save({bp_sys:180})).status,'recorded','the fault: half a pressure');
 const t0=await fns();await file(mig(M));await assert.rejects(()=>file(mig(M)));
 const EMPTY=/لسه ما كتبتش أي قياس/,PAIR=/رقمين ضغط الدم/;
 for(const p of [{},{vital_states:{}},{allergies:'  '},{chronic_diseases:[' ']}])await assert.rejects(()=>save(p),EMPTY,JSON.stringify(p));
 for(const p of [{bp_sys:180},{bp_dia:90,pulse:80},{vital_states:{bp:'measured'},pulse:70}])await assert.rejects(()=>save(p),PAIR,JSON.stringify(p));
 await assert.rejects(()=>save({bp_sys:120,bp_dia:80,vital_states:{pulse:'measured'}}),/من غير رقم/);
 for(const p of [{bp_sys:180,bp_dia:110},{pulse:80},{vital_states:{bp:'refused'}},{vital_states:{weight:'not_done'}},{on_chronic_meds:false},{allergies:'لا يوجد'},{chronic_diseases:['سكر']},{nursing_note:'اتأخر'}])
  assert.equal((await save(p)).status,'recorded',JSON.stringify(p));
 // a draft is not told to the doctor: half of it may wait; the refused save leaves the draft as it was
 const a=await visit();assert.equal((await save({status:'draft',bp_sys:180},a)).status,'draft');await assert.rejects(()=>save({bp_sys:180},a),PAIR);
 assert.equal(await val('select status||bp_sys from clinic_reception.visit_triage where appointment_id=$1',[a]),'draft180');
 const t1=await fns(),g=t1.find(x=>x.f.includes('triage_must_say'));assert(!/(^|,|\{)(anon|authenticated)?=X/.test(g.a),'the helper is not callable by clients: '+g.a);
 for(const x of t0)assert.equal(t1.find(y=>y.f===x.f).a,x.a,'grants kept '+x.f);
 await file(rollback(M));assert.deepEqual(await fns(),t0,'the exact old text');await file(mig(M));
 console.log('PASS pre-examination check: no empty «تم الفحص», both pressure numbers or none');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
