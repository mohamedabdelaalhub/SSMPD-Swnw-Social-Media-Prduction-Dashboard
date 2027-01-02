// ci:fast
// 20270104100000: a passed follow-up of a patient who came is «attended», not «no_show». Real refresh_overdue_followups, invented rows; and the portal's next follow-up is never a past date.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),{make,def,mig,rollback,id,N1}=require('./helpers/patient-safety-db.cjs'),M='followup_attended',F='public.refresh_overdue_followups()';
(async()=>{const {db,as,val,body}=await make(`create table public.patient_visits(id uuid primary key default gen_random_uuid(),patient_id uuid,visit_date date,doctor_name text,encounter_type text,follow_up_date date,follow_up_status text not null default 'pending',follow_up_status_at timestamptz);
 ${def('refresh_overdue_followups')}`);
 let n=200;const day=k=>"((now() at time zone 'Africa/Cairo')::date"+(k<0?k:'+'+k)+")";
 const pat=async(due,visits,status='pending')=>{const p=id(++n),v=await val(`insert into patient_visits(patient_id,visit_date,doctor_name,encounter_type,follow_up_date,follow_up_status) values($1,${day(-14)},'د. أ','checkup',${day(due)},$2) returning id`,[p,status]);for(const [d,doc,enc] of visits)await db.query(`insert into patient_visits(patient_id,visit_date,doctor_name,encounter_type,follow_up_status) values($1,${day(d)},$2,$3,'pending')`,[p,doc,enc]);return v;};
 const st=v=>val('select follow_up_status from patient_visits where id=$1',[v]);await as(N1);
 let v=await pat(-1,[[-1,'د. أ','checkup']]);await db.query('select '+F);assert.equal(await st(v),'no_show','the fault exists before the migration');
 const before=await body(F);await db.exec(mig(M));await assert.rejects(()=>db.exec(mig(M)),/تم تطبيق/);await db.exec('rollback');
 const cases=[['came that day, same doctor',-1,[[-1,'د. أ','checkup']],'pending','attended'],['came three days late',-5,[[-2,'د. أ ','checkup']],'rescheduled','attended'],['a follow-up visit with no doctor written',-1,[[-1,null,'follow_up']],'pending','attended'],
  ['came for another doctor: a person decides',-1,[[-1,'د. ب','checkup']],'pending','pending'],['did not come',-1,[],'pending','no_show'],['came early, written as a follow-up',-1,[[-4,'د. أ','follow_up']],'pending','attended'],['came early, a follow-up with no doctor written',-1,[[-4,null,'follow_up']],'rescheduled','attended'],
  ['an earlier visit to the same doctor, not written as a follow-up: a person decides',-1,[[-4,'د. أ','checkup']],'pending','pending'],['an earlier visit to another doctor',-1,[[-4,'د. ب','follow_up']],'pending','no_show'],['due today',0,[],'pending','pending'],['coming',3,[[-1,'د. أ','checkup']],'pending','pending'],
  ['already marked absent by a person',-1,[[-1,'د. أ','checkup']],'no_show','no_show'],['already marked attended',-1,[],'attended','attended']];
 const rows=[];for(const c of cases)rows.push(await pat(c[1],c[2],c[3]));
 assert.equal(await val('select '+F),7,'only the rows it decided are counted');for(let i=0;i<cases.length;i++)assert.equal(await st(rows[i]),cases[i][4],cases[i][0]);
 assert.equal(await val('select '+F),0,'a second run changes nothing');await as('');await assert.rejects(()=>db.query('select '+F),/staff only/);
 await db.exec(rollback(M));assert.equal(await body(F),before,'rollback letter for letter');await db.close();
 const src=f=>fs.readFileSync(path.join(__dirname,'..',f),'utf8'),portal=src('supabase/functions/patient-portal-medical-data/index.ts');
 assert.match(portal,/v\.follow_up_date && v\.follow_up_date >= today && v\.follow_up_status !== "attended"/);assert.match(portal,/today = new Date\(\)\.toLocaleDateString\("en-CA", \{ timeZone: "Africa\/Cairo" \}\)/);
 assert.match(src('assets/js/patients/render-patients.js'),/v\.follow_up_date && v\.follow_up_status !== 'attended' \? '<button class="btn ghost sm" data-followup-attended/,'an absence can be corrected to «تم الحضور»');
 console.log('PASS follow-ups: who came is attended, another doctor\'s visit is left to a person, who did not come is no_show');
})().catch(e=>{console.error(e);process.exit(1);});
