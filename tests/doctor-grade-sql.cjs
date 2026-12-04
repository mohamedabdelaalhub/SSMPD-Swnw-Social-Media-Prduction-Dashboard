// ci:fast
// 20261129210000 «الدرجة العلمية للأطباء» (owner 2026-11-29): per reception doctor, syndicate tiers, who can set / read, audit, rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages']);
 const w=await rpc('clinic_reception_bootstrap');const snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:'2026-01-01',p_to:'2026-01-01'});
 const d1=snap.providers[0].id;await db.exec('reset role');
 const d2=(await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch) select workspace_id,'د. تجربة ثاني',department,branch from clinic_reception.providers where id=$1 returning id",[d1])).rows[0].id;
 await as(1);const nDoctors=snap.providers.length+1;
 await rpc('clinic_reception_command',{p_workspace:w,p_action:'member',p_payload:{admin_id:id(3),capabilities:['view','book','execute','collect']},p_token:randomUUID()});
 await db.exec('reset role');
 for(const [n,r] of [[4,'accountant'],[5,'nursing']])await db.query('insert into admins values($1,$2,true)',[id(n),r]);
 const M=fs.readFileSync('supabase/migrations/20261129210000_doctor_academic_grade.sql','utf8');await db.exec(M);await db.exec(M);// re-run safe
 const call=(n,a)=>db.query(`select public.${n}(${Object.keys(a).map((k,i)=>k+'=>$'+(i+1)).join(',')}) v`,Object.values(a)).then(r=>r.rows[0].v);
 // reception (view only): reads, cannot set
 await as(3);let g=await call('clinic_reception_doctor_grades',{p_workspace:w});
 assert.equal(g.can_edit,false);assert.equal(g.doctors.length,nDoctors);assert(g.doctors.every(x=>x.grade===null));
 await assert.rejects(()=>call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d1,p_grade:'consultant'}),/لمدير الاستقبال أو شؤون الموظفين أو الحسابات/);
 // super admin sets consultant; accountant (not a workspace member) sets assistant_professor; reception sees both
 await as(1);assert.equal((await call('clinic_reception_doctor_grades',{p_workspace:w})).can_edit,true);
 assert.equal((await call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d1,p_grade:'consultant'})).grade,'consultant');
 await assert.rejects(()=>call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d1,p_grade:'professor'}),/اختار الدرجة/);
 await assert.rejects(()=>call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:randomUUID(),p_grade:'specialist'}),/الطبيب مش موجود/);
 await as(4);assert.equal((await call('clinic_reception_doctor_grades',{p_workspace:w})).can_edit,true,'accountant can edit');
 await call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d2,p_grade:'assistant_professor'});
 await as(3);g=await call('clinic_reception_doctor_grades',{p_workspace:w});
 assert.equal(g.doctors.find(x=>x.provider_id===d1).grade,'consultant');assert.equal(g.doctors.find(x=>x.provider_id===d2).grade,'assistant_professor');
 // nursing, not a member and no editing role: refused
 await as(5);await assert.rejects(()=>call('clinic_reception_doctor_grades',{p_workspace:w}));
 await assert.rejects(()=>call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d1,p_grade:'specialist'}));
 // change + clear, audited
 await as(1);await call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d1,p_grade:'specialist'});await call('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:d2,p_grade:null});
 await db.exec('reset role');
 const a=(await db.query("select detail from clinic_reception.audit where action='doctor_grade' order by id")).rows.map(r=>r.detail);
 assert.deepEqual(JSON.parse(JSON.stringify(a)),[{old:null,new:'consultant'},{old:null,new:'assistant_professor'},{old:'consultant',new:'specialist'},{old:'assistant_professor',new:null}]);
 assert.equal((await db.query('select count(*)::int n from clinic_reception.doctor_grades')).rows[0].n,1);
 // no direct table access for app users
 await as(1);await assert.rejects(()=>db.query('select * from clinic_reception.doctor_grades'));await db.exec('reset role');
 // rollback
 await db.exec(fs.readFileSync('supabase/rollbacks/20261129210000_doctor_academic_grade.rollback.sql','utf8'));
 assert.equal((await db.query("select to_regclass('clinic_reception.doctor_grades') r")).rows[0].r,null);
 assert.equal((await db.query("select to_regprocedure('public.clinic_reception_set_doctor_grade(uuid,uuid,text)') r")).rows[0].r,null);
 console.log('PASS doctor grade: reception reads only, super admin / accountant set, invalid grade + unknown doctor refused, non-member refused, change/clear audited, no direct table access, re-run safe, rollback');
})().catch(e=>{console.error('FAIL',e);process.exit(1);});
