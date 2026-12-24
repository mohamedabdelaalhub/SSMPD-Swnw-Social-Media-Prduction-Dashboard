// ci:fast
// 20261224280000: the cut-over. Every place that holds cash is counted at one moment, the old difference sits on ONE balance-sheet line (1198), and the owner clears
// it in parts. Real treasury / hand-over / live-book / case-settlement code. Every refusal writes nothing; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const rd=f=>fs.readFileSync(f,'utf8'),mig=n=>rd('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)));
 const one=async(q,p)=>(await owner(q,p))[0],num=async(q,p)=>Number(Object.values(await one(q,p))[0]);
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$ select null::uuid $$;`);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 await chart('account_create',{code:'0101010102',name:'درج',kind:'asset',parent_code:'01010101'});
 await chart('account_create',{code:'0101010103',name:'درج تاني',kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r2=await treasury('register_save',{name:'درج الصبح',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(2),parent_register_id:main.id});
 const r1=await treasury('register_save',{name:'درج الليل',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261219210000','20261124190000','20261125050000','20261208920000','20261223236000'])await db.exec(mig(n));
 // later pieces, as the live database has them
 await db.exec(`create table if not exists clinic_finance.cross_shift_settlements(request_id uuid primary key, case_id uuid);
  do $$ begin if to_regprocedure('clinic_finance.branch_visible(uuid)') is null then execute 'create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as ''select true'''; end if;
   if to_regprocedure('public.has_role(text)') is null then execute 'create function public.has_role(r text) returns boolean language sql stable security definer set search_path = pg_catalog, public as ''select exists(select 1 from public.admins where id = public.my_admin_id() and role = r)'''; end if; end $$;
  alter table clinic_finance.entries add column if not exists branch_id uuid;
  alter table clinic_finance.registers add column if not exists branch_id uuid not null default '${id(99)}';`);
 await owner("insert into clinic_finance.accounts(code,name,kind) values('5227','عجز الخزينة','expense'),('4119','زيادة','income') on conflict do nothing");
 await owner("insert into clinic_finance.account_config(code,is_system) values('5227',true),('4119',true) on conflict do nothing");
 const collect=async(shift,amt,who)=>{const e=(await one('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)])).id;
  await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 const decided=async(s,kind,diff)=>{   // the case after «القرار», settled by the real entry rule
  let c=await one('select id from clinic_finance.cash_cases where shift_id=$1',[s]);if(!c)c=await one("insert into clinic_finance.cash_cases(shift_id,difference) values($1,$2) returning id",[s,diff]);
  const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('cash_case_settlement',$1,'تسوية',$2,$3) returning id",[c.id,s,id(3)])).id,v=Math.abs(diff);
  await owner('insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,$2,$4,0),($1,$3,0,$4)',[e,...(kind==='surplus_income'?['1111','4119']:[kind==='shortage_expense'?'5227':'1142','1111']),v]);
  await owner("update clinic_finance.cash_cases set status='decided',settle_status='approved',settle_kind=$2,settle_note='قديم',settle_entry_id=$3,settle_reviewed_at=now() where id=$1",[c.id,kind,e]);return c.id;};
 await as(3);const s0=await fin('open_shift',[main.id,key()]);await collect(s0,1000,3);
 // the drawer hands over 200 above its receipts → the surplus is booked as income while the cash is already in the safe
 await as(4);const d=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(d,300,4);await treasury('end_shift',{shift_id:d,counts:{'100':5},note:'فلوس لسه ما اتسجلتش'});
 await as(3);await treasury('transfer_review',{id:(await one('select id from clinic_finance.treasury_transfers where from_shift=$1',[d])).id,approve:true,note:'عدّيت واستلمت'});
 const plus=await decided(d,'surplus_income',200),minus=await decided(s0,'shortage_expense',-400);
 // a drawer that handed over 30 less than its book: the 30 stays on the drawer's book with an open case
 await as(4);const short=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(short,280,4);await treasury('end_shift',{shift_id:short,counts:{'50':5},note:'ناقص من العد'});
 await as(3);await treasury('transfer_review',{id:(await one('select id from clinic_finance.treasury_transfers where from_shift=$1',[short])).id,approve:true,note:'عدّيت واستلمت'});
 let open_case=(await one('select id from clinic_finance.cash_cases where shift_id=$1',[short])).id;
 // the same drawer is open now with 120 on its book; the other drawer has ended and its 300 is on its way; 40 sits on 1119 with no hand-over behind it
 await as(4);const live=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(live,120,4);
 await owner("update public.admins set role='reception' where id=$1 and role not in ('super_admin')",[id(2)]);
 const away=(await one("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,$3,0) returning id",[r2.id,id(2),key()])).id;await collect(away,300,2);
 await owner("update clinic_finance.shifts set ended_at=now(),end_counted=300,end_expected=300 where id=$1",[away]);
 const trip=(await one("insert into clinic_finance.treasury_transfers(from_shift,to_register,amount,reference,reason,created_by) values($1,$2,300,'x','تسليم نهاية الوردية',$3) returning id",[away,main.id,id(2)])).id;
 {const e=(await one("insert into clinic_finance.entries(source,source_id,description,created_by) values('fixture',$1,'وسيط قديم',$2) returning id",[key(),id(3)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1119',40,0),($1,'4110',0,40)",[e]);}
 await db.exec('reset role');await db.exec(rd('supabase/migrations/20261224190000_owner_safe_level.sql'));
 await db.exec('update clinic_finance.entries set branch_id=(select branch_id from clinic_finance.registers limit 1);alter table clinic_finance.entries alter branch_id set default \''+id(99)+'\'');
 const M=rd('supabase/migrations/20261224280000_safe_cut_over.sql'),RB=rd('supabase/rollbacks/20261224280000_safe_cut_over.rollback.sql');
 const shot=async()=>JSON.stringify([await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,coalesce(p.proacl::text,'') a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'public'::regnamespace) and p.prokind='f' order by 1"),await owner("select c.oid::regclass::text n,c.relacl::text from pg_class c where relnamespace='clinic_finance'::regnamespace order by 1"),await owner('select code from clinic_finance.account_config order by 1')]);
 const before=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),before,'exact rollback');await db.exec('reset role');await db.exec(M);
 const co=(a,p={},k=key())=>call('clinic_finance_cut_over',[a,{register_id:main.id,...p},k]),total=async()=>JSON.stringify(await one("select (select count(*) from clinic_finance.entries) e,(select count(*) from clinic_finance.lines) l,(select count(*) from clinic_finance.safe_levels) z,(select count(*) from clinic_finance.cut_overs) c,(select count(*) from clinic_finance.cut_over_clears) x,(select count(*) from clinic_finance.audit) a"));
 const same=async(f,re)=>{const b=await total();await assert.rejects(f,re);assert.equal(await total(),b,'nothing written: '+re);};
 for(const w of [2,3,4]){await as(w);for(const a of ['status','preview','apply','clear'])await same(()=>co(a,{}),/لصاحب المركز بس/);}
 assert.equal((await one("select has_function_privilege('anon','public.clinic_finance_cut_over(text,jsonb,uuid)','execute') g")).g,false);
 for(const f of ['cut_over_state(uuid)','cut_over_line(uuid)','before_cut_over(uuid)','case_settle_amount(uuid)'])assert.equal((await one("select has_function_privilege('authenticated','clinic_finance."+f+"','execute') g")).g,false,f);
 await as(1);const st=await co('status'),book=Number(st.places.find(x=>x.main).book),by=s=>st.places.find(x=>x.shift_id===s);
 assert.deepEqual(st.places.map(x=>x.shift_id).sort(),[s0,live].sort());assert.equal(Number(by(live).book),120);
 assert.deepEqual(st.transit.map(x=>[x.id,x.kind,Number(x.amount)]),[[trip,'to_main',300]]);assert.deepEqual(st.leftovers.map(x=>[x.register_id,x.shift_id,Number(x.amount)]),[[r1.id,short,30]]);
 assert.equal(Number(st.on_the_way_without_hand_over),40);assert.equal(Number(st.line),0);assert.equal(st.done,null);
 assert.deepEqual(Object.fromEntries(st.cases.map(c=>[c.id,Number(c.amount)])),{[plus]:200,[minus]:400});
 // counted: 900 less in the safe, 5 more in the open drawer
 const good={places:[{shift_id:s0,book:String(book),counted:String(book-900)},{shift_id:live,book:'120',counted:'125'}],transit:[{id:trip,counted:'300'}],cases:[plus,minus],reason:'بداية جديدة بالعدّ',shown_line:'1165'};
 const want=900-5+30+40+400-200;assert.equal(want,1165);
 {const b=await total(),v=await co('preview',good);assert.equal(Number(v.line),want);assert.deepEqual(v.places.map(x=>Number(x.difference)).sort((a,b)=>a-b),[-900,5]);assert.equal(await total(),b);}
 const P=good.places;
 for(const [ch,re] of [[{places:[P[0]]},/كل الأماكن/],[{places:[P[0],P[0]]},/كل الأماكن/],[{places:[...P,{shift_id:key(),book:'0',counted:'0'}]},/كل الأماكن/],[{places:null},/مش صحيحة/],[{places:[P[0],{...P[1],counted:''}]},/اكتب المعدود/],[{places:[P[0],{...P[1],counted:'-1'}]},/اكتب المعدود/],
  [{places:[P[0],{...P[1],book:'119'}]},/حركة حصلت/],[{places:[P[0],{...P[1],book:null}]},/حركة حصلت/],[{transit:[]},/في الطريق لازم/],[{transit:[{id:trip,counted:'299'}]},/استلموها الأول/],[{transit:[{id:trip}]},/استلموها الأول/],[{cases:[key()]},/مش ممكن يتنقل/],[{cases:[open_case]},/مش ممكن يتنقل/],
  [{reason:'لا'},/اكتب السبب/],[{shown_line:'1164'},/حركة حصلت/],[{shown_line:null},/حركة حصلت/],[{register_id:r1.id},/مش موجودة/]])await same(()=>co('apply',{...good,...ch}),re);
 await same(()=>co('clear',{to:'1112',amount:'1',note:'إيداع',paper:'12',shown_line:'0'}),/لسه ما اتعملتش/);
 // nobody else writes on the line
 {const e=(await one("insert into clinic_finance.entries(source,source_id,description,created_by) values('manual',$1,'قيد',$2) returning id",[key(),id(3)])).id;await assert.rejects(()=>owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1198',5,0)",[e]),/من شاشته بس/);await owner('delete from clinic_finance.entries where id=$1',[e]);}
 const net=a=>num('select coalesce(sum(debit-credit),0) from clinic_finance.lines where account=$1',[a]),l0=await net('5227'),i0=await net('4119'),all0=await num('select coalesce(sum(debit-credit),0) from clinic_finance.lines'),k=key();
 const avail=s=>num('select clinic_finance.shift_available($1)',[s]),bal=r=>num('select clinic_finance.treasury_balance($1)',[r]);
 assert.equal(await num('select clinic_finance.case_settle_amount($1)',[open_case]),30,'could be settled before');
 await as(1);const r=await co('apply',good,k);assert.equal(Number(r.line),want);assert.equal(r.posted,6);
 assert.deepEqual([await avail(s0),await avail(live),await bal(main.id),await bal(r1.id),await bal(r2.id),await net('1119'),await net('1198')],[book-900,125,book-900,125,300,0,want]);
 assert.deepEqual([await net('5227')-l0,await net('4119')-i0],[-400,200],'neither expense nor income');assert.equal(await num('select coalesce(sum(debit-credit),0) from clinic_finance.lines'),all0,'balanced');
 {const b=await total();assert.equal((await co('apply',good,k)).replayed,true);assert.equal(await total(),b);}
 await same(()=>co('apply',good),/قبل كده/);await same(()=>co('preview',good),/قبل كده/);
 {const s=await co('status');assert.equal(Number(s.done.line),want);assert.deepEqual(s.cases,[]);assert.deepEqual(s.leftovers,[]);assert.equal(Number(s.line),want);assert.deepEqual((await call('clinic_finance_owner_safe_level',['status',{},key()])).safes[0].cases,[]);}
 // an old difference has nothing left to settle, even with cash in the safe
 assert.equal(await num('select clinic_finance.case_settle_amount($1)',[open_case]),0);
 {const c=(await one("insert into clinic_finance.cash_cases(shift_id,difference) select id,-50 from clinic_finance.shifts where id=$1 returning id",[away])).id;assert.equal((await one('select clinic_finance.before_cut_over($1) v',[c])).v,false,'a hand-over that was on its way keeps its own rule');await owner('delete from clinic_finance.cash_cases where id=$1',[c]);}
 // the hand-over that was on its way is received as usual
 await as(3);await treasury('transfer_review',{id:trip,approve:true,note:'عدّيت واستلمت'});assert.deepEqual([await bal(main.id),await bal(r2.id),await net('1119')],[book-600,0,0]);
 // clearing, in parts
 await as(1);const day=(await one("select (now() at time zone 'Africa/Cairo')::date::text d")).d,part={to:'1112',amount:'500',note:'إيداع بنكي قديم',paper:'إشعار 12',date:day,shown_line:'1165'};
 for(const [ch,re] of [[{amount:'1165.01'},/أكبر من/],[{amount:'0'},/اكتب المبلغ/],[{amount:''},/اكتب المبلغ/],[{to:'4110'},/راحت فين/],[{to:'4119'},/راحت فين/],[{to:'1198'},/راحت فين/],[{to:null},/راحت فين/],[{to:'0101010102'},/راحت فين/],[{note:'لا'},/اكتب السبب/],[{paper:''},/رقم الورقة/],[{date:'2099-01-01'},/لحد النهاردة/],[{date:'2025-01-01'},/من يوم البداية/],[{date:null},/اختار التاريخ/],[{shown_line:'1'},/السطر اتغيّر/],[{shown_line:null},/السطر اتغيّر/]])await same(()=>co('clear',{...part,...ch}),re);
 const bank=await net('1112'),k2=key();assert.equal(Number((await co('clear',part,k2)).line),665);assert.equal(await net('1112')-bank,500);assert.equal(await net('1198'),665);
 {const b=await total();assert.equal((await co('clear',part,k2)).replayed,true);assert.equal(await total(),b);await same(()=>co('clear',{...part,amount:'5'},k2),/مستخدم/);}
 await co('clear',{...part,to:'5227',amount:'600',shown_line:'665'});assert.equal(await net('5227')-l0,200,'a shortage only when the owner says so');
 {const a=await avail(s0);await co('clear',{to:'safe',amount:'65',note:'فلوس اتلقت',paper:'محضر 3',shown_line:'65'});assert.equal(await avail(s0)-a,65);}
 assert.equal(await net('1198'),0);await same(()=>co('clear',{...part,shown_line:'0'}),/خلص/);assert.deepEqual((await co('status')).clears.map(x=>Number(x.amount)).sort((a,b)=>a-b),[65,500,600]);
 // a line in credit (more cash than the old books said): it may become income
 {const e=(await one("insert into clinic_finance.entries(source,source_id,description,created_by) values('cut_over_rest',$1,'تجربة',$2) returning id",[key(),id(1)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1119',7,0),($1,'1198',0,7)",[e]);
  await as(1);await same(()=>co('clear',{...part,to:'5227',amount:'7',shown_line:'-7'}),/راحت فين/);const g=await net('4119');await as(1);assert.equal(Number((await co('clear',{...part,to:'4119',amount:'7',shown_line:'-7'})).line),0);assert.equal(await net('4119')-g,-7);}
 // rollback: refused once used
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');
 {const L=rd('tests/safe-cut-over-live-rollback.sql'),cut=(s,m)=>s.split('-- >>> '+m+' >>>\n')[1].split('-- <<< '+m+' <<<')[0];assert.equal(cut(L,'body'),cut(M,'body'),'live body == migration');assert.equal(cut(L,'rollback'),cut(RB,'rollback'),'live rollback == rollback');}
 console.log('PASS safe cut-over: every place at one moment, one balance-sheet line, no expense or income, old differences closed, cleared in parts by the owner only, replay, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
