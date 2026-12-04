// ci:fast
// «مين نفّذ الخدمة؟» (owner 2026-12-02, 20261202110000) on the real reception server functions (PGlite):
// reception executes a NURSING service → must name the nurse (performer_required), a non-nurse is refused (performer_invalid),
// with the nurse → orders.performed_by = nurse, executed_by stays the receptionist; the nurse executing herself fills it alone;
// a non-nursing service needs nothing; «تعديل المنفّذ» = head nursing only, with a reason, in the audit; the picker lists nurses;
// privileges copied; rollback restores the old behaviour.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 const owner=async(sql,a)=>{await db.exec('reset role');if(!a){await db.exec(sql);return [];}return (await db.query(sql,a)).rows;};
 await owner(`create table if not exists admin_extra_roles(admin_id uuid, role text);
  create or replace function has_role_for(p_admin_id uuid, p_role text) returns boolean language sql stable as $$
    select exists(select 1 from admins where id=p_admin_id and role=p_role) or exists(select 1 from admin_extra_roles where admin_id=p_admin_id and role=p_role)$$;
  create or replace function clinic_reception.nurse_section(p uuid) returns text language sql stable as $$select 'general'$$;`);
 for(const [n,r] of [[4,'nursing'],[5,'head_nursing'],[6,'reception']])await owner('insert into admins values($1,$2,true)',[id(n),r]);
 await owner("insert into admin_extra_roles values($1,'doctor_assistant')",[id(6)]);  // a receptionist who is also a doctor assistant
 await as(1);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date()),yday=new Date(Date.parse(day)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:t});
 const err=async f=>{try{await f();}catch(e){return e;}throw Error('expected a refusal');};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const pat=s.patients[0].id;
 const nurseProv=(await cmd('provider',{name:'وحدة التمريض',department:'التمريض',branch:'حدائق الأهرام'})).id;
 const docProv=s.providers[0].id,docDept=s.providers[0].department;const erProv=(await cmd('provider',{name:'الطوارئ',department:'الطوارئ',branch:'حدائق الأهرام'})).id;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 for(const m of [3,4,5,6])await cmd('member',{admin_id:id(m),capabilities:['view','book','execute','collect']});
 for(const [code,name,dept,prov] of [['IV','تعليق محلول','التمريض',nurseProv],['CAN','تركيب كانيولا','التمريض',nurseProv],['INJ','حقنة عضل','التمريض',nurseProv],['DOC2','خدمة عيادة',docDept,docProv],['ERIV','تعليق محلول طوارئ','الطوارئ',erProv],['ERC','كشف طوارئ','الطوارئ',erProv]]){
  await cmd('service',{code,name,department:dept,price:100,minutes:10,bom:[]});
  const ag=(await cmd('agreement',{provider_id:prov,service_code:code,rate:10,from:yday,to:'2030-01-01',reference:'AG-'+code})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 await cmd('availability',{provider_id:nurseProv,starts_at:day+'T04:00:00Z',ends_at:day+'T21:00:00Z'});
 s=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const sv=c=>s.services.find(x=>x.code===c).id;
 const app=(await cmd('book',{patient_id:pat,provider_id:nurseProv,service_id:sv('IV'),starts_at:day+'T08:00Z'})).id;const visit=(await cmd('arrive',{id:app})).id;
 for(const c of ['CAN','INJ'])await cmd('order_add',{visit_id:visit,service_id:sv(c),provider_id:nurseProv,quantity:1});
 await cmd('order_add',{visit_id:visit,service_id:sv('DOC2'),provider_id:docProv,quantity:1});
 for(const c of ['ERIV','ERC'])await cmd('order_add',{visit_id:visit,service_id:sv(c),provider_id:erProv,quantity:1});
 // the migration
 await owner(fs.readFileSync('supabase/migrations/20261202110000_nurse_performer.sql','utf8'));
 const ord=async c=>(await owner("select o.* from clinic_reception.orders o join clinic_reception.services v on v.id=o.service_id where o.visit_id=$1 and v.code=$2",[visit,c]))[0];
 const ex=(o,extra={})=>({id:o.id,additional_confirmed:'false',minutes:'10',...extra});
 // 1) reception, nursing service, no performer → performer_required; nothing executed
 await as(3);let e=await err(async()=>cmd('execute',ex(await ord('IV'))));assert.equal(e.hint,'performer_required');assert.match(e.message,/اختار مين نفّذ الخدمة/);
 assert.equal((await ord('IV')).status,'ordered','refusal executes nothing');
 // 2) a non-nurse as performer → performer_invalid
 await as(3);e=await err(async()=>cmd('execute',ex(await ord('IV'),{performer_id:id(1)})));assert.equal(e.hint,'performer_invalid');
 // 3) with the nurse → performed_by = nurse, executed_by = the receptionist
 await as(3);await cmd('execute',ex(await ord('IV'),{performer_id:id(4)}));let o=await ord('IV');
 assert.equal(o.status,'completed');assert.equal(o.performed_by,id(4));assert.equal(o.executed_by,id(3),'executed_by kept');assert.equal(o.performed_set_by,id(3));
 // 4) the nurse executes herself → filled with her alone
 await as(4);await cmd('execute',ex(await ord('CAN')));o=await ord('CAN');assert.equal(o.performed_by,id(4));assert.equal(o.executed_by,id(4));
 // 5) a receptionist who is ALSO a doctor assistant executing herself → herself
 await as(6);await cmd('execute',ex(await ord('INJ')));assert.equal((await ord('INJ')).performed_by,id(6));
 // 6) non-nursing service by reception → no performer needed, stays empty
 await as(3);await cmd('execute',ex(await ord('DOC2')));o=await ord('DOC2');assert.equal(o.status,'completed');assert.equal(o.performed_by,null);
 // 6b) «الطوارئ»: «تعليق محلول» is nursing (seeded by name), «كشف طوارئ» is not
 const flag=async c=>(await owner("select nursing from clinic_reception.services where code=$1",[c]))[0].nursing;
 assert.equal(await flag('IV'),true);assert.equal(await flag('ERIV'),true,'emergency drip = nursing');assert.equal(await flag('ERC'),false,'emergency consult ≠ nursing');assert.equal(await flag('DOC2'),false);
 await as(3);e=await err(async()=>cmd('execute',ex(await ord('ERIV'))));assert.equal(e.hint,'performer_required');
 await as(3);await cmd('execute',ex(await ord('ERC')));assert.equal((await ord('ERC')).status,'completed','emergency consult needs no nurse');
 // new services after the migration follow the same rule; head nursing can switch a service
 await as(1);const nn=(await cmd('service',{code:'CAN3',name:'تركيب كانيولا أطفال',department:'الطوارئ',price:80,minutes:10,bom:[]})).id;assert.equal(await flag('CAN3'),true,'new emergency cannula = nursing');
 await cmd('service',{code:'CATH',name:'تركيب قسطرة بولية بواسطة الطبيب',department:'الطوارئ',price:300,minutes:15,bom:[]});await cmd('service',{code:'SUT',name:'خياطة جرح (صغير)',department:'الطوارئ',price:300,minutes:15,bom:[]});
 assert.equal(await flag('CATH'),false,'«بواسطة الطبيب» = not nursing');assert.equal(await flag('SUT'),false,'«خياطة» = not nursing');
 await as(3);e=await err(async()=>rpc('clinic_reception_set_service_nursing',{p_workspace:ws,p_service:nn,p_nursing:false}));assert.equal(e.code,'42501');
 await as(5);await rpc('clinic_reception_set_service_nursing',{p_workspace:ws,p_service:nn,p_nursing:false});assert.equal(await flag('CAN3'),false,'head nursing switched it');
 // 7) «تعديل المنفّذ»: reception refused, head nursing with a reason → changed + audit
 await as(3);e=await err(async()=>rpc('clinic_reception_set_performer',{p_workspace:ws,p_order:(await ord('IV')).id,p_performer:id(5),p_reason:'غلط'}));assert.equal(e.code,'42501');
 await as(5);e=await err(async()=>rpc('clinic_reception_set_performer',{p_workspace:ws,p_order:(await ord('IV')).id,p_performer:id(5),p_reason:''}));assert.match(e.message,/اكتب سبب/);
 await as(5);await rpc('clinic_reception_set_performer',{p_workspace:ws,p_order:(await ord('IV')).id,p_performer:id(5),p_reason:'هي اللي ركبت المحلول'});
 assert.equal((await ord('IV')).performed_by,id(5));
 const au=await owner("select actor_id::text a, detail from clinic_reception.audit where action='performer_change'",[]);assert.equal(au.length,1);assert.equal(au[0].a,id(5));assert.equal(au[0].detail.from,id(4));assert.equal(au[0].detail.to,id(5));
 // 8) picker: nurses only
 await as(3);const list=await rpc('clinic_reception_performers',{p_workspace:ws});const ids=list.map(x=>x.id).sort();assert.deepEqual(ids,[id(4),id(5),id(6)].sort());
 // 9) privileges: the inner function is not callable directly
 const pr=(await owner("select has_function_privilege('authenticated','public.clinic_reception_command(uuid,text,jsonb,uuid)','execute') a, has_function_privilege('authenticated','clinic_reception.command_before_performer(uuid,text,jsonb,uuid)','execute') b",[]))[0];
 assert.equal(pr.a,true);assert.equal(pr.b,false);
 // 10) rollback: back to the old command, column gone
 await owner(fs.readFileSync('supabase/rollbacks/20261202110000_nurse_performer.rollback.sql','utf8'));
 const col=await owner("select 1 from information_schema.columns where table_schema='clinic_reception' and table_name='orders' and column_name='performed_by'",[]);assert.equal(col.length,0);
 assert.equal((await owner("select to_regprocedure('clinic_reception.command_before_performer(uuid,text,jsonb,uuid)') x",[]))[0].x,null);
 console.log('PASS nurse performer sql: nursing service needs the nurse (required/invalid), performed_by set + executed_by kept, nurse/doctor-assistant self-fill, non-nursing free, emergency drip flagged / consult not, new-service default + head-nursing switch, head-nursing change with reason + audit, picker = nurses, privileges, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
