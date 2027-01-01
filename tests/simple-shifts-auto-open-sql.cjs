// ci:fast
// 20261223150000 the shift opens by itself with the first cash/card payment: one own drawer only, one shift for two tabs, OFF = today, desk lock lifted only while ON.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,key,id,owner,call,mig,collect,B,main,r1,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],ens=(k=key())=>call('clinic_finance_shift_ensure',[k]);
 await db.exec('reset role');
 // stand-in for the live guard (its own tests cover the rules): locked, as for a desk an hour late
 await db.exec(`create table t_guard(v jsonb);insert into t_guard values('{"locked":true,"reason":"need_open"}');
  create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select v from public.t_guard $$;
  revoke all on function clinic_reception.shift_guard_state() from public,anon,authenticated;`);
 // the live dry-run file itself, on this fixture (my_admin_id reads the login claim during it, as on live)
 {await db.exec("create table if not exists public.admin_extra_roles(admin_id uuid,role text);alter table admins add column if not exists user_id uuid;update admins set user_id=id");await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('live','live',$1)",[id(1)]);await db.exec('reset role');const my=(await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");
  const rows=(await db.exec(fs.readFileSync('tests/simple-shifts-auto-open-live-rollback.sql','utf8'))).flatMap(r=>r.rows||[]).filter(r=>r.result);assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,8);await db.exec(my);}
 await db.exec(mig('20261223120000'));const M=mig('20261223150000'),RB=fs.readFileSync('supabase/rollbacks/20261223150000_simple_shifts_auto_open.rollback.sql','utf8');
 {const T=fs.readFileSync('tests/simple-shifts-auto-open-live-rollback.sql','utf8');for(const n of ['20261223120000','20261223150000'])
  assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);}
 const shape=async()=>JSON.stringify((await db.query("select p.oid::regprocedure::text n,md5(prosrc) h,provolatile v,prosecdef d,coalesce(proacl::text,'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','clinic_reception','public') order by 1")).rows);
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const [r,f,w] of [['anon','public.clinic_finance_shift_ensure(uuid)',false],['authenticated','public.clinic_finance_shift_ensure(uuid)',true],['authenticated','clinic_reception.shift_guard_state()',false],['authenticated','clinic_reception.shift_guard_state_before_simple()',false]])
  assert.equal((await db.query("select has_function_privilege($1,$2,'execute') p",[r,f])).rows[0].p,w,r+' '+f);
 const n=async()=>Number((await one('select count(*) n from clinic_finance.shifts')).n),guard=async()=>(await one('select clinic_reception.shift_guard_state() g')).g;

 // OFF: nothing opens, the lock is today's
 await as(4);assert.deepEqual(await ens(),{enabled:false});assert.equal(await n(),0);assert.deepEqual(await guard(),{locked:true,reason:'need_open'});
 await as(1);await call('clinic_finance_hand_in',['settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true},key()]);
 // ON: opens on the person's own drawer, once
 assert.equal((await guard()).locked,false);
 await owner("update t_guard set v='{\"locked\":false,\"reason\":\"open\"}'");assert.deepEqual(await guard(),{locked:false,reason:'open'},'an unlocked answer is untouched');
 const ledger=async()=>Number((await one('select count(*) n from clinic_finance.entries')).n),e0=await ledger();
 await as(4);const k=key(),a=await ens(k);assert.equal(a.opened,true);assert.equal((await one('select register_id r from clinic_finance.shifts where id=$1',[a.shift_id])).r,r1.id);
 await as(4);assert.deepEqual(await ens(k),{enabled:true,shift_id:a.shift_id,opened:false},'same token');assert.equal((await ens()).shift_id,a.shift_id,'second tab gets the same shift');assert.equal(await n(),1);
 assert.equal(await ledger(),e0,'no ledger row');
 // a payment refused after the shift opened leaves an empty open shift, and it still hands in with 0
 await as(4);const h=await call('clinic_finance_hand_in',['send',{shift_id:a.shift_id,amount:0},key()]);assert.equal(h.status,'sent');
 await as(4);await assert.rejects(()=>ens(k),/جرّب تاني/,'an old token never returns a closed shift');
 await as(4);const b=await ens();assert.equal(b.opened,true);assert.notEqual(b.shift_id,a.shift_id,'the next payment opens the next shift');
 await collect(b.shift_id,120,4);assert.equal(Number((await one('select clinic_finance.shift_cash($1) c',[b.shift_id])).c),120);
 // no drawer / two drawers / a pay-only drawer / an inactive account: refused with who fixes it; nothing opens or gets assigned
 await owner("insert into admins(id,name,role) values($1,'Rec Four','reception')",[id(8)]);const c0=await n(),regs=async()=>JSON.stringify(await owner('select id,assigned_to from clinic_finance.registers order by id'));const g0=await regs();
 await as(8);await assert.rejects(()=>ens(),/كلّم الحسابات يجهّزلك درج/);
 await as(6);await assert.rejects(()=>ens(),/كلّم الحسابات/,'the branch safe is not a drawer');
 assert.equal(await n(),c0);assert.equal(await regs(),g0);
 await db.exec('reset role');await db.exec("set session_replication_role=replica");
 await owner('update clinic_finance.registers set assigned_to=$1 where id in ($2,$3)',[id(8),x.r2.id,x.r3.id]);await db.exec("set session_replication_role=origin");
 await as(8);await assert.rejects(()=>ens(),/أكتر من درج باسمك/);assert.equal(await n(),c0);
 await db.exec("reset role;set session_replication_role=replica");await owner("update clinic_finance.registers set operation_mode='pay' where id=$1",[x.r3.id]);await db.exec("set session_replication_role=origin");
 await as(8);const d=await ens();assert.equal((await one('select register_id r from clinic_finance.shifts where id=$1',[d.shift_id])).r,x.r2.id,'a pay-only drawer is not counted');
 console.log('PASS simple shifts auto-open: OFF unchanged; one shift per person; no drawer / two drawers refused; empty shift hands in; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
