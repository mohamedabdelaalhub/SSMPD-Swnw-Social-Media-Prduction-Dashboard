// ci:fast
// 20261223234000 (owner 2026-12-23, the hand-over screen showed 0 with cash in the drawer): a shift that handed over more than its book left the drawer's book short,
// and the next shift's cash was eaten by it. After a close that left the drawer empty, the limit is what came in since.
const fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await require('./helpers/simple-shifts.cjs')(),{db,as,key,id,owner,call,mig,open,collect,r1,r2,r3}=x;
try{
 await db.exec('reset role');await db.exec(mig('20261124190000'));await db.exec(mig('20261208920000'));
 const M=mig('20261223234000'),RB=fs.readFileSync('supabase/rollbacks/20261223234000_cash_limit_handed_over_surplus.rollback.sql','utf8'),T=fs.readFileSync('tests/cash-limit-surplus-live-rollback.sql','utf8');
 const one=async(q,a=[])=>(await owner(q,a))[0],lim=async s=>Number((await one('select clinic_finance.cash_limit($1) v',[s])).v),cash=async s=>Number((await one('select clinic_finance.shift_cash($1) v',[s])).v);
 const ph=(a,p)=>call('clinic_finance_peer_handover',[a,p,key()]),end=async(who,s,to,toWho,counts)=>{await as(who);const h=await ph('request',{from_shift:s,to_shift:to,end_shift:true,counts});await as(toWho);await ph('accept',{id:h.id,counted:Number(h.amount)});return h;};
 const def=async()=>{await db.exec('reset role');return (await db.query("select pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure) d, (select proacl::text from pg_proc where oid='clinic_finance.cash_limit(uuid)'::regprocedure) a")).rows[0];};
 // the live dry-run file: same body, every line PASS here first, nothing left behind
 assert.equal(T.split('-- >>> body 20261223234000 >>>\n')[1].split('\n-- <<< body 20261223234000 <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);
 const d0=await def();
 {await db.exec('update public.admins set user_id=id where user_id is null');await db.exec("create table if not exists public.admin_branches(admin_id uuid, branch_id uuid, primary key(admin_id, branch_id))");if(!await x.has('clinic_finance.hand_in_drawer(uuid)'))await db.exec(mig('20261223120000'));
  const who="create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id::text=current_setting('request.jwt.claim.sub',true) and active $$;";
  const rows=(await db.exec(T.replace('\nbegin;\n',()=>'\nbegin;\n'+who+'\n'))).flatMap(r=>r.rows||[]).filter(r=>r.result);assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,10,JSON.stringify(rows));}
 // exact round trip
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.deepEqual(await def(),d0,'exact rollback');assert.equal(await x.has('clinic_finance.cash_limit_before_surplus(uuid)'),null);

 // dina's drawer hands over 450 against 300: surplus 150, waiting. The next shift collects 150
 const a=await open(4,r1),b=await open(5,r2);await collect(a,300,4);await end(4,a,b,5,{'200':2,'50':1});
 assert.equal(Number((await one('select difference d from clinic_finance.cash_cases where shift_id=$1',[a])).d),150);assert.notEqual((await one('select closed_at c from clinic_finance.shifts where id=$1',[a])).c,null);
 const a2=await open(4,r1);await collect(a2,150,4);assert.equal(await cash(a2),150);assert.equal(await lim(a2),0,'the bug: 0 with 150 in the drawer');
 await as(4);await assert.rejects(()=>ph('request',{from_shift:a2,to_shift:b,amount:100}),/أكبر/);
 // a drawer that was closed with a shortage, one that keeps cash after an old-style close, and one with no close yet
 const c=await open(7,r3);await collect(c,200,7);const before={b:await lim(b),c:await lim(c)};
 await db.exec('reset role');const L=async()=>JSON.stringify(await owner('select count(*) n,sum(debit) d,sum(credit) c from clinic_finance.lines')),l0=await L(),k0=JSON.stringify(await owner('select * from clinic_finance.cash_cases order by id'));
 await db.exec(M);
 assert.equal(await lim(a2),150);assert.deepEqual({b:await lim(b),c:await lim(c)},before,'nobody else moves');assert.equal(await L(),l0);assert.equal(JSON.stringify(await owner('select * from clinic_finance.cash_cases order by id')),k0,'the case still waits');
 for(const r of ['anon','authenticated'])assert.equal((await db.query("select has_function_privilege($1,'clinic_finance.cash_limit_before_surplus(uuid)','execute') p",[r])).rows[0].p,false);
 await as(4);assert.equal(Number((await ph('options',{})).shift.cash),150);
 await as(4);await assert.rejects(()=>ph('request',{from_shift:a2,to_shift:b,amount:151}),/أكبر/,'never above the drawer');
 await as(4);const h=await ph('request',{from_shift:a2,to_shift:b,amount:100});assert.equal(h.status,'pending');await as(4);await assert.rejects(()=>ph('request',{from_shift:a2,to_shift:b,amount:60}),/أكبر/,'what is on its way stays reserved');
 await as(5);await ph('accept',{id:h.id,counted:100});assert.equal(await lim(a2),50,'follows the cash');
 // the surplus is booked later as income on the closed shift: nothing jumps
 const kid=(await one('select id from clinic_finance.cash_cases where shift_id=$1',[a])).id;await owner("update clinic_finance.cash_cases set status='decided',responsibility='unknown',decision='monitor' where id=$1",[kid]);
 await as(1);await call('clinic_finance_case_settle',['request',{id:kid,kind:'surplus_income',note:'زيادة متراجعة'},key()]);await as(3);assert.equal((await call('clinic_finance_case_settle',['review',{id:kid,approve:true,note:'معتمد'},key()])).settle_status,'approved');
 assert.equal(await lim(a2),50,'settling the case changes nothing');
 // a shortage: 200 in the book, 180 handed over. The missing 20 is not in the drawer and never becomes payable
 await end(7,c,b,5,{'100':1,'50':1,'20':1,'10':1});const c2=await open(7,r3);assert.equal(await lim(c2),0);await collect(c2,40,7);assert.equal(await lim(c2),40);
 // a close that leaves cash behind (the main treasury): the smaller of the two, exactly as before
 const mainShift=async()=>(await one("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,is_main) values($1,$2,$3,0,true) returning id",[x.main.id,id(3),key()])).id,old=async s=>Number((await one('select clinic_finance.cash_limit_before_surplus($1) v',[s])).v);
 await as(3);const m1=await mainShift();await collect(m1,100,3);await owner("update clinic_finance.shifts set status='submitted',closed_at=now(),counted=90,close_event_no=(select max(event_no) from clinic_finance.entries) where id=$1",[m1]);
 const m2=await mainShift();assert.equal(await lim(m2),90);assert.equal(await old(m2),90);await collect(m2,30,3);assert.equal(await lim(m2),120);assert.equal(await old(m2),120);
 console.log('PASS cash limit after a handed-over surplus: the next shift may hand over and pay exactly its own cash; other drawers, shortages and closes with cash left unchanged; no entry or case touched; live file 10/10; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
