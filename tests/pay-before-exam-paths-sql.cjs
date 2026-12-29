// ci:fast
// 20261229700000 «السداد قبل الفحص»: the paths that perform a service, on the REAL chain of tests/supplies-performer-vitals-sql.cjs (live workspace, nursing screen, shift
// guard, supplies) + «تنفيذ الكل» (20261127270000) + «التسجيل عند إنهاء الزيارة» (20261214200000, 20261214210000):
//   the performer screen (nurse, doctor's assistant, head nurse), one service from reception, «تنفيذ الكل», the service kept until «إنهاء الزيارة» and its replay.
//   Each: OFF as today, ON a test unpaid is refused and nothing leaves the store, paid goes through, another department is not asked.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src0=fs.readFileSync(path.join(__dirname,'supplies-performer-vitals-sql.cjs'),'utf8'),MARK='// Hoda present → dental covered',TAIL="const src=bodyFn.toString()";
assert.equal(src0.split(MARK).length,2);assert.equal(src0.split(TAIL).length,2);
async function mineFn(){/* eslint-disable no-undef */
 const PF=require(process.env.PF_HELPER),RD=n=>PF.mig(n);
 await db.exec('reset role');const has=async s=>(await db.query('select to_regprocedure($1) r',[s])).rows[0].r!==null;
 await db.exec("create or replace function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$;create or replace function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");
 if(!(await has('clinic_reception.business_day(timestamptz)')))await db.exec("create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $b$select ((p_at at time zone 'Africa/Cairo') - time '04:00')::date$b$");
 await db.exec(RD('20261127270000'));await db.exec(RD('20261214200000'));await db.exec(RD('20261214210000'));await PF.stand(db);await q('update clinic_reception.workspaces set branch_id=$1 where id=$2',[PF.HOME,live]);
 await db.exec('reset role');await db.exec(PF.mig(PF.MIG));await as(1);
 const lab=(await cmd(live,'provider',{name:'المعمل',department:'التحاليل',branch:'حدائق الأهرام'})).id;await q("update clinic_reception.providers set doctor_key='DK-DENT' where id=$1",[lab]);
 const T={};for(const [c,p] of [['T1',100],['T2',60]]){T[c]=(await cmd(live,'service',{code:c,name:'تحليل '+c,department:'التحاليل',price:p,minutes:5,bom:[{item_id:GLV,quantity:1,included:true}]})).id;const a2=(await cmd(live,'agreement',{provider_id:lab,service_code:c,rate:0,from:date,to:'2030-01-01',reference:'PB-'+c})).id;await as(3);await cmd(live,'agreement_review',{id:a2,approve:true});await as(1);}
 await cmd(live,'availability',{provider_id:lab,starts_at:date+'T04:00Z',ends_at:date+'T21:00Z'});
 const day=(await q("select (now() at time zone 'Africa/Cairo')::date::text d"))[0].d;await q("update clinic_reception.consume_locations set section=section");
 const V=async(prov,svc,...more)=>{const x=await visit(prov,svc);x.os=[x.o];for(const s of more)x.os.push((await cmd(live,'order_add',{visit_id:x.v,service_id:s,provider_id:prov})).id);await q("update clinic_reception.visits set opened_at=now() where id=$1",[x.v]);return x;};
 const perf=async(n,o)=>{await as(n);try{return await call('clinic_reception_performer',[live,'execute',{order_id:o,no_materials:true,material_note:'تجربة'}]);}finally{await as(1);}};
 const refuse=(f,re)=>assert.rejects(f,re||/بانتظار السداد\. يُرجى تحصيل قيمتها في الاستقبال أولًا/);
 const st=async o=>(await q('select status s from clinic_reception.orders where id=$1',[o]))[0].s,moves=async()=>(await q('select count(*)::int n from public.inventory_movements'))[0].n;
 const sw=async s=>{await PF.at(db,(await q('select id from public.admins where role=$1 order by id',['super_admin']))[0].id,PF.HOME);await as(1);await call('clinic_reception_pay_first',['setting_save',{branch_id:PF.HOME,scope:s}]);};
 const pay=async(x,amt)=>q("insert into clinic_reception.pre_service_holds(workspace_id,patient_id,visit_id,amount) select $1,patient_id,id,$3 from clinic_reception.visits where id=$2",[live,x.v,amt]);
 const NM={materials:[],material_note:'تجربة'};
 // the performer path does not ask for a cash shift; the desk commands below run as the super admin
 // ---------- OFF
 {const x=await V(lab,T.T1,T.T2);await perf(55,x.os[0]);await cmd(live,'execute',{id:x.os[1],...NM});assert.deepEqual([await st(x.os[0]),await st(x.os[1])],['completed','completed']);}
 await sw('tests');
 // ---------- the performer screen, every role that may use it there
 for(const [who,label] of [[55,'head nurse'],[54,"doctor's assistant"]]){const x=await V(lab,T.T1),m=await moves();await refuse(()=>perf(who,x.o));assert.equal(await st(x.o),'ordered',label);assert.equal(await moves(),m,'nothing left the store');
  assert.equal((await q("select 1 from clinic_reception.audit where action='performer_execute' and entity_id=$1",[x.o])).length,0);await pay(x,100);await perf(who,x.o);assert.equal(await st(x.o),'completed',label);}
 // another department is not asked in «lab and radiology»; in «all services» it is
 {const x=await V(dentist,dsvc);await perf(54,x.o);assert.equal(await st(x.o),'completed');}
 // ---------- reception: one service, then «تنفيذ الكل» all or nothing
 {const x=await V(lab,T.T1,T.T2),m=await moves();await refuse(()=>cmd(live,'execute',{id:x.os[0],location_id:NURSE}));assert.equal(await moves(),m);
  const many=()=>cmd(live,'execute_many',{visit_id:x.v,material_note:'تجربة',orders:x.os.map(id=>({id,materials:[]}))});
  await refuse(many,/تحليل T1: هذه الخدمة بانتظار السداد/);await pay(x,100);await refuse(many,/تحليل T2: هذه/);assert.deepEqual([await st(x.os[0]),await st(x.os[1])],['ordered','ordered'],'all or nothing');
  await pay(x,60);assert.equal((await many()).executed,2);}
 // ---------- «التسجيل عند إنهاء الزيارة» on: the check is at «تنفيذ», the replay at the end is not asked again
 await q('create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $f$ select true $f$');
 {const x=await V(lab,T.T1);await refuse(()=>cmd(live,'execute',{id:x.o,...NM}));assert.equal((await q('select 1 from clinic_reception.order_done where order_id=$1',[x.o])).length,0);
  await pay(x,100);const r=await cmd(live,'execute',{id:x.o,...NM});assert.equal(r.deferred,true);assert.equal(await st(x.o),'ordered');
  await q("update clinic_reception.pre_service_holds set status='returned',closed_at=now() where visit_id=$1",[x.v]).catch(()=>q("update clinic_reception.pre_service_holds set status='returned' where visit_id=$1",[x.v]));
  await cmd(live,'visit_close',{id:x.v,reason:''});assert.equal(await st(x.o),'completed','it was done: «إنهاء» is not stopped');}
 // a service kept before the switch, finished after it
 {await sw('off');const x=await V(lab,T.T1);await cmd(live,'execute',{id:x.o,...NM});await sw('tests');await cmd(live,'visit_close',{id:x.v,reason:''});assert.equal(await st(x.o),'completed');}
 await q('create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $f$ select false $f$');
 // ---------- «all services»: the dental chair waits too
 {await sw('all');const x=await V(dentist,dsvc);await refuse(()=>perf(54,x.o));await pay(x,300);await perf(54,x.o);assert.equal(await st(x.o),'completed');}
 // ---------- the practice space is not asked
 {await sw('tests');const w2=(await q("select id from clinic_reception.workspaces where mode<>'live' limit 1"))[0];if(w2){const o=(await q('select id from clinic_reception.orders where workspace_id=$1 limit 1',[w2.id]))[0];if(o)assert.match((await q('select clinic_reception.pay_first_state($1) s',[o.id]))[0].s,/off|done/);}}
 await db.close();console.log('PASS pay-before-exam paths: performer screen (head nurse, doctor’s assistant), reception «تنفيذ», «تنفيذ الكل», kept until «إنهاء الزيارة» and its replay, dental chair in «all services»');
}/* eslint-enable no-undef */
process.env.PF_HELPER=path.join(__dirname,'helpers','pay-first-db.cjs');
const m=mineFn.toString(),mine=m.slice(m.indexOf('{')+1,m.lastIndexOf('}'));
const out=src0.slice(0,src0.indexOf(MARK))+mine+'\n}\n'+src0.slice(src0.indexOf(TAIL)).replace(/supplies-performer-(run|outer)-/g,'pay-before-exam-paths-$1-');
const file=path.join(require('os').tmpdir(),'pay-before-exam-paths-src-'+process.pid+'.cjs');
fs.writeFileSync(file,'__dirname='+JSON.stringify(__dirname)+';\n'+out);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
