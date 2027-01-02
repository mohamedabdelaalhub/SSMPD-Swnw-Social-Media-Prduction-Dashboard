// ci:fast
// 20270103810000 «التسجيل عند إنهاء الزيارة» made ready (PGlite, the real reception migrations):
//  * the live dry-run carries exactly the migration body and the rollback body; the migration leaves the switch off; the block, the transaction and the closed helpers;
//  * the command patches of the migration, taken from the file itself, on the real December body: «تنفيذ الكل» is kept as one «تنفيذ» per service and the finish posts both;
//    the switch turned off while a service waits: it is not recorded again and the finish still posts it; a cancelled record leaves a trace.
// The other patches (screens, supplies, laser, doctor) run on a copy of the server's functions with tests/post-at-finish-live-rollback.sql.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const rd=f=>fs.readFileSync(f,'utf8'),M=rd('supabase/migrations/20270103810000_post_at_finish_ready.sql'),RB=rd('supabase/rollbacks/20270103810000_post_at_finish_ready.rollback.sql'),L=rd('tests/post-at-finish-live-rollback.sql');
const cut=(s,a,b)=>s.slice(s.indexOf(a)+a.length,s.indexOf(b,s.indexOf(a))).trim();
assert.equal(cut(L,'-- >>> body >>>\n','-- <<< body <<<'),cut(M,'-- >>> body >>>\n','-- <<< body <<<'),'live dry-run body == migration body');
assert.equal(cut(L,'-- >>> rollback >>>\n','-- <<< rollback <<<'),cut(RB,'-- >>> rollback >>>\n','-- <<< rollback <<<'),'live dry-run rollback == rollback body');
assert.equal((M.match(/^begin;$/gm)||[]).length,1);assert.equal((M.match(/^commit;$/gm)||[]).length,1);
assert(/^begin;$/m.test(L)&&/\nrollback;\s*$/.test(L)&&!/^commit;/m.test(L),'the dry-run ends in ROLLBACK');
assert(!/create (or replace )?function clinic_reception\.post_at_finish_on\(/.test(M),'the migration never touches the switch');
const pins=[...M.matchAll(/\('([a-z_.]+\([a-z,]*\))', '[0-9a-f]{32}'\)/g)].map(x=>x[1]);
const patches=[...M.matchAll(/\('([a-z_.]+\([a-z,]*\))', (\d), \$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$\)/g)].map(x=>({sig:x[1],n:+x[2],a:x[3],b:x[4]}));
assert.equal(pins.length,10);assert.equal(patches.length,19);assert.deepEqual([...new Set(patches.map(p=>p.sig))].sort(),[...pins].sort(),'every patched function is pinned');
(async()=>{const {db,as,call,key,id}=await boot();await db.exec('reset role');
 const has=async sig=>(await db.query('select to_regprocedure($1) r',[sig])).rows[0].r!==null;
 if(!(await has('clinic_reception.today()')))await db.exec("create function clinic_reception.today() returns date language sql stable as $b$select (now() at time zone 'Africa/Cairo')::date$b$");
 if(!(await has('clinic_reception.provider_serves_code(uuid,text,text,date)')))await db.exec("create function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$");
 if(!(await has('clinic_reception.scope_refusal(uuid,text,text,text)')))await db.exec("create function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");
 if(!(await has('clinic_reception.business_day(timestamptz)')))await db.exec("create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $b$select ((p_at at time zone 'Africa/Cairo') - time '04:00')::date$b$");
 await db.exec(rd('supabase/migrations/20261127270000_execute_all.sql')).catch(async e=>{await db.exec('rollback');if(!/من قبل|already exists/.test(e.message))throw e;});
 await db.exec("do $$ begin if to_regclass('clinic_reception.device_uses') is not null then alter table clinic_reception.device_uses add column if not exists no_meter boolean not null default false; end if; end $$");
 await db.exec(rd('supabase/migrations/20261214200000_open_visit_service_change.sql'));await db.exec(rd('supabase/migrations/20261214210000_post_at_finish.sql'));
 await db.exec('alter table clinic_reception.order_done add column device_id uuid, add column meter_after numeric');
 const at={'clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)':'public.clinic_reception_command(uuid,text,jsonb,uuid)','clinic_reception.order_done_follow()':'clinic_reception.order_done_follow()'};
 let used=0;for(const p of patches){if(!at[p.sig])continue;const d=(await db.query('select pg_get_functiondef($1::regprocedure) d',[at[p.sig]])).rows[0].d;
  assert.equal(d.split(p.a).length-1,p.n,'anchor: '+p.a.slice(0,60));await db.exec(d.split(p.a).join(p.b));used++;}
 assert.equal(used,6);
 let cur=1;const asU=async n=>{cur=n;await as(n);},own=async(q,p)=>{await db.exec('reset role');const r=await db.query(q,p);await as(cur);return r.rows;};
 const sw=on=>own(`create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $$ select ${on} $$`);
 await asU(1);const w=await call('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),snapF=()=>call('clinic_reception_snapshot',[w,today,today]);
 let snap=await snapF();const pat=snap.patients[0].id,doc=snap.providers[0];
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
 for(const [code,name,price] of [['PFA','كشف',300],['PFB','جلسة تجربة',250]])await cmd('service',{code,name,department:doc.department,price,minutes:15,bom:[]});
 snap=await snapF();const A=snap.services.find(x=>x.code==='PFA').id,B=snap.services.find(x=>x.code==='PFB').id;
 for(const code of ['PFA','PFB']){const ag=(await cmd('agreement',{provider_id:doc.id,service_code:code,rate:0,from:today,to:'2035-01-01',reference:'PF-'+code})).id;await asU(2);await cmd('agreement_review',{id:ag,approve:true});await asU(1);}
 await cmd('availability',{provider_id:doc.id,starts_at:today+'T05:00Z',ends_at:today+'T20:00Z'});
 let hour=5;const visit=async()=>{await asU(1);const a=(await cmd('book',{patient_id:pat,provider_id:doc.id,service_id:A,starts_at:today+'T'+String(++hour).padStart(2,'0')+':00Z'})).id,v=(await cmd('arrive',{id:a})).id;await asU(3);
  const b=(await cmd('order_add',{visit_id:v,service_id:B,provider_id:doc.id,confirm_duplicate:true})).id,o=(await snapF()).orders.find(x=>x.visit_id===v&&x.service_id===A).id;return {v,o,b};};
 const inv=async v=>(await own('select count(*)::int n, coalesce(sum(amount),0)::float s from clinic_reception.invoices where visit_id=$1',[v]))[0];
 const many=x=>({visit_id:x.v,provider_id:doc.id,orders:[{id:x.o,materials:[]},{id:x.b,materials:[]}]});
 // «تنفيذ الكل»
 await sw(true);const V=await visit();assert.equal((await cmd('execute_many',many(V))).deferred,true);assert.equal((await inv(V.v)).n,0);
 const kept=await own('select action,payload from clinic_reception.order_done where visit_id=$1',[V.v]);assert.equal(kept.length,2);assert(kept.every(k=>k.action==='execute'&&!k.payload.orders&&k.payload.id),'one «تنفيذ» each');
 assert.equal((await cmd('visit_close',{id:V.v})).posted_at_finish,2);assert.deepEqual(await inv(V.v),{n:2,s:550});
 // a cancelled record leaves a trace
 const T=await visit();await cmd('execute',{id:T.b,provider_id:doc.id,materials:[]});await cmd('order_cancel',{id:T.b,reason:'مش محتاجها'});
 assert.equal((await own("select count(*)::int n from clinic_reception.audit where entity_id=$1 and action='execute_deferred_dropped' and detail->>'why'='cancelled'",[T.b]))[0].n,1);
 // the switch goes off while a service waits
 const O=await visit();await cmd('execute',{id:O.o,provider_id:doc.id,materials:[]});await sw(false);
 await assert.rejects(()=>cmd('execute',{id:O.o,provider_id:doc.id,materials:[]}),/اتسجّل تنفيذها خلاص/);await assert.rejects(()=>cmd('execute_many',many(O)),/اتسجّل تنفيذها خلاص/);
 await cmd('execute',{id:O.b,provider_id:doc.id,materials:[]});assert.equal((await inv(O.v)).n,1,'another service posts at once');
 await cmd('visit_close',{id:O.v});assert.deepEqual(await inv(O.v),{n:2,s:550});
 // nothing waits: exactly as before
 const P=await visit();await cmd('execute_many',many(P));assert.equal((await inv(P.v)).n,2);await cmd('visit_close',{id:P.v});assert.deepEqual(await inv(P.v),{n:2,s:550});
 console.log('PASS «التسجيل عند إنهاء الزيارة» ready: «تنفيذ الكل» posts at the finish, switching off loses nothing, a dropped record leaves a trace; dry-run == migration + rollback');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
