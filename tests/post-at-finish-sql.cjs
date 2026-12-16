// ci:fast
// 20261214210000 «التسجيل عند إنهاء الزيارة» (option Y) on the real reception migrations (PGlite) + 20261214200000:
//  * switch OFF (as shipped): «تنفيذ» posts at once exactly as before (invoice, completed);
//  * switch ON, open visit: «تنفيذ» runs the real execute in a savepoint and rolls it back — a guard failure still
//    refuses at «تنفيذ»; on success NO invoice, the order stays 'ordered', the call is kept (who / when); a second «تنفيذ» is refused;
//    the same token answers again; «دكتور تاني» follows into the kept call; «غيّر الخدمة» / cancel drop it;
//  * «إنهاء الزيارة» posts every kept call through the real execute (invoice + completed), puts back who did it and when, closes the
//    visit, and a failing line rolls the whole finish back with «الخدمة «…»: …»;
//  * snapshot lists orders_done; double apply refused; rollback refused while a kept call waits, exact once none.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const PR1=fs.readFileSync('supabase/migrations/20261214200000_open_visit_service_change.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261214210000_post_at_finish.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261214210000_post_at_finish.rollback.sql','utf8');
{const L=fs.readFileSync('tests/post-at-finish-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
(async()=>{const {db,as,call,key,id}=await boot();
 await db.exec('reset role');
 const has=async sig=>(await db.query('select to_regprocedure($1) r',[sig])).rows[0].r!==null;
 if(!(await has('clinic_reception.today()')))await db.exec("create function clinic_reception.today() returns date language sql stable as $b$select (now() at time zone 'Africa/Cairo')::date$b$");
 if(!(await has('clinic_reception.provider_serves_code(uuid,text,text,date)')))await db.exec("create function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$");
 if(!(await has('clinic_reception.scope_refusal(uuid,text,text,text)')))await db.exec("create function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");
 if(!(await has('clinic_reception.business_day(timestamptz)')))await db.exec("create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $b$select ((p_at at time zone 'Africa/Cairo') - time '04:00')::date$b$");
 await db.exec(PR1);
 // Finance 4's «يوم الشغل» stamp (20261214240000, merged before this PR): reads clinic_finance.posting_day
 const BD=fs.readFileSync('supabase/migrations/20261214240000_business_date.sql','utf8');
 {// the same stand-ins Finance 4's tests/business-date-sql.cjs uses for what the live database already has
  const T=fs.readFileSync('tests/business-date-sql.cjs','utf8'),i=T.indexOf('await db.exec(`',T.indexOf('stand-ins'))+'await db.exec(`'.length,j=T.indexOf('`);',i);
  const SONO='00000000-0000-4000-8000-00000000b0b0';let stand=T.slice(i,j).replace(/\$\{SONO\}/g,SONO);
  if(await has('clinic_reception.business_day(timestamptz)'))stand=stand.replace(/create function clinic_reception\.business_day[^;]*\$b\$;/,'');
  await db.exec(stand);await db.exec(BD);}
 const bdOn=true;
 const cmdBefore=(await db.query("select pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 const snapBefore=(await db.query("select pg_get_functiondef('public.clinic_reception_snapshot(uuid,date,date)'::regprocedure) d")).rows[0].d;
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 let cur=1;const owner=async(sql,p)=>{await db.exec('reset role');const r=await db.query(sql,p);await as(cur);return r.rows;};const asU=async n=>{cur=n;await as(n);};
 const sw=on=>owner(`create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $$ select ${on} $$`);
 await asU(1);const w=await call('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),snapF=()=>call('clinic_reception_snapshot',[w,today,today]);
 let snap=await snapF();const pat=snap.patients[0].id,P1={id:snap.providers[0].id,department:snap.providers[0].department};
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
 await cmd('service',{code:'CNS',name:'كشف',department:P1.department,price:300,minutes:15,bom:[]});await cmd('service',{code:'SW2',name:'جلسة تجربة',department:P1.department,price:250,minutes:15,bom:[]});
 snap=await snapF();const svc={id:snap.services.find(x=>x.code==='CNS').id,code:'CNS'},S2=snap.services.find(x=>x.code==='SW2').id;
 const P2=(await owner("insert into clinic_reception.providers(workspace_id,name,department,branch,active) values($1,'دكتور تاني',$2,(select branch from clinic_reception.providers where id=$3),true) returning id",[w,P1.department,P1.id]))[0].id;
 for(const [pro,code] of [[P1.id,'CNS'],[P2,'CNS'],[P1.id,'SW2'],[P2,'SW2']]){const ag=(await cmd('agreement',{provider_id:pro,service_code:code,rate:0,from:today,to:'2030-01-01',reference:'PAF-'+code+pro.slice(0,4)})).id;await asU(2);await cmd('agreement_review',{id:ag,approve:true});await asU(1);}
 await cmd('availability',{provider_id:P1.id,starts_at:today+'T05:00Z',ends_at:today+'T20:00Z'});
 let hour=5;const visitWith=async()=>{await asU(1);const a=(await cmd('book',{patient_id:pat,provider_id:P1.id,service_id:svc.id,starts_at:today+'T'+String(++hour).padStart(2,'0')+':00Z'})).id;const v=(await cmd('arrive',{id:a})).id;const o=(await snapF()).orders.find(x=>x.visit_id===v).id;await asU(3);return {v,o};};
 const inv=async o=>(await owner('select count(*)::int n from clinic_reception.invoices where order_id=$1',[o]))[0].n;
 const st=async o=>(await owner('select status,executed_by,provider_id,completed_at from clinic_reception.orders where id=$1',[o]))[0];
 // switch OFF: unchanged
 const A=await visitWith();await cmd('execute',{id:A.o,provider_id:P1.id,materials:[]});assert.equal((await st(A.o)).status,'completed');assert.equal(await inv(A.o),1,'OFF: posts at once');
 // switch ON
 await sw(true);
 const B=await visitWith();
 await assert.rejects(()=>cmd('execute',{id:B.o,provider_id:'00000000-0000-4000-8000-000000000999',materials:[]}),/الطبيب|حدد/,'a guard still refuses at «تنفيذ»');
 assert.equal((await owner('select count(*)::int n from clinic_reception.order_done where order_id=$1',[B.o]))[0].n,0);
 const tok=key();const r1=await cmd('execute',{id:B.o,provider_id:P1.id,materials:[]},tok);
 assert.equal(r1.deferred,true);assert.equal((await st(B.o)).status,'ordered','stays waiting');assert.equal(await inv(B.o),0,'nothing posted at «تنفيذ»');
 const kept=(await owner('select * from clinic_reception.order_done where order_id=$1',[B.o]))[0];assert.equal(kept.recorded_by,id(3));assert.equal(kept.provider_id,P1.id);
 assert.equal((await cmd('execute',{id:B.o,provider_id:P1.id,materials:[]},tok)).replayed,true,'same token answers again');
 await assert.rejects(()=>cmd('execute',{id:B.o,provider_id:P1.id,materials:[]}),/اتسجّل تنفيذها خلاص/,'second «تنفيذ» refused');
 snap=await snapF();assert.equal(snap.post_at_finish,true);assert(snap.orders_done.some(x=>x.order_id===B.o),'snapshot lists it');
 // «دكتور تاني» follows into the kept call
 await cmd('order_provider',{order_id:B.o,provider_id:P2});
 const k2=(await owner('select * from clinic_reception.order_done where order_id=$1',[B.o]))[0];assert.equal(k2.provider_id,P2);assert.equal(k2.payload.provider_id,P2);
 // second waiting service, kept, then swapped → the kept call is dropped
 const add=await cmd('order_add',{visit_id:B.v,service_id:S2,provider_id:P1.id,confirm_duplicate:true});
 await cmd('execute',{id:add.id,provider_id:P1.id,materials:[]});assert.equal((await owner('select count(*)::int n from clinic_reception.order_done where order_id=$1',[add.id]))[0].n,1);
 const swp=await cmd('order_swap',{order_id:add.id,service_id:svc.id,provider_id:P1.id});
 assert.equal((await owner('select count(*)::int n from clinic_reception.order_done where order_id=$1',[add.id]))[0].n,0,'swap drops the kept call');
 await cmd('order_cancel',{id:swp.order_id,reason:'مش محتاجها'});
 // rollback refused while a kept call waits
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/لسه ما اتقفلتش/);await db.exec('rollback');await asU(3);
 // «إنهاء»: a failing line rolls everything back
 await owner("update clinic_reception.order_done set payload=jsonb_set(payload,'{provider_id}','\"00000000-0000-4000-8000-000000000999\"') where order_id=$1",[B.o]);
 await assert.rejects(()=>cmd('visit_close',{id:B.v}),/الخدمة «.*»:/,'failing line named');
 assert.equal((await st(B.o)).status,'ordered');assert.equal(await inv(B.o),0);assert.equal((await owner('select status from clinic_reception.visits where id=$1',[B.v]))[0].status,'open','nothing kept');
 await owner("update clinic_reception.order_done set payload=jsonb_set(payload,'{provider_id}',to_jsonb($2::text)) where order_id=$1",[B.o,P2]);
 // «إنهاء» as another user (admin 1): posts, puts back who / when, closes
 await asU(2);const fin=await cmd('visit_close',{id:B.v});await asU(3);
 assert.equal(fin.posted_at_finish,1);const s=await st(B.o);assert.equal(s.status,'completed');assert.equal(await inv(B.o),1,'posted at «إنهاء»');
 assert.equal(s.executed_by,id(3),'who did it kept');assert.equal(new Date(s.completed_at).toISOString(),new Date(kept.recorded_at).toISOString(),'when kept');assert.equal(s.provider_id,P2);
 assert.equal((await owner('select status from clinic_reception.visits where id=$1',[B.v]))[0].status,'completed');
 assert((await owner('select replayed_at from clinic_reception.order_done where order_id=$1',[B.o]))[0].replayed_at,'marked posted');
 // owner: revenue sits on the visit's WORK day — clinic_finance.posting_day is set around the replay only, cleared before the holds
 {await db.exec('reset role');await db.exec(`create table public.pd_seen(what text, day text);grant all on public.pd_seen to authenticated;
   create function public.pd_inv() returns trigger language plpgsql as $f$ begin insert into public.pd_seen values ('invoice', current_setting('clinic_finance.posting_day', true)); return null; end $f$;
   create trigger pd_inv after insert on clinic_reception.invoices for each row execute function public.pd_inv();
   create function clinic_reception.pre_service_holds_convert(w uuid,v uuid,a uuid) returns jsonb language plpgsql as $f$ begin insert into public.pd_seen values ('convert', coalesce(current_setting('clinic_finance.posting_day', true), '')); return '{}'::jsonb; end $f$;`);await asU(3);
  const D=await visitWith();await cmd('execute',{id:D.o,provider_id:P1.id,materials:[]});
  await owner("update clinic_reception.visits set opened_at=now()-interval '2 days' where id=$1",[D.v]);
  await asU(2);await cmd('visit_close',{id:D.v});await asU(3);
  const want=(await owner("select clinic_reception.business_day(opened_at)::text d from clinic_reception.visits where id=$1",[D.v]))[0].d;
  const seen=await owner('select what, day from public.pd_seen');
  assert(seen.some(x=>x.what==='invoice'&&x.day===want),'replayed postings see the visit work day '+want+': '+JSON.stringify(seen));
  assert(!seen.some(x=>x.what==='convert'),'a trial / training workspace never reaches the holds conversion (cash): '+JSON.stringify(seen));
  if(bdOn){const j=await owner("select distinct business_date::text d from clinic_reception.journal where source_id=$1 or dimensions->>'order_id'=$1::text",[D.o]);
   assert(j.length>=1&&j.every(x=>x.d===want),'replayed journal stamped with the visit work day '+want+': '+JSON.stringify(j));}
  await db.exec('reset role');await db.exec('drop trigger pd_inv on clinic_reception.invoices;drop function public.pd_inv();drop function clinic_reception.pre_service_holds_convert(uuid,uuid,uuid);');await asU(3);}
 // the holds conversion runs in its own sub-block: a failing convert never undoes a good finish
 {await db.exec('reset role');await db.exec("create function clinic_reception.pre_service_holds_convert(w uuid,v uuid,a uuid) returns jsonb language plpgsql as $f$ begin raise exception 'درج مقفول'; end $f$");await asU(3);
  const C=await visitWith();await cmd('execute',{id:C.o,provider_id:P1.id,materials:[]});
  await owner("insert into clinic_reception.settings(id) values(true) on conflict do nothing");const live0=(await owner("select live_enabled, cutover_at from clinic_reception.settings where id"))[0];
  await owner("update clinic_reception.settings set live_enabled=true, cutover_at=coalesce(cutover_at, now()) where id");
  await owner("update clinic_reception.workspaces set mode='live' where id=$1",[w]);   // the conversion runs for LIVE workspaces only
  let f2;try{await asU(2);f2=await cmd('visit_close',{id:C.v});}finally{await owner("update clinic_reception.workspaces set mode='trial' where id=$1",[w]);await owner("update clinic_reception.settings set live_enabled=$1, cutover_at=$2 where id",[live0.live_enabled,live0.cutover_at]);await asU(3);}
  assert.match(f2.holds.error,/درج مقفول/,'convert error reported softly');assert.equal((await st(C.o)).status,'completed','finish kept');assert.equal(await inv(C.o),1);
  await db.exec('reset role');await db.exec('drop function clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)');await asU(3);}
 // rollback exact now
 await db.exec('reset role');await db.exec(RB);
 assert.equal((await db.query("select pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d,cmdBefore,'command restored');
 assert.equal((await db.query("select pg_get_functiondef('public.clinic_reception_snapshot(uuid,date,date)'::regprocedure) d")).rows[0].d,snapBefore,'snapshot restored');
 assert.equal((await db.query("select to_regclass('clinic_reception.order_done') t")).rows[0].t,null);
 console.log('PASS «التسجيل عند إنهاء الزيارة» (switch OFF unchanged; ON: «تنفيذ» = real execute rolled back + kept, guards still refuse, nothing posted, second «تنفيذ» refused, doctor change follows, swap drops; «إنهاء» posts each kept call through the real execute, keeps who / when, a failing line rolls all back; rollback refused while pending, exact after)');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
