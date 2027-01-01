// ci:fast
// 20261223160000 a handover nobody confirmed yet does not block «سلّمت الفلوس»: it becomes money on its way (1119) by name, received blind later.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,fin,key,id,owner,call,mig,open,collect,treasury,B,main,r1,r2,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]),peer=(a,p,k=key())=>call('clinic_finance_peer_handover',[a,p,k]);
 const bal=async a=>Number((await one('select coalesce(sum(debit-credit),0) b from clinic_finance.lines where account=$1',[a])).b);
 const cash=async s=>Number((await one('select clinic_finance.shift_cash($1) c',[s])).c),part=async src=>one('select * from clinic_finance.hand_in_parts where source_id=$1',[src]);
 const allCash=async()=>Number((await one("select coalesce(sum(l.debit-l.credit),0) b from clinic_finance.lines l where clinic_finance.is_cash_account(l.account) or l.account='1119'")).b);
 {const f='tests/simple-shifts-handovers-live-rollback.sql';const T=fs.readFileSync(f,'utf8');for(const n of ['20261223120000','20261223140000','20261223160000'])
   assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);
  await db.exec('reset role;alter table public.admins add column if not exists user_id uuid;update public.admins set user_id=id');const my=(await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);assert.equal(rows.length,9,JSON.stringify(rows));await db.exec(my);assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);}
 await db.exec('reset role');await db.exec(mig('20261223120000'));await db.exec(mig('20261223140000'));
 const shape=async()=>{await db.exec('reset role');return JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal order by 1,2`)).rows);};
 const M=mig('20261223160000'),RB=fs.readFileSync('supabase/rollbacks/20261223160000_simple_shifts_handovers.rollback.sql','utf8');
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const r of ['anon','authenticated'])assert.equal((await db.query("select has_table_privilege($1,'clinic_finance.hand_in_parts','select') p",[r])).rows[0].p,false);
 {const l=(await db.query("select p.oid::regprocedure::text f from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname='clinic_finance' and (proname like 'hand_in_%' or proname in ('remainders_follow_shift','clinic_finance_hand_in_before_parts')) and has_function_privilege('authenticated',p.oid,'execute')")).rows;assert.deepEqual(l,[]);}
 await db.exec("set session_replication_role=replica;update clinic_finance.registers set operation_mode='both' where treasury_kind='collection';set session_replication_role=origin");
 const give=async(from,who,to,amount)=>{await as(who);return (await peer('request',{from_shift:from,to_shift:to,amount})).id;};

 // OFF: today's flow, unchanged — the pending handover still blocks the old close, and accepting it posts both legs
 const a0=await open(4,r1),b0=await open(5,r2);await collect(a0,100,4);const h0=await give(a0,4,b0,40);
 await as(4);await assert.rejects(()=>call('clinic_booking_shift',['close',{shift_id:a0,counts:{'50':2}},key()]),/معل|تسليم/);await as(5);await peer('accept',{id:h0,counted:40});assert.equal(await cash(a0),60);assert.equal(await cash(b0),40);
 assert.equal(Number((await one('select count(*) n from clinic_finance.hand_in_parts')).n),0);
 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});

 // ON: 60 in the drawer, 25 of them given to the colleague and not confirmed
 const t0=await allCash(),h1=await give(a0,4,b0,25);
 await as(4);{const s=await hi('state');assert.deepEqual(s.unconfirmed_out.map(o=>Number(o.amount)),[25]);assert.deepEqual(s.on_way,[]);}
 await as(5);{const s=await hi('state');assert.equal(s.unconfirmed_in.length,1);assert.doesNotMatch(JSON.stringify(s.unconfirmed_in,(k,z)=>/(^|_)(id|at)$/.test(k)?undefined:z),/25/,'the receiver never sees the amount');}
 // the wrong count first: recount, the shift stays open, and nothing is lost or doubled
 await as(4);assert.equal((await hi('send',{shift_id:a0,amount:60})).status,'recount');assert.equal(await cash(a0),35);assert.equal(await bal('1119'),25);assert.equal(await allCash(),t0);
 const sent=await hi('send',{shift_id:a0,amount:35});assert.equal(sent.status,'sent');assert.equal(await cash(a0),0);assert.equal(await bal('1119'),60);assert.equal(await allCash(),t0);
 assert.deepEqual((await owner('select status s from clinic_finance.shifts where id=$1',[a0])).map(r=>r.s),['submitted']);assert.equal(Number((await one('select count(*) n from clinic_finance.cash_cases where shift_id=$1',[a0])).n),0,'money on its way is not a shortage');
 assert.equal((await one('select status s from clinic_finance.peer_handovers where id=$1',[h1])).s,'cancelled');const p1=await part(h1);
 // the old buttons on the closed rows do nothing
 await as(5);assert.equal((await peer('accept',{id:h1,counted:25})).status,'cancelled');assert.equal(await bal('1119'),60);
 // who may receive: the named person only (before the deadline); never the giver
 await as(6);assert.equal((await hi('inbox')).incoming.some(i=>i.id===p1.id),false);await assert.rejects(()=>hi('receive',{id:p1.id,amount:25}),/مش ليك/);await as(4);await assert.rejects(()=>hi('receive',{id:p1.id,amount:25}),/مش ليك/);
 await as(5);{const i=(await hi('inbox')).incoming.find(i=>i.id===p1.id);assert.ok(i);assert.deepEqual(Object.keys(i).sort(),['due_at','from_name','id','late','sent_at'],'blind');}
 await assert.rejects(()=>hi('take_back',{id:p1.id}),/مش بتاعك/);await assert.rejects(()=>hi('receive',{id:p1.id,amount:'x'}),/المبلغ/);

 // the colleague closes too, before confirming: receives later without an open shift
 await as(5);assert.equal((await hi('send',{shift_id:b0,amount:40})).status,'sent');
 assert.deepEqual(Object.keys(await hi('receive',{id:p1.id,amount:20})).sort(),['id','status'],'nothing about a difference');
 const b1=(await one("select id from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(5)])).id;assert.equal(await cash(b1),20);
 await as(5);await hi('receive',{id:p1.id,amount:20});assert.equal(await cash(b1),20,'replay receives once');assert.equal(await allCash(),t0);
 // 5 did not arrive: still in 1119 by name, no case, nobody charged; then it lands on the giver's next shift and the count shows it
 {const p=await part(h1);assert.equal(Number(p.remainder),5);assert.equal(p.remainder_shift,null);}assert.equal(Number((await one('select count(*) n from clinic_finance.cash_cases')).n),0);
 await assert.rejects(async()=>{await db.exec('reset role');await db.exec(RB);},/اقفل المفتاح/);await db.exec('rollback');
 const a1=await open(4,r1);assert.equal(await cash(a1),5);assert.equal((await part(h1)).remainder_shift,a1);await as(4);assert.equal((await hi('state')).differs.length,1);
 // I close while a colleague's money waits for ME: their drawer lets it go at once, and I count it into my next shift
 const h2=await give(b1,5,a1,15);await as(4);assert.equal((await hi('send',{shift_id:a1,amount:5})).status,'sent');assert.equal(await cash(b1),5);
 const p3=await part(h2);assert.equal(p3.giver_id,id(5));await as(4);await hi('receive',{id:p3.id,amount:18});
 assert.equal(await cash(b1),2,'more arrived: the giver\'s open drawer gives the extra now');assert.equal((await part(h2)).remainder_shift,b1);assert.equal(await allCash(),t0);
 // taking it back: into the giver's own current drawer, once, and only while it waits
 const a2=(await one("select id from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(4)])).id,h3=await give(a2,4,b1,8);await as(4);await hi('send',{shift_id:a2,amount:10});
 const p4=await part(h3);await as(4);assert.equal((await hi('state')).on_way.length,1);assert.equal((await hi('take_back',{id:p4.id})).status,'returned');await hi('take_back',{id:p4.id});
 assert.equal(Number((await one("select clinic_finance.shift_cash(id) c from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(4)])).c),8);await as(5);await assert.rejects(()=>hi('receive',{id:p4.id,amount:8}),/خلص/);
 // «ما وصلنيش حاجة»: 0 posts nothing to the receiver, all of it goes back to the giver's book
 const a3=(await one("select id from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(4)])).id,h4=await give(a3,4,b1,8);await as(4);assert.equal((await hi('send',{shift_id:a3,amount:0})).hand_in.status,'nothing');
 await as(5);await hi('receive',{id:(await part(h4)).id,amount:0});assert.equal(await cash(b1),2);const a4=await open(4,r1);assert.equal(await cash(a4),8);
 // to the main safe: its holder receives it into the main shift
 await as(4);const m1=(await treasury('transfer_request',{from_shift:a4,to_register:main.id,amount:3,reference:'م-1',reason:'تسليم اختبار'})).id;await as(4);assert.equal((await hi('state')).unconfirmed_out.length,1);
 await hi('send',{shift_id:a4,amount:5});assert.equal((await one('select status s from clinic_finance.treasury_transfers where id=$1',[m1])).s,'rejected');const p2=await part(m1);assert.equal(p2.to_admin,id(3),'the holder of the main safe');
 await as(3);await hi('receive',{id:p2.id,amount:3});assert.equal(Number((await one("select clinic_finance.shift_cash(id) c from clinic_finance.shifts where cashier_id=$1 and is_main and status='open'",[id(3)])).c),3);
 const a6=await open(4,r1);await collect(a6,8,4);const t1=t0+8;
 // after the deadline the branch receiver may take a late one
 const h5=await give(a6,4,b1,8);await as(4);await hi('send',{shift_id:a6,amount:0});const p5=await part(h5);await owner("update clinic_finance.hand_in_parts set due_at=now()-interval '1 minute' where id=$1",[p5.id]);
 await as(6);assert.equal((await hi('inbox')).incoming.find(i=>i.id===p5.id).late,true);await hi('receive',{id:p5.id,amount:8});

 // everything adds up: same cash in total, every entry balances, and 1119 = the hand-ins still waiting + the items still waiting
 assert.equal(await allCash(),t1);assert.equal(Number((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0);
 assert.equal(await bal('1119'),Number((await one("select coalesce((select sum(sent_amount) from clinic_finance.hand_ins where status='waiting'),0)+coalesce((select sum(sent_amount) from clinic_finance.hand_in_parts where status='waiting'),0)+coalesce((select sum(remainder) from clinic_finance.hand_in_parts where remainder_shift is null),0) s")).s));
 // an old-style end of shift waiting for me still blocks, with its reason
 await as(1);await hi('settings_save',{enabled:false});const a5=await open(4,r1);await collect(a5,50,4);await as(4);await peer('request',{from_shift:a5,to_shift:b1,end_shift:true,counts:{'50':1}});await as(1);await hi('settings_save',{enabled:true});
 await as(5);await assert.rejects(()=>hi('send',{shift_id:b1,amount:2}),/أكّده الأول/);
 console.log('PASS simple shifts handovers: OFF unchanged; close with waiting handovers both ways; blind receipt with or without a shift; difference, nothing, extra, take back, late; totals equal; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
