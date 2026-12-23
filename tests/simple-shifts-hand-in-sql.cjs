// ci:fast
// 20261223120000 «سلّمت الفلوس» (owner 2026-12-23): count + close in one go, blind receipt, 1119 = money on its way, switch OFF by default.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 const has=async f=>(await db.query('select to_regprocedure($1) r',[f])).rows[0].r;
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));
 if(!await has('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'))await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 // stand-ins with the live shape: branches, business day (04:00), intermediate registers, platform custody share
 const B='00000000-0000-4000-8000-000000000002',B2='00000000-0000-4000-8000-000000000003';
 await db.exec(`create table if not exists public.inventory_branches(id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true, created_at timestamptz not null default now());
  insert into public.inventory_branches(id,name) values('${B}','فرع أ'),('${B2}','فرع ب') on conflict do nothing;
  alter table clinic_finance.registers add column if not exists branch_id uuid not null default '${B}';
  alter table clinic_finance.shifts add column if not exists branch_id uuid not null default '${B}';
  create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
  create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
   select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 if(!await has('clinic_reception.business_day(timestamptz)'))await db.exec("create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $$ select ((p_at at time zone 'Africa/Cairo') - interval '4 hours')::date $$");
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Holder','general_manager'),($3,'Rec Three','reception')",[id(5),id(6),id(7)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04','05'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const reg=(name,code,who)=>treasury('register_save',{name,treasury_kind:'collection',account_code:code,assigned_to:id(who),parent_register_id:main.id});
 const r1=await reg('درج 1','0101010102',4),r2=await reg('درج 2','0101010103',5),rs=await reg('خزنة الفرع','0101010104',6),r3=await reg('درج 3','0101010105',7);
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rs.id]);
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index a1 on clinic_finance.shifts(register_id) where status='open' and is_main;create unique index a2 on clinic_finance.shifts(cashier_id) where status='open' and is_main;
   create unique index a3 on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;create unique index a4 on clinic_finance.shifts(cashier_id) where status='open' and ended_at is null and not is_main;`);}
 for(const n of ['20261206300000','20261218010000','20261218020000','20261218150000','20261218160000','20261219210000'])await db.exec(mig(n));
 const open=async(who,r)=>{await as(who);return call('clinic_booking_shift',['open',{register_id:r.id},key()]);};
 // one transaction per collection, like the real one
 const collect=async(shift,amt,who,acc='1111')=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,$2,$3,0),($1,'4110',0,$3)",[e,acc,amt]);};
 const M=mig('20261223120000'),RB=fs.readFileSync('supabase/rollbacks/20261223120000_simple_shifts_hand_in.rollback.sql','utf8');
 {const T=fs.readFileSync('tests/simple-shifts-hand-in-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);
  // the live file itself runs here first: every line PASS, nothing left behind
  await db.exec('reset role;alter table public.admins add column if not exists user_id uuid;update public.admins set user_id=id');const who="create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id::text=current_setting('request.jwt.claim.sub',true) and active $$;"; // the fixture reads test.admin; rolled back with the file
  const rows=(await db.exec(T.replace('\nbegin;\n',()=>'\nbegin;\n'+who+'\n'))).flatMap(r=>r.rows||[]).filter(r=>r.result);assert.equal(rows.length,12,JSON.stringify(rows));assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);
  assert.equal((await db.query("select to_regclass('clinic_finance.hand_ins') r")).rows[0].r,null);}
 // exact round trip: apply → rollback → same catalogue; then apply for the test
 const shape=async()=>JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc) h, coalesce(proacl::text,'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal order by 1,2`)).rows);
 await db.exec('reset role');const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'rollback leaves nothing');await db.exec(M);
 for(const t of ['simple_shift_settings','hand_in_receivers','hand_ins','hand_in_counts'])for(const r of ['anon','authenticated'])assert.equal((await db.query('select has_table_privilege($1,$2,$3) p',[r,'clinic_finance.'+t,'select'])).rows[0].p,false,t+' private');
 assert.equal((await db.query("select has_function_privilege('anon','public.clinic_finance_hand_in(text,jsonb,uuid)','execute') p")).rows[0].p,false);

 const hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]);
 const one=async(q,a=[])=>(await owner(q,a))[0];
 const shift=s=>one('select status,counted,end_counted,end_expected,ended_at,closed_at from clinic_finance.shifts where id=$1',[s]);
 const kase=async s=>{const r=await one('select difference d,status from clinic_finance.cash_cases where shift_id=$1',[s]);return r?Number(r.d):null;};
 const bal=async a=>Number((await one('select coalesce(sum(debit-credit),0) b from clinic_finance.lines where account=$1',[a])).b);
 const cash=async()=>Number((await one('select coalesce(sum(debit-credit),0) b from clinic_finance.lines where clinic_finance.is_cash_account(account)')).b);
 const balanced=async()=>assert.equal(Number((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0,'every entry balances');
 const blind=v=>assert.doesNotMatch(JSON.stringify(v),/expected|difference|available/,'blind: '+JSON.stringify(v));

 // OFF by default: nothing can be sent; only a super admin may switch or set receivers
 const s1=await open(4,r1);await collect(s1,1000,4);
 await as(4);assert.equal((await hi('state')).enabled,false);await assert.rejects(()=>hi('send',{shift_id:s1,amount:1000}),/لسه مش متشغّلة/);
 await assert.rejects(()=>hi('settings'),/للإدارة/);
 await as(3);await assert.rejects(()=>hi('settings_save',{enabled:true}),/للسوبر أدمن/);
 await as(1);await assert.rejects(()=>hi('settings_save',{enabled:true}),/اختار مين بيستلم/);
 await assert.rejects(()=>hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:r1.id}),/باسم الشخص/);
 await assert.rejects(()=>hi('settings_save',{branch_id:B2,receiver_admin:id(6),receiver_register:rs.id}),/نفس الفرع/);
 await assert.rejects(()=>hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(6),deputy_register:main.id}),/شخص تاني/);
 const set=await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});
 assert.equal(set.enabled,true);assert.equal(set.deadline_time,'12:00');

 // 1) matching count, two taps: closed at once, no receiver shift needed, never reopens
 await as(4);const st=await hi('state');blind(st);assert.equal(st.shift.id,s1);assert.equal(st.receiver.name,'Holder');assert.deepEqual(st.colleagues.map(c=>c.name).sort(),['Rec Three','Rec Two']);
 const total0=await cash();const k1=key();const a1=await hi('send',{shift_id:s1,amount:1000},k1);blind(a1);assert.equal(a1.status,'sent');
 {const s=await shift(s1);assert.equal(s.status,'submitted');assert.ok(s.closed_at&&s.ended_at);assert.equal(Number(s.end_counted),1000);assert.equal(s.end_expected,null,'hidden until the receipt: fix stays blind');}
 assert.equal((await hi('send',{shift_id:s1,amount:1000},k1)).hand_in.id,a1.hand_in.id,'replay = same hand-in');await assert.rejects(()=>hi('send',{shift_id:s1,amount:1000}),/اتقفلت/);
 assert.equal(await bal('1119'),1000,'on its way');assert.equal(await cash()+await bal('1119'),total0,'cash + on its way = before');
 // the next shift opens straight away although nobody received the first
 const s1b=await open(4,r1);
 // blind inbox; only the receiver and the deputy see it, never the giver or a colleague
 await as(6);let ib=await hi('inbox');blind(ib);assert.equal(ib.incoming.length,1);assert.ok(!('amount' in ib.incoming[0])&&!('sent_amount' in ib.incoming[0]));
 await as(3);assert.equal((await hi('inbox')).incoming.length,1,'deputy');for(const n of [4,5]){await as(n);assert.equal((await hi('inbox')).incoming.length,0);await assert.rejects(()=>hi('receive',{id:a1.hand_in.id,amount:1000}),/مش ليك/);}
 // receiving works after switching OFF; the receiver's own shift opens by itself
 await as(1);await hi('settings_save',{enabled:false});
 await as(6);const rc=await hi('receive',{id:a1.hand_in.id,amount:1000});assert.deepEqual(Object.keys(rc).sort(),['id','status']);
 assert.equal((await hi('receive',{id:a1.hand_in.id,amount:1000})).status,'received','replay');
 assert.equal((await shift(s1)).status,'reviewed');assert.equal(Number((await shift(s1)).end_expected),1000);assert.equal(await kase(s1),null);assert.equal(await bal('1119'),0);assert.equal(await bal('0101010104'),1000);assert.equal(await bal('0101010102'),0);assert.equal(await cash(),total0);
 await as(3);await assert.rejects(()=>hi('receive',{id:a1.hand_in.id,amount:1000}),/اتستلم قبل كده/);
 await as(1);await hi('settings_save',{enabled:true});

 // 2) a wrong first count: one recount with no figure, then it goes through; the receiver counts less again → one case with the total
 await collect(s1b,500,4);await as(4);const rq=await hi('send',{shift_id:s1b,amount:470});assert.deepEqual(rq,{status:'recount'});assert.equal((await shift(s1b)).status,'open','a recount changes nothing');assert.equal(await bal('1119'),0);
 await assert.rejects(()=>hi('send',{shift_id:s1b,amount:480,counts:{'200':2}}),/مجموع الفئات/);
 const a2=await hi('send',{shift_id:s1b,amount:480,counts:{'200':2,'20':4}});blind(a2);assert.equal(a2.status,'sent');assert.equal(await kase(s1b),null,'case waits for the receipt');
 await as(6);await hi('receive',{id:a2.hand_in.id,amount:450,note:'ناقص'});
 assert.equal(await kase(s1b),-50,'450 arrived of 500');assert.equal(await bal('1119'),0);assert.equal(await bal('0101010102'),50,'the drawer still answers for 50');assert.equal(await cash(),1500);
 {const r=await one('select sent_amount s,received_amount r,expected_amount e from clinic_finance.hand_ins where id=$1',[a2.hand_in.id]);assert.deepEqual([r.s,r.r,r.e].map(Number),[480,450,500]);}
 assert.deepEqual((await owner('select kind,amount from clinic_finance.hand_in_counts where shift_id=$1 order by id',[s1b])).map(r=>r.kind+Number(r.amount)),['recount470','sent480','received450'],'every count kept');

 // 3) more cash than the book: the surplus is a case too, nobody approves it
 const s2=await open(5,r2);await collect(s2,390,5);await as(5);await hi('send',{shift_id:s2,amount:590});const a3=await hi('send',{shift_id:s2,amount:590});
 // the giver corrects a typo while nobody received it, and only the giver
 await as(4);await assert.rejects(()=>hi('fix',{id:a3.hand_in.id,amount:1}),/مش بتاعك/);
 await as(5);const fx=await hi('fix',{id:a3.hand_in.id,amount:400});blind(fx);assert.equal(fx.hand_in.amount,400);assert.equal(await bal('1119'),400);
 await as(3);await hi('receive',{id:a3.hand_in.id,amount:400});assert.equal(await kase(s2),10);assert.equal(await bal('1119'),0);assert.equal(await bal(parent),400,'the deputy received into the main');
 await as(5);await assert.rejects(()=>hi('fix',{id:a3.hand_in.id,amount:390}),/اتستلمت خلاص/);

 // 4) nothing arrived: the whole amount goes back to the giver as a shortage case
 const s4=await open(5,r2);await collect(s4,200,5);await as(5);const a4=await hi('send',{shift_id:s4,amount:200});
 const d0=await bal('0101010103');await as(6);await hi('receive',{id:a4.hand_in.id,amount:0});assert.equal(await kase(s4),-200);assert.equal(await bal('1119'),0);assert.equal(await bal('0101010103')-d0,200);

 // 5) card only, cash 0: closes with no receiver, no case; cash booked but counted 0 = a case at once
 const s5=await open(5,r2);await collect(s5,300,5,'1114');await as(5);const a5=await hi('send',{shift_id:s5,amount:0});assert.equal(a5.hand_in.status,'nothing');assert.equal((await shift(s5)).status,'reviewed');assert.equal(await kase(s5),null);
 const s6=await open(5,r2);await collect(s6,70,5);await as(5);assert.equal((await hi('send',{shift_id:s6,amount:0})).status,'recount');await hi('send',{shift_id:s6,amount:0});assert.equal(await kase(s6),-70);assert.equal((await shift(s6)).status,'submitted','a person reviews it');

 // 6) «حد تاني؟»: a colleague with no open shift; the branch receiver can take it only once it is late
 const s7=await open(5,r2);await collect(s7,100,5);await as(5);await assert.rejects(()=>hi('send',{shift_id:s7,amount:100,to_admin:id(5)}),/لنفسك/);
 await assert.rejects(()=>hi('send',{shift_id:s7,amount:100,to_admin:id(2)}),/مالوش درج/);
 const a7=await hi('send',{shift_id:s7,amount:100,to_admin:id(7)});
 await as(6);assert.equal((await hi('inbox')).incoming.length,0);await assert.rejects(()=>hi('receive',{id:a7.hand_in.id,amount:100}),/مش ليك/);
 await owner("update clinic_finance.hand_ins set due_at=now()-interval '1 minute' where id=$1",[a7.hand_in.id]);await as(6);assert.equal((await hi('inbox')).incoming[0].late,true);
 await as(7);await hi('receive',{id:a7.hand_in.id,amount:100});assert.equal(await bal('0101010105'),100);

 // 7) platform share in the same close: it leaves first, a recount undoes it, and the case holds only the real difference
 await db.exec('reset role');await db.exec(`create table t_share(on_ boolean);insert into t_share values(true);
  create function clinic_finance.platform_share_out(p_shift uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$ declare e uuid; begin
   if not (select on_ from public.t_share) then return null; end if;
   insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('treasury_transfer_out',gen_random_uuid(),'نسبة',p_shift,public.my_admin_id()) returning id into e;
   insert into clinic_finance.lines(entry_id,account,debit,credit) values(e,'1119',20,0),(e,'1111',0,20); return e; end $$;`);
 const s8=await open(5,r2);await collect(s8,100,5);await as(5);assert.equal((await hi('send',{shift_id:s8,amount:75})).status,'recount');assert.equal(await bal('1119'),0,'the share was undone');
 const a8=await hi('send',{shift_id:s8,amount:75});assert.equal(await bal('1119'),95);await as(6);await hi('receive',{id:a8.hand_in.id,amount:75});
 assert.equal(await kase(s8),-5,'the share is not a shortage');assert.equal(await bal('1119'),20,'only the share is still on its way');await owner('update t_share set on_=false');

 // 8) still refused, as today: a pending request, a pending colleague handover, someone else's shift, the branch safe, bad amounts
 const s9=await open(5,r2);await collect(s9,60,5);
 await as(4);await assert.rejects(()=>hi('send',{shift_id:s9,amount:60}),/مش ورديتك/);
 await as(5);for(const bad of ['-5','1e3','abc','5.555',''])await assert.rejects(()=>hi('send',{shift_id:s9,amount:bad}),/اكتب المبلغ/);
 const s3=await open(7,r3).catch(async()=>(await one("select id from clinic_finance.shifts where register_id=$1 and status='open' and ended_at is null",[r3.id])).id);
 await as(5);const ph=await call('clinic_finance_peer_handover',['request',{from_shift:s9,to_shift:s3,amount:10},key()]);await assert.rejects(()=>hi('send',{shift_id:s9,amount:60}),/ما اتستلمش/);
 await call('clinic_finance_peer_handover',['cancel',{id:ph.id},key()]);
 const safe=(await one("select id from clinic_finance.shifts where register_id=$1 and status='open'",[rs.id])).id;await as(6);await assert.rejects(()=>hi('send',{shift_id:safe,amount:1}),/مش ورديتك/);
 // the main is open in someone else's name: a clear refusal, nothing posted
 await as(5);const a9=await hi('send',{shift_id:s9,amount:60});await owner("update clinic_finance.shifts set cashier_id=$1 where register_id=$2 and status='open'",[id(1),main.id]);
 await as(3);await assert.rejects(()=>hi('receive',{id:a9.hand_in.id,amount:60}),/مفتوحة دلوقتي باسم/);assert.equal(await bal('1119'),80);
 await as(6);await hi('receive',{id:a9.hand_in.id,amount:60});

 // the deadline: 12:00 Cairo the day after the BUSINESS day
 for(const [at,due] of [['2026-12-23 20:05+02','2026-12-24 12:00+02'],['2026-12-24 00:30+02','2026-12-24 12:00+02'],['2026-12-24 04:30+02','2026-12-25 12:00+02']])
  assert.equal((await one('select clinic_finance.hand_in_due($1::timestamptz)=$2::timestamptz ok',[at,due])).ok,true,at);
 await balanced();
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/اقفل المفتاح/);await db.exec('rollback');
 console.log('PASS simple shifts hand-in: OFF by default, count + close at once, one figure-free recount, fix before receipt, blind receipt (equal / less / more / 0), deputy, colleague, platform share, 1119 back to 0, cash before = after, today\'s blockers kept, exact rollback');
}finally{await db.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
