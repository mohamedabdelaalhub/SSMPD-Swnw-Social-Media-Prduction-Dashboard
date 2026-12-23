// ci:fast
// 20261223190000 weekly count of the main and branch safes: the branch shift stays open, blind, one recount, a second person decides, daily book = ledger, main count reviewed only on a difference.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,key,id,owner,call,mig,open,collect,B,B2,main,r1,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],sf=(a,p={},k=key())=>call('clinic_finance_safes',[a,p,k]);
 await db.exec(`reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);
  create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));
  create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select '{"notices":[],"unread":0,"limited":false}'::jsonb $$;
  revoke all on function public.personal_home_inbox() from public,anon;grant execute on function public.personal_home_inbox() to authenticated;
  create table public.t_vis(admin_id uuid,branches uuid[]);create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select coalesce((select p=any(branches) from public.t_vis where admin_id=public.my_admin_id()),true) $$;
  create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select null::jsonb $$;`);
 // the real settlement file (accounts 4119 / 5227 and its guards) and the real main count function
 await db.exec(mig('20261124190000'));{const t=mig('20261122200000'),f=t.slice(t.indexOf('create function public.clinic_finance_main_count('),t.indexOf('create function public.clinic_finance_main_count_status('));await db.exec(f+';revoke all on function public.clinic_finance_main_count(jsonb,text,uuid) from public,anon;grant execute on function public.clinic_finance_main_count(jsonb,text,uuid) to authenticated');}
 const files=['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000','20261223180000','20261223190000'];
 {const T=fs.readFileSync('tests/simple-shifts-weekly-count-live-rollback.sql','utf8');for(const n of files)assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);
  await db.exec('update public.admins set user_id=id');const my=(await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,10);}
 await db.exec('reset role');for(const n of files.slice(0,6))await db.exec(mig(n));
 const shape=async()=>{await db.exec('reset role');return JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', '' from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') order by 1,2`)).rows);};
 const M=mig(files[6]),RB=fs.readFileSync('supabase/rollbacks/20261223190000_simple_shifts_weekly_count.rollback.sql','utf8');
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const f of ['safes_state()','safe_counter(boolean,uuid,uuid)','main_count_before_weekly(jsonb,text,uuid)','money_notices_feed()','money_notices_before_safes()'])assert.equal((await db.query("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f])).rows[0].p,false,f);

 // 1 super admin, 3 financial manager (main holder, deputy), 6 general manager (branch safe holder, receiver), 4 reception, 8 another general manager
 await owner("insert into admins(id,name,role) values($1,'Other GM','general_manager')",[id(8)]);
 const bal=async r=>Number((await one('select clinic_finance.treasury_balance($1) b',[r.id])).b),safe=async(who,r)=>{await as(who);return (await sf('list')).safes.find(s=>s.id===r.id);};
 const all=async()=>Number((await one('select coalesce(sum(debit-credit),0) s from clinic_finance.lines')).s),bell=async who=>{await as(who);return (await call('personal_home_inbox',[])).notices.filter(n=>/^money_(count|diff)$/.test(n.type));};
 const age=(q,days)=>owner(`update clinic_finance.safe_counts set at=at-$2*interval '1 day' where register_id=$1 and ${q}`,[rs.id,days]);

 // OFF: the list is readable, no count, no bell line, and the main count waits for a second person exactly as before
 const bs=await open(6,rs);await collect(bs,1000,6);const ms0=await open(3,main);await collect(ms0,400,3);
 let s=await safe(1,rs);assert.deepEqual([Number(s.balance),s.can_count,s.holder,s.last_at],[1000,false,'Holder',null]);
 await as(6);await assert.rejects(()=>sf('count',{register_id:rs.id,amount:1000}),/لسه مقفول/);for(const w of [1,3,6])assert.deepEqual(await bell(w),[]);
 await as(4);assert.deepEqual((await sf('list')).safes,[]);await assert.rejects(()=>sf('book',{register_id:rs.id}),/مش متاحة/);
 await as(3);const off=await call('clinic_finance_main_count',[{'200':2},'',key()]);assert.equal((await one('select status from clinic_finance.shifts where id=$1',[off.closed_shift])).status,'submitted');

 await as(1);await call('clinic_finance_hand_in',['settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true},key()]);
 // blind: the holder, the receiver and the deputy get no figure; the owner does
 for(const w of [6,3]){s=await safe(w,rs);assert.deepEqual([s.can_count,s.balance,s.waiting,s.can_book],[true,null,null,false]);await as(w);await assert.rejects(()=>sf('book',{register_id:rs.id}),/مخفية/);}
 assert.equal((await safe(8,rs)).can_count,false);assert.deepEqual((await bell(6)).map(n=>[n.type,n.id]),[['money_count',rs.id]]);assert.doesNotMatch((await bell(6))[0].message,/\d/);assert.deepEqual(await bell(8),[]);
 for(const w of [4,8,1]){await as(w);await assert.rejects(()=>sf('count',{register_id:rs.id,amount:1000}),/ماسك الخزنة/);}

 // a payout waiting on the safe's shift: the count neither blocks on it nor moves it
 const rq=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('general_expense',$1,50,'كهربا','إيصال','{}',$2,$3) returning id",[bs,id(6),key()])).id;
 const still=async()=>{assert.equal((await one('select status from clinic_finance.shifts where id=$1',[bs])).status,'open');assert.deepEqual(await one('select status,shift_id from clinic_finance.requests where id=$1',[rq]),{status:'pending',shift_id:bs});};
 // exact: done at once, nothing booked, the reminder goes away for a week
 const n0=Number((await one('select count(*) n from clinic_finance.entries')).n);await as(6);await assert.rejects(()=>sf('count',{register_id:rs.id,amount:'abc'}),/المبلغ/);
 const k=key();assert.deepEqual(await sf('count',{register_id:rs.id,amount:1000,counts:{'200':5}},k),{status:'done'});assert.deepEqual(await sf('count',{register_id:rs.id,amount:1000,counts:{'200':5}},k),{status:'done'},'same token');
 await assert.rejects(()=>sf('count',{register_id:rs.id,amount:999},k),/مفتاح مكرر/);assert.equal(Number((await one('select count(*) n from clinic_finance.safe_counts')).n),1);await still();
 s=await safe(1,rs);assert.deepEqual([s.last_status,s.last_by,s.due],['matched','Holder',false]);assert.deepEqual(await bell(6),[]);assert.equal(Number((await one('select count(*) n from clinic_finance.entries')).n),n0);
 await age('true',7);assert.equal((await safe(6,rs)).due,true);assert.equal((await bell(6)).length,1,'due again after a week');

 // short by 30: one recount without a figure, then saved; nothing changes in the book until someone else decides
 await as(6);assert.deepEqual(await sf('count',{register_id:rs.id,amount:900}),{status:'recount'});assert.deepEqual(await sf('count',{register_id:rs.id,amount:970}),{status:'done'});assert.equal(await bal(rs),1000);await still();
 s=await safe(6,rs);assert.equal(s.last_status,'waiting');assert.equal(s.waiting,null);assert.equal(s.balance,null);assert.deepEqual(await bell(6),[]);assert.deepEqual(await bell(3),[]);
 for(const w of [1,8]){const n=await bell(w);assert.deepEqual(n.map(i=>i.type),['money_diff']);assert.doesNotMatch(n[0].message,/\d/);}
 s=await safe(8,rs);assert.deepEqual([Number(s.waiting.counted),Number(s.waiting.expected),Number(s.waiting.difference),s.waiting.can_decide],[970,1000,-30,true]);const w1=s.waiting.id;
 for(const w of [6,3,4]){await as(w);if(w===3)continue;await assert.rejects(()=>sf('decide',{id:w1,book:true,note:'تمام'}),/شخص تاني|للإدارة/);}
 await as(1);await assert.rejects(()=>sf('decide',{id:w1,book:true,note:' '}),/اكتب السبب/);await assert.rejects(()=>sf('decide',{id:w1,note:'تمام'}),/حدد القرار/);
 // «يتعدّ تاني» → due now for the holder; the next difference replaces nothing silently
 assert.equal((await sf('decide',{id:w1,book:false,note:'عدّ تاني قدام حد'})).status,'again');assert.equal((await sf('decide',{id:w1,book:false,note:'عدّ تاني قدام حد'})).status,'again');assert.equal((await bell(6)).length,1);assert.deepEqual(await bell(1),[]);
 await as(6);assert.equal((await sf('count',{register_id:rs.id,amount:970})).status,'recount');assert.equal((await sf('count',{register_id:rs.id,amount:970})).status,'done');
 // money moves between the count and the decision: the difference stays the difference
 await collect(bs,200,6);const w2=(await safe(1,rs)).waiting.id;const t0=await all();await as(1);assert.equal((await sf('decide',{id:w2,book:true,note:'اتراجع والفلوس ناقصة'})).status,'booked');
 assert.equal(await bal(rs),1170);assert.equal(await all(),t0,'debits = credits');assert.deepEqual((await owner("select l.account,l.debit::float d,l.credit::float c from clinic_finance.lines l join clinic_finance.safe_counts k on k.entry_id=l.entry_id where k.id=$1 order by l.debit desc",[w2])),[{account:'5227',d:30,c:0},{account:'0101010104',d:0,c:30}]);
 await as(1);assert.equal((await sf('decide',{id:w2,book:true,note:'اتراجع والفلوس ناقصة'})).status,'booked','again = same answer');assert.equal(await bal(rs),1170);await as(8);await assert.rejects(()=>sf('decide',{id:w2,book:false,note:'لأ'}),/خلاص/);assert.deepEqual(await bell(1),[]);
 // over by 5, counted by the deputy: the holder can't decide either
 await as(3);await sf('count',{register_id:rs.id,amount:1175});assert.equal((await sf('count',{register_id:rs.id,amount:1175})).status,'done');s=await safe(1,rs);assert.equal(s.last_by,(await one('select name n from admins where id=$1',[id(3)])).n);
 const w3=s.waiting.id;for(const w of [6,3]){await as(w);await assert.rejects(()=>sf('decide',{id:w3,book:true,note:'تمام'}),/شخص تاني/);}
 await as(8);await sf('decide',{id:w3,book:true,note:'زيادة اتأكدنا منها'});assert.equal(await bal(rs),1175);
 // a correct count after a waiting difference closes it as replaced, kept in the history
 await as(6);await sf('count',{register_id:rs.id,amount:1100});await sf('count',{register_id:rs.id,amount:1100});const w4=(await safe(1,rs)).waiting.id;await as(6);assert.equal((await sf('count',{register_id:rs.id,amount:1175})).status,'done');assert.equal((await one('select status from clinic_finance.safe_counts where id=$1',[w4])).status,'replaced');await still();
 // a shift that ended after the count: its closing count holds the difference, so it can't be booked twice
 await sf('count',{register_id:rs.id,amount:1100});await sf('count',{register_id:rs.id,amount:1100});const w5=(await safe(1,rs)).waiting.id;await owner("update clinic_finance.shifts set ended_at=now() where id=$1",[bs]);
 s=await safe(1,rs);assert.deepEqual([s.last_status,s.waiting],['replaced',null]);assert.deepEqual(await bell(1),[]);await as(1);await assert.rejects(()=>sf('decide',{id:w5,book:true,note:'تمام'}),/اتقفلت بعد العدّ/);await owner("update clinic_finance.shifts set ended_at=null where id=$1",[bs]);

 // daily book: 14 days, each opening = the closing before it, the last closing = the ledger balance; blind for counters, branch limits
 await owner("update clinic_finance.entries set created_at=now()-interval '3 days' where id=(select min(e.id::text)::uuid from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.shift_id=$1 and l.debit=1000)",[bs]);
 await as(8);const bk=await sf('book',{register_id:rs.id});assert.equal(bk.days.length,14);assert.equal(Number(bk.days[0].closing),await bal(rs));for(let i=0;i<13;i++){assert.equal(Number(bk.days[i].opening),Number(bk.days[i+1].closing));assert.equal(Number(bk.days[i].opening)+Number(bk.days[i].in)-Number(bk.days[i].out),Number(bk.days[i].closing));}
 assert.equal(Number(bk.days[3].in),1000);assert.equal(Number(bk.days[1].closing),1000);assert.ok(bk.counts.some(c=>c.status==='booked'&&c.decided_by==='Other GM'));
 await owner('insert into public.t_vis values($1,$2)',[id(8),[B2]]);await as(8);assert.deepEqual((await sf('list')).safes,[]);await assert.rejects(()=>sf('book',{register_id:rs.id}),/مش متاحة/);

 // the main: by denominations, matched → no second person; a difference → review + its case as today
 s=await safe(3,main);assert.deepEqual([s.main,s.can_count,s.balance,s.last_status],[true,true,null,'main_waiting']);assert.equal(Number((await safe(1,main)).balance),400);
 await as(6);await assert.rejects(()=>sf('count',{register_id:main.id,amount:400,counts:{'200':2}}),/الخزينة الرئيسية بس/);await as(3);await assert.rejects(()=>sf('count',{register_id:main.id,amount:400}),/بالفئات/);
 const mk=key();const cur=async()=>(await one("select id from clinic_finance.shifts where register_id=$1 and status='open'",[main.id])).id;let before=await cur();await as(3);assert.equal((await sf('count',{register_id:main.id,amount:400,counts:{'200':2}},mk)).status,'done');assert.equal((await sf('count',{register_id:main.id,amount:400,counts:{'200':2}},mk)).status,'done');
 let o=await one('select status,reviewed_by,counted::float c from clinic_finance.shifts where id=$1',[before]);assert.deepEqual(o,{status:'reviewed',reviewed_by:null,c:400});assert.notEqual(await cur(),before);assert.equal(await bal(main),400);
 assert.equal((await safe(3,main)).last_status,'matched');before=await cur();await as(3);assert.equal((await sf('count',{register_id:main.id,amount:200,counts:{'200':1}})).status,'recount');assert.equal(await cur(),before,'a recount closes nothing');await as(3);assert.equal((await sf('count',{register_id:main.id,amount:200,counts:{'200':1}})).status,'done');
 assert.equal((await one('select status from clinic_finance.shifts where id=$1',[before])).status,'submitted');assert.equal(Number((await one('select difference d from clinic_finance.cash_cases where shift_id=$1',[before])).d),-200);assert.equal((await safe(1,main)).last_status,'main_waiting');
 // the old button on «الخزائن والورديات» follows the same rule
 before=await cur();await as(3);const same=await call('clinic_finance_main_count',[{'200':2},'',key()]);assert.equal((await one('select status from clinic_finance.shifts where id=$1',[same.closed_shift])).status,'reviewed');

 // an unused main is left out, and a booked difference refuses the rollback
 await owner("insert into clinic_finance.registers(name,petty_limit,created_by,treasury_kind,branch_id) select 'رئيسية فاضية',0,$1,'main',$2",[id(1),B2]).catch(()=>{});await as(1);assert.equal((await sf('list')).safes.some(z=>/فاضية/.test(z.name)),false);
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/اتسجّلت في الحسابات/);await db.exec('rollback');
 console.log('PASS simple shifts weekly count: OFF as today; blind; branch shift stays open with its pending payout; one recount; a second person decides; booked once; ended shift never booked twice; daily book = ledger; main reviewed only on a difference; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
