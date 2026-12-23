// ci:fast
// 20261223170000 the 04:00 close: no count is ever invented, the money keeps a name, the next shift opens, and the late count follows the same blind rules.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,fin,key,id,owner,call,mig,open,collect,B,main,r1,r2,r3,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]),ensure=(k=key())=>call('clinic_finance_shift_ensure',[k]);
 const cash=async s=>Number((await one('select clinic_finance.shift_cash($1) c',[s])).c),shift=async s=>one('select status,counted,end_counted,denominations,ended_at,closed_at,note from clinic_finance.shifts where id=$1',[s]);
 const allCash=async()=>Number((await one("select coalesce(sum(l.debit-l.credit),0) b from clinic_finance.lines l where clinic_finance.is_cash_account(l.account) or l.account='1119'")).b);
 const entries=async()=>Number((await one('select count(*) n from clinic_finance.entries')).n),cases=async s=>(await owner('select difference d from clinic_finance.cash_cases where shift_id=$1',[s])).map(r=>Number(r.d));
 const yesterday=async(...s)=>owner("update clinic_finance.shifts set opened_at=now()-interval '26 hours' where id=any($1)",[s]);
 // the job has no signed-in person: exactly as cron calls it
 const run=async()=>{await db.exec("reset role;select set_config('test.admin','',false)");return (await db.query('select clinic_finance.simple_shift_auto_close_run() v')).rows[0].v;};
 {const T=fs.readFileSync('tests/simple-shifts-auto-close-live-rollback.sql','utf8');for(const n of ['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000'])
   assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);
  await db.exec(`reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table if not exists public.t_guard(v jsonb);
   create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select v from public.t_guard $$;revoke all on function clinic_reception.shift_guard_state() from public,anon,authenticated;`);
  await db.exec('alter table public.admins add column if not exists user_id uuid;update public.admins set user_id=id');const my=(await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);assert.equal(rows.length,10,JSON.stringify(rows));assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);}
 await db.exec('reset role');for(const n of ['20261223120000','20261223140000','20261223150000','20261223160000'])await db.exec(mig(n));
 const shape=async()=>{await db.exec('reset role');return JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal
   union all select 'c', table_name||'.'||column_name, '', '' from information_schema.columns where table_schema='clinic_finance' order by 1,2`)).rows);};
 const M=mig('20261223170000'),RB=fs.readFileSync('supabase/rollbacks/20261223170000_simple_shifts_auto_close.rollback.sql','utf8');
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const f of ['simple_shift_auto_close(uuid)','simple_shift_auto_close_run()','hand_in_late(jsonb,uuid)','clinic_finance_hand_in_before_late(text,jsonb,uuid)'])assert.equal((await db.query("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f])).rows[0].p,false,f);
 await db.exec("set session_replication_role=replica;update clinic_finance.registers set operation_mode='both' where treasury_kind='collection';set session_replication_role=origin");
 // the job file is prepared and refuses while the switch is OFF; it schedules only this function
 {const J=fs.readFileSync('supabase/ops/20261223_simple_shifts_auto_close_job.sql','utf8');await assert.rejects(()=>db.exec(J),/شغّل المفتاح/);await db.exec('rollback');assert.match(J,/'select clinic_finance\.simple_shift_auto_close_run\(\)'/);assert.doesNotMatch(M,/cron\.schedule\(/,'the migration never creates the job');}

 // OFF: nothing closes
 const a1=await open(4,r1);await collect(a1,300,4);await yesterday(a1);assert.deepEqual(await run(),{enabled:false});assert.equal((await shift(a1)).status,'open');
 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});

 // ON: with cash, empty, today's, the branch safe
 const b1=await open(5,r2);await yesterday(b1);const c1=await open(7,r3);await collect(c1,70,7);const br=await open(6,rs);await collect(br,20,6);await yesterday(br);
 const t0=await allCash(),n0=await entries();assert.deepEqual(await run(),{enabled:true,closed:2,kept_open:0});
 {const s=await shift(a1);assert.equal(s.status,'submitted');assert.equal(s.counted,null,'no count is invented');assert.equal(s.end_counted,null);assert.equal(s.denominations,null);assert.ok(s.ended_at&&s.closed_at);assert.match(s.note,/من غير عدّ/);}
 {const s=await shift(b1);assert.equal(s.status,'reviewed');assert.equal(s.counted,null,'an empty drawer is empty, not counted as 0');}
 assert.equal((await shift(c1)).status,'open',"today's shift stays");assert.equal((await shift(br)).status,'open','the branch safe is not a cashier shift');
 assert.equal(await entries(),n0,'no ledger entry');assert.equal(await cash(a1),300);assert.deepEqual(await cases(a1),[],'no difference before a count');
 assert.deepEqual((await owner('select shift_id s from clinic_finance.uncounted_closes')).map(r=>r.s),[a1]);assert.ok((await one('select auto_close_ran_at r from clinic_finance.simple_shift_settings')).r);
 assert.deepEqual(await run(),{enabled:true,closed:0,kept_open:0},'twice a night is harmless');
 // nobody can call it reviewed before the money is counted
 await as(3);await assert.rejects(()=>fin('review_shift',[a1,'تمام كده']),/من غير عدّ/);

 // the next shift opens by itself; its money is counted only after yesterday's
 await as(4);const a2=(await ensure()).shift_id;assert.notEqual(a2,a1);await collect(a2,40,4);
 await as(4);{const s=await hi('state');assert.equal(s.shift.id,a2);assert.equal(s.uncounted.length,1);assert.deepEqual(Object.keys(s.uncounted[0]).sort(),['due_at','id','opened_at','to_name']);assert.doesNotMatch(JSON.stringify(s.uncounted,(k,z)=>/(^|_)(id|at)$/.test(k)?undefined:z),/300/);}
 await assert.rejects(()=>hi('send',{shift_id:a2,amount:40}),/عدّ فلوسها الأول/);
 await as(5);await assert.rejects(()=>hi('send',{shift_id:a1,amount:300}),/مش ورديتك/);
 await as(4);assert.deepEqual(await hi('send',{shift_id:a1,amount:290}),{status:'recount'});const k=key(),late=await hi('send',{shift_id:a1,amount:290},k);assert.equal(late.status,'sent');assert.doesNotMatch(JSON.stringify(late,(k,z)=>/(^|_)(id|at)$/.test(k)?undefined:z),/300|expected|difference/);
 assert.equal((await hi('send',{shift_id:a1,amount:290},k)).hand_in.id,late.hand_in.id,'replay');await assert.rejects(()=>hi('send',{shift_id:a1,amount:5}),/اتعدّت خلاص/);
 assert.equal(await cash(a1),10);assert.equal(await allCash(),t0+40);
 await as(4);await assert.rejects(()=>hi('receive',{id:late.hand_in.id,amount:290}),/مش ليك/);
 // a miscount can still be fixed before it is received
 await as(4);await hi('fix',{id:late.hand_in.id,amount:300});assert.equal(await cash(a1),0);await hi('fix',{id:late.hand_in.id,amount:290});assert.equal(await allCash(),t0+40);
 await as(6);await hi('receive',{id:late.hand_in.id,amount:290});assert.equal((await shift(a1)).status,'reviewed');assert.deepEqual(await cases(a1),[-10],'the difference is a case for somebody else');
 await as(4);assert.deepEqual((await hi('state')).uncounted,[]);assert.equal((await hi('send',{shift_id:a2,amount:40})).status,'sent');

 // a request waiting for approval does not hold the close and follows the cashier to the next shift
 const rq=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('expense',$1,5,'طلب اختبار','إيصال','{}',$2,$3) returning id",[c1,id(7),key()])).id;
 // the job did not run: the next payment closes yesterday's shift the same way, once, and opens today's
 const c2=c1;await yesterday(c2);await as(7);const e1=await ensure(),e2=await ensure();assert.equal(e1.opened,true);assert.equal(e2.shift_id,e1.shift_id);assert.equal((await shift(c2)).counted,null);assert.equal((await shift(c2)).status,'submitted');
 assert.equal((await one('select shift_id s from clinic_finance.requests where id=$1',[rq])).s,e1.shift_id,'moved');await owner("update clinic_finance.requests set status='rejected' where id=$1",[rq]);
 // late count says the drawer had nothing: a case for the whole amount, nothing is received
 await as(7);await hi('send',{shift_id:c2,amount:0});const z=await hi('send',{shift_id:c2,amount:0});assert.equal(z.hand_in.status,'nothing');assert.deepEqual(await cases(c2),[-70]);assert.equal((await shift(c2)).status,'submitted','waits for a reviewer');

 // a rule keeps a shift open: its reason is kept, the others still close, and a payment is still accepted on it
 const a3=await open(4,r1);await collect(a3,60,4);const b2=await open(5,r2);await collect(b2,30,5);await yesterday(a3,b2);const op=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('opening',$1,40,'رصيد أول','إيصال','{}',$2,$3) returning id",[a3,id(4),key()])).id;
 assert.deepEqual(await run(),{enabled:true,closed:1,kept_open:1});assert.equal((await shift(a3)).status,'open');assert.match((await one('select reason r from clinic_finance.auto_close_blocked where shift_id=$1',[a3])).r,/رصيد أول الوردية/);
 await as(4);assert.deepEqual(await ensure(),{enabled:true,shift_id:a3,opened:false});await owner("update clinic_finance.requests set status='rejected' where id=$1",[op]);
 assert.equal((await run()).closed,1);assert.equal(Number((await one('select count(*) n from clinic_finance.auto_close_blocked')).n),0);
 // a handover still waiting: closes, and the money is on its way by name; the job alone does it, with no signed-in person
 const b3=await open(5,r2);await collect(b3,50,5);const d=(await one("select id from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(7)])).id;await as(5);const hid=(await call('clinic_finance_peer_handover',['request',{from_shift:b3,to_shift:d,amount:20},key()])).id;
 await yesterday(b3);const t1=await allCash();assert.equal((await run()).closed,1);const pt=await one('select status,giver_id,to_admin,sent_amount a from clinic_finance.hand_in_parts where source_id=$1',[hid]);
 assert.deepEqual([pt.status,pt.giver_id,pt.to_admin,Number(pt.a)],['waiting',id(5),id(7),20]);assert.equal(await cash(b3),30);assert.equal(await allCash(),t1);
 // two uncounted nights: oldest first in the list
 await as(5);assert.deepEqual((await hi('state')).uncounted.map(u=>u.id).sort(),[b2,b3].sort());
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/من غير عدّ/);await db.exec('rollback');
 assert.equal(Number((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0);
 console.log('PASS simple shifts auto-close: OFF nothing; count stays empty; follow-up by name; next shift opens; late count blind and once; fallback at the next payment; blocked ones keep a reason; no ledger entry; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
