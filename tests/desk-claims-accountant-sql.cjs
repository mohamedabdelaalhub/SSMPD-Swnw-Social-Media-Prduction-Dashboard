// ci:fast
// 20261226040000: an accountant works on the claims that came from the desk. The whole run of tests/desk-claims-entity-dues-sql.cjs (real migrations), with this file's
// body and way back put in where an accountant first looks at the list. Invented data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'desk-claims-entity-dues-sql.cjs'),'utf8'),at='// ---- 10) «نفّذ» never stops';assert.equal(src.split(at).length,2,'marker moved');
const add=String.raw`
// ---- accountant
{const N4='20261226040000_desk_claims_accountant',MA=rf('supabase/migrations/'+N4+'.sql'),MB=rf('supabase/rollbacks/'+N4+'.rollback.sql'),LA=rf('tests/desk-claims-accountant-live-rollback.sql');
 assert.equal(mid(LA,'accountant'),mid(MA,'body'),'live dry-run body == migration body');assert.equal(mid(LA,'accountant back'),mid(MB,'rollback'),'live dry-run rollback == rollback file');
 const fns=()=>q("select p.oid::regprocedure::text f,md5(pg_get_functiondef(p.oid)) h,p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_finance','public') and p.prokind='f' order by 1").then(JSON.stringify);
 const P1=await covered(svcA,kA),P2=await covered(svcA,kA),P3=await covered(svcA,kA),k1=await fin(P1.i),k2=await fin(P2.i),k3=await fin(P3.i);
 await db.exec('reset role');await q("update clinic_finance.insurance_claims set created_by=$1 where id=any($2::uuid[])",[id(1),[k1.id,k2.id,k3.id]]);// somebody else pressed «نفّذ»
 const was=(await one('select role from public.admins where id=$1',[id(4)])).role;await q("update public.admins set role='accountant' where id=$1",[id(4)]);await q("insert into public.admin_module_permissions(admin_id,module_key,can_view,can_create) values($1,'accounting',true,true) on conflict do nothing",[id(4)]);
 const fmB=await (await as(1),call('entity_claim_batch_command',['create',{entity_id:feId,reference:'CLM-FM',from:F,to:T,claim_ids:[k3.id]},key()]));
 const collect=(c,n)=>as(4).then(()=>call('entity_claim_collect',[c.id,n,'bank','TR-A'+n,null,key()])),batch=(c,ref)=>as(4).then(()=>call('entity_claim_batch_command',['create',{entity_id:feId,reference:ref,from:F,to:T,claim_ids:[c.id]},key()])),ask=c=>as(4).then(()=>call('entity_claim_adjust',['request',{claim_id:c.id,kind:'contractual',amount:40,reference:'ADJ-A',reason:'خطاب استقطاع تجربة'},key()]));
 // before: the three refusals and the hidden batch
 const no=async()=>{await rejects(()=>collect(k1,100),/المطالبة غير متاحة/);await rejects(()=>batch(k1,'CLM-A'),/فاتورة غير متاحة للمطالبة/);await rejects(()=>ask(k1),/المطالبة خارج نطاقك/);assert(!(await ws(4,feId)).batches.some(x=>x.id===fmB));};
 await no();await db.exec('reset role');const f0=await fns();await db.exec(MA);await rejects(()=>db.exec(MA),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 for(const f of ['desk_claim_team(uuid)','desk_batch_team(uuid)'])assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f])).p,false);
 await db.exec(MB);assert.equal(await fns(),f0,'the way back: every function and right as it was');await no();await db.exec('reset role');await db.exec(MA);
 // now: collected once, off 1121
 let b=await b1121(),n=await entries();await collect(k1,100);assert.equal(await b1121(),b-100);assert.equal(await entries(),n+1);assert.equal((await fin(P1.i)).due,140);
 // a settlement: asked for, moved only by a second person with the review right
 const ad4=await ask(k1);assert.equal((await fin(P1.i)).due,140,'waiting');await as(4);await rejects(()=>call('entity_claim_adjust',['review',{id:ad4,approve:true,note:'مراجعة'},key()]),/صلاحية/);await as(3);await call('entity_claim_adjust',['review',{id:ad4,approve:true,note:'مراجعة'},key()]);assert.equal((await fin(P1.i)).due,100);
 // a batch: made and sent to review by the accountant, approved by somebody else
 const mine=await batch(k2,'CLM-A'),rev=async i=>{await db.exec('reset role');return (await one('select revision r from clinic_finance.entity_claim_batches where id=$1',[i])).r;},step=async(who,act,i)=>{const r=await rev(i);await as(who);return call('entity_claim_batch_command',[act,{id:i,revision:r,note:'مراجعة تجربة'},key()]);};
 await step(4,'submit_review',mine);await rejects(()=>step(4,'approve',mine),/صلاحية/);await step(3,'approve',mine);
 // the financial manager's batch of desk claims: seen, opened, collected on; its steps are refused
 assert((await ws(4,feId)).batches.some(x=>x.id===fmB));await as(4);assert.equal((await call('entity_claim_document',['batch',fmB])).reference,'CLM-FM');await collect(k3,40);for(const x of ['submit_review','cancel'])await rejects(()=>step(4,x,fmB),/خارج صلاحيتك/);
 // a claim on a finance invoice is as before; another branch sees nothing; without the create right nothing is done
 const other=(await one("select k.id from clinic_finance.insurance_claims k where k.desk_claim_id is null limit 1"));if(other){await rejects(()=>collect(other,1),/غير متاحة/);}
 await db.exec("reset role;select set_config('t.vis','{b0000000-0000-4000-8000-000000000002}',false)");await rejects(()=>collect(k1,1),/غير متاحة/);await db.exec("reset role;select set_config('t.vis','',false)");
 await q("update public.admin_module_permissions set can_create=false where admin_id=$1 and module_key='accounting'",[id(4)]);await rejects(()=>collect(k1,1),/صلاحية/);await db.exec('reset role');await q('update public.admins set role=$2 where id=$1',[id(4),was]);
 assert.equal((await q("select entry_id from clinic_finance.lines group by entry_id having sum(debit)<>sum(credit)")).length,0);await db.exec(MB);assert.equal(await fns(),f0);}
`;
const file=path.join(require('os').tmpdir(),'desk-claims-accountant-'+process.pid+'.cjs');fs.writeFileSync(file,src.replace(at,()=>add.replace(/`/g,'\\`').replace(/\$\{/g,'\\${')+at).split('__dirname').join(JSON.stringify(__dirname)));
try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
