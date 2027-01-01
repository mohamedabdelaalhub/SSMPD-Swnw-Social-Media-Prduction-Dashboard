// ci:fast
// 20261223140000 a pending request does not block «سلّمت الفلوس»: approve refuses while no shift is open, then works on the requester's next shift.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,fin,key,id,owner,call,mig,open,collect,B,main,r1,r2,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]);
 const bal=async a=>Number((await one('select coalesce(sum(debit-credit),0) b from clinic_finance.lines where account=$1',[a])).b);
 const cash=async s=>Number((await one('select clinic_finance.shift_cash($1) c',[s])).c);
 {const T=fs.readFileSync('tests/simple-shifts-pending-live-rollback.sql','utf8');for(const n of ['20261223120000','20261223140000'])
  assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);
  await db.exec('reset role');const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);assert.equal(rows.length,9,JSON.stringify(rows));assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);
  assert.equal((await db.query("select to_regclass('clinic_finance.hand_ins') r")).rows[0].r,null,'dry-run leaves nothing');}
 await db.exec('reset role');await db.exec(mig('20261223120000'));
 const shape=async()=>{await db.exec('reset role');return JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc) h, coalesce(proacl::text,'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal order by 1,2`)).rows);};
 const M=mig('20261223140000'),RB=fs.readFileSync('supabase/rollbacks/20261223140000_simple_shifts_pending.rollback.sql','utf8');
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const r of ['anon','authenticated']){assert.equal((await db.query("select has_table_privilege($1,'clinic_finance.moved_requests','select') p",[r])).rows[0].p,false);
  for(const f of ['check_shift(uuid,boolean)','requests_follow_shift()'])assert.equal((await db.query('select has_function_privilege($1,$2,$3) p',[r,'clinic_finance.'+f,'execute'])).rows[0].p,false,f);}

 // one pending row of every moved kind on a shift, as the real request functions leave them
 const pend=async(s,who)=>{const o={};
  o.requests=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('expense',$1,50,'طلب اختبار','إيصال','{}',$2,$3) returning id",[s,id(who),key()])).id;
  o.supplier_actions=(await one("insert into clinic_finance.supplier_actions(kind,amount,method,shift_id,reference,note,payload,created_by,token) values('supplier_payment',20,'cash',$1,'T-'||gen_random_uuid(),'اختبار','{}',$2,$3) returning id",[s,id(who),key()])).id;
  o.doctor_payouts=(await one("insert into clinic_finance.doctor_payouts(doctor_key,gross,withheld,method,shift_id,reference,period_from,period_to,payload,created_by,token) values('d1',10,0,'cash',$1,'T-'||gen_random_uuid(),current_date,current_date,'{}',$2,$3) returning id",[s,id(who),key()])).id;
  o.business_requests=(await one("insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token) values('advance','موظف اختبار','T-'||gen_random_uuid(),5,jsonb_build_object('shift_id',$1::text,'method','cash'),$2,$3) returning id",[s,id(who),key()])).id;
  return o;};
 const where=async(t,i)=>(await one(t==='business_requests'?"select payload->>'shift_id' s from clinic_finance.business_requests where id=$1":'select shift_id s from clinic_finance.'+t+' where id=$1',[i])).s;
 const review=(i,ok)=>fin('review_request',[i,ok,'مراجعة اختبار']);

 // on live a reception drawer pays only through named doors (desk doctor payout, shift expense …) that check «the request's own shift, still pending»;
 // «expense» stands in for them here, with the same check
 await db.exec('reset role');{const d=(await db.query("select pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) d")).rows[0].d,a="e.source<>'treasury_transfer_out'";assert.ok(d.split(a).length>=2);
  await db.exec(d.replace(a,()=>a+" and not exists(select 1 from clinic_finance.requests q where e.source='expense' and q.id=e.source_id and q.shift_id=e.shift_id and q.status='pending')"));}
 await db.exec("set session_replication_role=replica;update clinic_finance.registers set operation_mode='both' where treasury_kind='collection';set session_replication_role=origin");
 // OFF: nothing moves, and the old sentence stays
 const a0=await open(4,r1),q0=await pend(a0,4);await owner("update clinic_finance.shifts set status='submitted',closed_at=now(),counted=0 where id=$1",[a0]);
 await as(3);await assert.rejects(()=>review(q0.requests,true),/اختر وردية مفتوحة/);
 const a1=await open(4,r1);assert.equal(await where('requests',q0.requests),a0,'OFF: stays');assert.equal(Number((await one('select count(*) n from clinic_finance.moved_requests')).n),0);
 await owner("update clinic_finance.requests set status='rejected' where id=$1",[q0.requests]);for(const t of ['supplier_actions','doctor_payouts','business_requests'])await owner(`update clinic_finance.${t} set status='rejected' where id=$1`,[q0[t]]);

 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});
 // ON: closes with four pending requests; the count is not reduced by them
 await collect(a1,300,4);const q=await pend(a1,4),q2=await pend(a1,4);await as(4);const h=await hi('send',{shift_id:a1,amount:300});assert.equal(h.status,'sent');
 await as(6);await hi('receive',{id:h.hand_in.id,amount:300});assert.equal((await one('select count(*) n from clinic_finance.cash_cases where shift_id=$1',[a1])).n*1,0,'pending is not a shortage');
 // nobody can pay from the closed drawer, and nothing changes; rejecting works at once
 const led=async()=>Number((await one('select count(*) n from clinic_finance.entries')).n);let n0=await led();
 await as(3);await assert.rejects(()=>review(q.requests,true),/ورديته الجاية/);assert.equal(await led(),n0,'refused approval posts nothing');assert.equal((await one('select status s from clinic_finance.requests where id=$1',[q.requests])).s,'pending');
 await as(3);await review(q2.requests,false);assert.equal((await one('select status s from clinic_finance.requests where id=$1',[q2.requests])).s,'rejected');
 // somebody else's shift never takes them
 const b1=await open(5,r2);assert.equal(await where('requests',q.requests),a1);
 // the requester's next shift takes every pending one, and only those
 const a2=await open(4,r1);for(const t of Object.keys(q))assert.equal(await where(t,q[t]),a2,t);
 assert.equal(await where('requests',q2.requests),a1,'a decided request stays');assert.equal(await where('requests',q0.requests),a0);
 assert.equal(Number((await one('select count(*) n from clinic_finance.moved_requests where from_shift=$1 and to_shift=$2',[a1,a2])).n),7);
 // the unchanged approval: refuses while the new drawer has no cash, then pays from it once
 await as(3);await assert.rejects(()=>review(q.requests,true),/لا يكفي|سالبا/);await collect(a2,200,4);
 await as(4);await assert.rejects(()=>review(q.requests,true),/صلاحية|بنفسك/);
 await as(3);await review(q.requests,true);assert.equal(await cash(a2),150);assert.equal(await cash(a1),0,'the closed shift is untouched');assert.equal((await one("select shift_id s from clinic_finance.entries where source='expense' and source_id=$1",[q.requests])).s,a2);
 await review(q.requests,true);assert.equal(await cash(a2),150,'replay pays once');
 // two closes in a row: they keep following
 await as(4);await hi('send',{shift_id:a2,amount:150});const a3=await open(4,r1);assert.equal(await where('supplier_actions',q.supplier_actions),a3);
 // an opening balance belongs to its own shift: still blocks, never moves
 const op=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('opening',$1,40,'رصيد أول','إيصال','{}',$2,$3) returning id",[a3,id(4),key()])).id;
 await as(4);await assert.rejects(()=>hi('send',{shift_id:a3,amount:0}),/رصيد أول الوردية/);await owner("update clinic_finance.requests set status='rejected' where id=$1",[op]);
 // the old close path keeps today's rule
 await as(4);await assert.rejects(()=>call('clinic_booking_shift',['close',{shift_id:a3,counts:{'1':0}},key()]),/معلقة/);
 // the ledger still balances and no request amount changed
 assert.equal(Number((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0);
 assert.deepEqual([(await one('select amount a from clinic_finance.supplier_actions where id=$1',[q.supplier_actions])).a,(await one('select gross a from clinic_finance.doctor_payouts where id=$1',[q.doctor_payouts])).a].map(Number),[20,10]);
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/اقفل المفتاح/);await db.exec('rollback');
 console.log('PASS simple shifts pending: OFF unchanged; close with pending; approve refuses and posts nothing until the next shift, then pays once; opening still blocks; old close unchanged; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
