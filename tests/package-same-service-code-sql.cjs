// ci:fast
// 20261205470000 «خصم الباكج القديم» — PGlite, the real reception + package functions, as a RECEPTION member (admin 3).
// منى's case: a package sold on «جلسة علاج طبيعي» v1 (400 a session); the price changes → v2 (500, same code, new id); a session
// added today is on v2.
//  - before: order_use_package refuses «الجلسة دي لخدمة تانية»;
//  - after:  the same code is the same service → the order is linked, its price becomes the session value (patient pays 0), the
//            session is used once; the list carries 'code'; a DIFFERENT service is still refused; the pulse wrapper is patched;
//  - rollback restores the three definitions exactly (the refusal comes back).
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261205470000_package_same_service_code.sql',RB='supabase/rollbacks/20261205470000_package_same_service_code.rollback.sql';
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls']);
 const w=await rpc('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const ago=n=>new Date(Date.parse(date)-n*86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t}),snap=()=>rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:date});
 const q=async(sql,a,who=3)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(who);return r;};
 let s=await snap();const patient=s.patients[0].id,provider=s.providers[0].id,dept=s.providers[0].department;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 const v1=(await cmd('service',{code:'0001166',name:'جلسة علاج طبيعي',department:dept,price:400,minutes:30,bom:[]})).id;
 const other=(await cmd('service',{code:'LZA',name:'جلسة ليزر الإبط',department:dept,price:200,minutes:15,bom:[]})).id;
 for(const code of ['0001166','LZA']){const ag=(await cmd('agreement',{provider_id:provider,service_code:code,rate:20,deduct_material_cost:false,from:ago(1),to:'2030-01-01',reference:'AG-'+code})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 await cmd('availability',{provider_id:provider,starts_at:date+'T04:00:00Z',ends_at:date+'T21:00:00Z'});
 await db.exec('reset role');await db.exec(`create schema if not exists clinic_finance;create table if not exists clinic_finance.accounts(code text primary key,name text not null,kind text not null);
   insert into clinic_finance.accounts values('2151','مقدمات باكجات','liability') on conflict do nothing;create or replace function clinic_finance.lock_day() returns void language sql as $$select$$;`);
 await db.exec("insert into admins values('61000000-0000-4000-8000-000000000009','financial_manager',true)");
 await db.exec(fs.readFileSync('supabase/migrations/20261123110000_legacy_prepaid_package.sql','utf8'));
 {/* the pulse table that 20261125130000 needs */
  const pulseDep=fs.readdirSync('supabase/migrations').find(n=>/^20261114173000_/.test(n));
  if(pulseDep){try{await db.exec(fs.readFileSync('supabase/migrations/'+pulseDep,'utf8'));}catch(e){await db.exec('rollback').catch(()=>{});}}
  if(!(await db.query("select to_regclass('clinic_reception.laser_pulse_services') t")).rows[0].t)await db.exec("create table clinic_reception.laser_pulse_services(service_code text primary key)");
 }
 await db.exec(fs.readFileSync('supabase/migrations/20261125130000_package_partial_pulse.sql','utf8'));
 // the package: 3 sessions of v1 (400 each), approved by the financial manager
 await as(3);const r=await cmd('legacy_package_request',{patient_id:patient,name:'باكج علاج طبيعي 3 جلسات (400 للجلسة)',paid_on:ago(8),total:'1200',receipt_ref:'إيصال 1',lines:[{service_id:v1,sessions:3,amount:'1200'}]});
 await as(9);await rpc('clinic_reception_legacy_package_review',{p_id:r.id,p_approve:true});
 // the price changes: v2 = same code, new row, active; v1 inactive (what a price change does)
 const v2=(await q("insert into clinic_reception.services(workspace_id,code,name,version,department,price,minutes,active) select workspace_id,code,name,version+1,department,500,minutes,false from clinic_reception.services where id=$1 returning id",[v1],1))[0].id;
 await q("update clinic_reception.services set active=false where id=$1",[v1],1);await q("update clinic_reception.services set active=true where id=$1",[v2],1);
 // today's session on v2
 await as(3);const a1=(await cmd('book',{patient_id:patient,provider_id:provider,service_id:v2,starts_at:date+'T10:00:00Z'})).id;const visit=(await cmd('arrive',{id:a1})).id;
 const order=(await q('select id from clinic_reception.orders where visit_id=$1',[visit]))[0].id;
 let lp=await rpc('clinic_reception_legacy_packages',{p_workspace:w,p_patient:patient});const ent=lp.sessions[0];
 assert.equal(ent.service_id,v1,'the package keeps v1');
 await assert.rejects(()=>cmd('order_use_package',{order_id:order,entitlement_id:ent.entitlement_id}),/الجلسة دي لخدمة تانية/,'before: refused');
 // apply
 await db.exec('reset role');await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await as(3);lp=await rpc('clinic_reception_legacy_packages',{p_workspace:w,p_patient:patient});assert.equal(lp.sessions[0].code,'0001166','the list carries the code');
 // a different service is still refused
 const a2=(await cmd('book',{patient_id:patient,provider_id:provider,service_id:other,starts_at:date+'T12:00:00Z',same_day_ok:true})).id;const v_o=(await cmd('arrive',{id:a2})).id;
 const ord2=(await q('select id from clinic_reception.orders where visit_id=$1',[v_o]))[0].id;
 await assert.rejects(()=>cmd('order_use_package',{order_id:ord2,entitlement_id:ent.entitlement_id}),/الجلسة دي لخدمة تانية/,'another service: still refused');
 // the same code → linked, priced at the session value, patient pays 0, used once
 const res=await cmd('order_use_package',{order_id:order,entitlement_id:ent.entitlement_id});
 assert.equal(res.patient_pays,0);assert.equal(+res.value,400);
 const o=(await q('select entitlement_id,price,service_id from clinic_reception.orders where id=$1',[order]))[0];
 assert.equal(o.entitlement_id,ent.entitlement_id);assert.equal(+o.price,400,'priced at the session value');assert.equal(o.service_id,v2);
 await assert.rejects(()=>cmd('order_use_package',{order_id:order,entitlement_id:ent.entitlement_id}),/متخصومة من باكج بالفعل/);
 lp=await rpc('clinic_reception_legacy_packages',{p_workspace:w,p_patient:patient});assert.equal(lp.sessions[0].left,2,'one session taken');
 // the pulse wrapper carries the same-code step
 const pw=(await q("select pg_get_functiondef('clinic_reception.order_use_package(uuid,jsonb,uuid)'::regprocedure) d"))[0].d;assert.match(pw,/same_service_code\(o\.service_id, en\.service_id\)/);
 // the live test carries the migration body
 const LIVE=fs.readFileSync('tests/package-same-service-code-live-rollback.sql','utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(LIVE.trim(),/rollback;$/);
 // rollback restores the three definitions
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query("select to_regprocedure('clinic_reception.same_service_code(uuid,uuid)') f")).rows[0].f,null);
 const base=(await db.query("select pg_get_functiondef('clinic_reception.order_use_package_before_pulse(uuid,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 assert.ok(base.includes('if en.service_id <> o.service_id then raise exception'),'refusal back');
 console.log('PASS package same service code: old-price package (v1) vs today\'s v2 → refused before, linked after (price = session value, patient pays 0, once); another service still refused; list carries code; pulse wrapper patched; rollback restores.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
