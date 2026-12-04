// ci:fast
// «إنهاء الزيارة» on a nursing booking (reception live 2026-12-02, 20261202260000) on the real reception server functions (PGlite):
// the nurse chosen at booking (appointments.nurse_admin_id, card «ممرض/ة: …») becomes the performer when reception executes a NURSING
// service without naming one — no more «اختار مين نفّذ الخدمة (ممرض/ة)»; a named performer still wins; a booking without a nurse is
// still refused (performer_required); non-nursing untouched; nurse self-fill unchanged; audit row; privileges; rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 const owner=async(sql,a)=>{await db.exec('reset role');if(!a){await db.exec(sql);return [];}return (await db.query(sql,a)).rows;};
 await owner(`create table if not exists admin_extra_roles(admin_id uuid, role text);
  create or replace function has_role_for(p_admin_id uuid, p_role text) returns boolean language sql stable as $$
    select exists(select 1 from admins where id=p_admin_id and role=p_role) or exists(select 1 from admin_extra_roles where admin_id=p_admin_id and role=p_role)$$;
  create or replace function clinic_reception.nurse_section(p uuid) returns text language sql stable as $$select 'general'$$;
  alter table clinic_reception.appointments add column if not exists performer_mode text not null default 'doctor', add column if not exists nurse_admin_id uuid;`);
 for(const [n,r] of [[4,'nursing'],[5,'head_nursing']])await owner('insert into admins values($1,$2,true)',[id(n),r]);
 await as(1);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t});
 const err=async f=>{try{await f();}catch(e){return e;}throw Error('expected a refusal');};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const pat=s.patients[0].id;
 const nurseProv=(await cmd('provider',{name:'وحدة التمريض',department:'التمريض',branch:'حدائق الأهرام'})).id;const docProv=s.providers[0].id,docDept=s.providers[0].department;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 for(const m of [3,4,5])await cmd('member',{admin_id:id(m),capabilities:['view','book','execute','collect']});
 for(const [code,name,dept,prov] of [['INJ','حقنة عضل (شاملة المستلزمات)','التمريض',nurseProv],['IV','تعليق محلول','التمريض',nurseProv],['CAN','تركيب كانيولا','التمريض',nurseProv],['DOC2','خدمة عيادة',docDept,docProv]]){
  await cmd('service',{code,name,department:dept,price:100,minutes:10,bom:[]});
  const ag=(await cmd('agreement',{provider_id:prov,service_code:code,rate:10,from:yday,to:'2030-01-01',reference:'AG-'+code})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 await cmd('availability',{provider_id:nurseProv,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const sv=c=>s.services.find(x=>x.code===c).id;
 // visit A: booked with the nurse (card «ممرض/ة: …»); visit B: no nurse on the booking
 const appA=(await cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('INJ'),starts_at:day+'T08:00Z'})).id;
 const appB=(await cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('INJ'),starts_at:day+'T10:00Z'})).id;
 await owner("update clinic_reception.appointments set performer_mode='nurse_alone', nurse_admin_id=$1 where id=$2",[id(4),appA]);
 await as(1);const visA=(await cmd('arrive',{id:appA})).id,visB=(await cmd('arrive',{id:appB})).id;
 for(const c of ['IV','CAN'])await cmd('order_add',{visit_id:visA,service_id:sv(c),provider_id:nurseProv,quantity:1});
 await cmd('order_add',{visit_id:visA,service_id:sv('DOC2'),provider_id:docProv,quantity:1});
 // migrations
 await owner(fs.readFileSync('supabase/migrations/20261202110000_nurse_performer.sql','utf8'));
 const M=fs.readFileSync('supabase/migrations/20261202260000_booking_nurse_performer_default.sql','utf8');
 await owner(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const ord=async(v,c)=>(await owner("select o.* from clinic_reception.orders o join clinic_reception.services x on x.id=o.service_id where o.visit_id=$1 and x.code=$2",[v,c]))[0];
 const ex=(o,extra={})=>({id:o.id,additional_confirmed:'false',minutes:'10',...extra});
 // 1) reception «تنفيذ» the booked nursing service, NO performer → the booking nurse
 await as(3);await cmd('execute',ex(await ord(visA,'INJ')));let o=await ord(visA,'INJ');
 assert.equal(o.status,'completed','executed without asking');assert.equal(o.performed_by,id(4),'performer = the booking nurse');assert.equal(o.executed_by,id(3),'executed_by = reception');
 const au=await owner("select actor_id::text a, entity_id::text e, detail from clinic_reception.audit where action='performer_from_booking'",[]);
 assert.equal(au.length,1);assert.equal(au[0].a,id(3));assert.equal(au[0].e,o.id);assert.equal(au[0].detail.nurse,id(4));
 // 2) a named performer wins over the booking nurse
 await as(3);await cmd('execute',ex(await ord(visA,'IV'),{performer_id:id(5)}));assert.equal((await ord(visA,'IV')).performed_by,id(5),'named performer wins');
 // 3) no nurse on the booking → still performer_required (unchanged)
 await as(3);let e=await err(async()=>cmd('execute',ex(await ord(visB,'INJ'))));assert.equal(e.hint,'performer_required');assert.equal((await ord(visB,'INJ')).status,'ordered');
 // 4) non-nursing on the nurse booking → untouched (no performer)
 await as(3);await cmd('execute',ex(await ord(visA,'DOC2')));o=await ord(visA,'DOC2');assert.equal(o.status,'completed');assert.equal(o.performed_by,null,'non-nursing stays empty');
 // 5) a nurse executing herself still fills herself (head nursing on a booking of another nurse)
 await as(5);await cmd('execute',ex(await ord(visA,'CAN')));assert.equal((await ord(visA,'CAN')).performed_by,id(5),'caller nurse = herself, unchanged');
 // 6) a booking nurse who is no longer active → not used → performer_required; active again → used
 await owner("update clinic_reception.appointments set performer_mode='nurse_alone', nurse_admin_id=$1 where id=$2",[id(4),appB]);await owner("update admins set active=false where id=$1",[id(4)]);
 await as(3);e=await err(async()=>cmd('execute',ex(await ord(visB,'INJ'))));assert.equal(e.hint,'performer_required','inactive booking nurse is not used');
 await owner("update admins set active=true where id=$1",[id(4)]);
 await as(3);await cmd('execute',ex(await ord(visB,'INJ')));assert.equal((await ord(visB,'INJ')).performed_by,id(4),'booking nurse → used');
 // 7) privileges: the inner function is not callable directly; the wrapper is
 const pr=(await owner("select has_function_privilege('authenticated','public.clinic_reception_command(uuid,text,jsonb,uuid)','execute') a, has_function_privilege('authenticated','clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid)','execute') b, has_function_privilege('anon','public.clinic_reception_command(uuid,text,jsonb,uuid)','execute') c",[]))[0];
 assert.equal(pr.a,true);assert.equal(pr.b,false);assert.equal(pr.c,false);
 // 8) rollback → the previous command is back
 await owner(fs.readFileSync('supabase/rollbacks/20261202260000_booking_nurse_performer_default.rollback.sql','utf8'));
 assert.equal((await owner("select to_regprocedure('clinic_reception.command_before_booking_nurse(uuid,text,jsonb,uuid)') x",[]))[0].x,null);
 assert.equal((await owner("select to_regprocedure('clinic_reception.booking_nurse(uuid)') x",[]))[0].x,null);
 assert.equal((await owner("select has_function_privilege('authenticated','public.clinic_reception_command(uuid,text,jsonb,uuid)','execute') a",[]))[0].a,true);
 console.log('PASS booking nurse performer sql: booking nurse used when none named (+audit), named wins, no booking nurse → performer_required, non-nursing untouched, nurse self-fill unchanged, inactive nurse skipped, privileges, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
