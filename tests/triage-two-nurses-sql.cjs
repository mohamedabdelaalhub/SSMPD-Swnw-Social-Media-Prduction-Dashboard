// ci:fast
// 20261231950000: a second nurse who opened the pre-examination check before her colleague saved no longer wipes the colleague's readings and the
// allergy. Real triage_save chain (nursing_before_cost → nursing_before_vitals): the stale save merges, the up-to-date save still clears a box.
const assert=require('node:assert/strict'),{make,def,mig,rollback,id,WS,N1,N2}=require('./helpers/patient-safety-db.cjs');
const M='triage_two_nurses',F='public.nursing_before_cost(uuid,text,jsonb)';
(async()=>{const {db,as,val,body}=await make(`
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
 ${def('vital_keys','vital_fields','vital_states_of','nursing_before_vitals','nursing_before_cost','allergy_norm','allergy_none')}
 revoke all on function ${F} from public;`);
 let n=100;const visit=async()=>{const a=id(++n);await db.query("insert into clinic_reception.appointments(id,workspace_id,patient_id) values($1,$2,$3)",[a,WS,id(50)]);return a;};
 const save=async(who,a,p)=>{await as(who);return val('select '+F.split('(')[0]+'($1,$2,$3::jsonb) r',[WS,'triage_save',JSON.stringify({appointment_id:a,status:'recorded',...p})]);};
 const row=async a=>(await db.query('select * from clinic_reception.visit_triage where appointment_id=$1',[a])).rows[0];
 const FIRST={bp_sys:180,bp_dia:110,allergies:'بنسلين',chronic_diseases:['ضغط'],chief_complaint:'صداع',base_revision:0,vital_states:{bp:'measured'}};
 const WEIGHT={weight_kg:71,allergies:null,chronic_diseases:[],chief_complaint:null,vital_states:{bp:'not_done',pulse:'not_done',temp:'not_done',spo2:'not_done',weight:'measured',sugar:'not_done'}};
 // the fault itself, on the untouched function
 let a=await visit();await save(N1,a,FIRST);await save(N2,a,{...WEIGHT,base_revision:0});let r=await row(a);
 assert.deepEqual([r.allergies,r.bp_sys],[null,null],'the fault exists before the migration');
 const before=await body(F);await db.exec(mig(M));await assert.rejects(()=>db.exec(mig(M)),/تم تطبيق/);await db.exec('rollback');
 // empty boxes of a stale form, with the revision it was opened on and from an old page that sends none
 for(const base of [{base_revision:0},{}]){a=await visit();await save(N1,a,FIRST);const res=await save(N2,a,{...WEIGHT,...base});r=await row(a);
  assert.deepEqual([r.allergies,r.bp_sys,r.bp_dia,+r.weight_kg,r.chief_complaint,r.chronic_diseases],['بنسلين',180,110,71,'صداع',['ضغط']]);
  assert.deepEqual([r.vital_states.bp,r.vital_states.weight],['measured','measured']);assert.deepEqual([...res.kept].sort(),['allergies','bp','chief_complaint','chronic_diseases']);}
 // both wrote: the newer reading, both texts, chronic diseases added up, «لا يوجد» never replaces an allergy (either order)
 a=await visit();await save(N1,a,{...FIRST,on_chronic_meds:true,chronic_meds:'أ'});await save(N2,a,{...FIRST,bp_sys:150,bp_dia:90,allergies:'أسبرين',chief_complaint:'دوخة',chronic_diseases:['سكر'],on_chronic_meds:false});r=await row(a);
 assert.deepEqual([r.bp_sys,r.allergies,r.chief_complaint,r.chronic_diseases,r.on_chronic_meds,r.chronic_meds],[150,'بنسلين، أسبرين','صداع، دوخة',['ضغط','سكر'],true,'أ']);
 a=await visit();await save(N1,a,FIRST);await save(N2,a,{allergies:'لا يوجد',base_revision:0});assert.equal((await row(a)).allergies,'بنسلين');
 a=await visit();await save(N1,a,{allergies:'لا يوجد',base_revision:0});await save(N2,a,{allergies:'بنسلين',base_revision:0});assert.equal((await row(a)).allergies,'بنسلين');
 // a colleague's draft on an old form does not take the check away from the doctor
 a=await visit();await save(N1,a,FIRST);assert.equal((await save(N2,a,{...WEIGHT,status:'draft',base_revision:0})).status,'recorded');
 // opened after the save (same revision), or the same nurse again: the save is exactly hers, clearing included
 a=await visit();const rev=(await save(N1,a,FIRST)).revision;const res=await save(N2,a,{...WEIGHT,base_revision:rev});r=await row(a);assert.deepEqual([r.allergies,r.bp_sys,res.kept],[null,null,[]]);
 a=await visit();await save(N1,a,FIRST);await save(N1,a,WEIGHT);assert.equal((await row(a)).bp_sys,null);
 // three versions: she opened on 1, a colleague changed the pressure in 2, she corrects the complaint → 3 keeps the new pressure and her correction
 a=await visit();await save(N1,a,FIRST);await save(N1,a,{...FIRST,bp_sys:140,base_revision:1});await save(N2,a,{...FIRST,chief_complaint:'صداع شديد',base_revision:1});r=await row(a);assert.deepEqual([r.bp_sys,r.chief_complaint,r.revision],[140,'صداع شديد',3]);
 await db.exec(rollback(M));assert.equal(await body(F),before,'rollback letter for letter');
 await db.close();console.log('PASS triage: a stale save keeps the colleague\'s readings and allergy; an up-to-date save still clears');
})().catch(e=>{console.error(e);process.exit(1);});
