// ci:fast
// 20261224190000: the owner levels the main safe to ONE real figure; a false surplus is reversed and a wrong write-off moves, in parts, to where the money went. Real treasury / hand-over /
// case-settlement code: a drawer surplus booked as income, and a shortage written off on the safe itself. Every refusal writes nothing; exact rollback.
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
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'درج الليل',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261219210000','20261124190000','20261125050000','20261208920000'])await db.exec(mig(n));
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
 const net=a=>num('select coalesce(sum(debit-credit),0) from clinic_finance.lines where account=$1',[a]),decided=async(s,kind,diff)=>{   // the case after «القرار», settled by the real entry rule
  let c=await one('select id from clinic_finance.cash_cases where shift_id=$1',[s]);if(!c)c=await one("insert into clinic_finance.cash_cases(shift_id,difference) values($1,$2) returning id",[s,diff]);
  const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('cash_case_settlement',$1,'تسوية',$2,$3) returning id",[c.id,s,id(3)])).id,v=Math.abs(diff);
  await owner('insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,$2,$4,0),($1,$3,0,$4)',[e,...(kind==='surplus_income'?['1111','4119']:[kind==='shortage_expense'?'5227':'1142','1111']),v]);
  await owner("update clinic_finance.cash_cases set status='decided',settle_status='approved',settle_kind=$2,settle_note='قديم',settle_entry_id=$3,settle_reviewed_at=now() where id=$1",[c.id,kind,e]);return c.id;};
 await as(3);const s0=await fin('open_shift',[main.id,key()]);await collect(s0,1000,3);
 // the drawer hands over 200 above its receipts → the surplus is booked as income while the cash is already in the safe
 await as(4);const d=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(d,300,4);await treasury('end_shift',{shift_id:d,counts:{'100':5},note:'فلوس لسه ما اتسجلتش'});
 await as(3);await treasury('transfer_review',{id:(await one('select id from clinic_finance.treasury_transfers where from_shift=$1',[d])).id,approve:true,note:'عدّيت واستلمت'});
 const plus=await decided(d,'surplus_income',200),minus=await decided(s0,'shortage_expense',-400);
 const M=rd('supabase/migrations/20261224190000_owner_safe_level.sql'),RB=rd('supabase/rollbacks/20261224190000_owner_safe_level.rollback.sql');
 const shot=async()=>JSON.stringify([await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,coalesce(p.proacl::text,'') a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'public'::regnamespace) and p.prokind='f' order by 1"),await owner("select c.oid::regclass::text n,c.relacl::text from pg_class c where relnamespace='clinic_finance'::regnamespace order by 1")]);
 const before=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const lv=(a,p={},k=key())=>call('clinic_finance_owner_safe_level',[a,p,k]);
 const total=async()=>JSON.stringify(await one("select (select count(*) from clinic_finance.entries) e,(select count(*) from clinic_finance.lines) l,(select count(*) from clinic_finance.safe_levels) z,(select count(*) from clinic_finance.audit) a"));
 const same=async(f,re)=>{const b=await total();await assert.rejects(f,re);assert.equal(await total(),b,'nothing written: '+re);};
 // who: the owner only
 for(const w of [2,3,4]){await as(w);for(const a of ['status','preview','apply'])await same(()=>lv(a,{shift_id:s0,counted:'1'}),/لصاحب المركز بس/);}
 for(const r of ['anon','authenticated'])assert.equal((await one("select has_function_privilege($1,'clinic_finance.safe_level_cases(uuid)','execute') g",[r])).g,false);
 assert.equal((await one("select has_function_privilege('anon','public.clinic_finance_owner_safe_level(text,jsonb,uuid)','execute') g")).g,false);
 await as(1);let st=(await lv('status')).safes;assert.equal(st.length,1);const book=Number(st[0].book);assert.equal(st[0].shift_id,s0);
 assert.deepEqual(Object.fromEntries(st[0].cases.map(c=>[c.id,Number(c.open)])),{[plus]:200,[minus]:400});
 // 400 written off: 250 was a bank deposit, 50 an expense, 50 was in the safe all along, 50 still has no name
 const day=(await one("select ((now() at time zone 'Africa/Cairo')::date - 1)::text d")).d,named=[{case_id:minus,to:'1112',amount:'250',date:day,note:'إيداع بنكي'},{case_id:minus,to:'5211',amount:'50',date:day,note:'فاتورة صيانة'},{case_id:minus,to:'safe',amount:'50'}];
 // preview writes nothing
 {const b=await total(),p=await lv('preview',{shift_id:s0,counted:String(book+150),reverse:[plus],named});assert.deepEqual([p.book,p.brought_back,p.after,p.counted,p.difference,p.named,p.shortage_without_name].map(Number),[book,-150,book-150,book+150,300,350,50]);assert.equal(await total(),b);}
 const good={shift_id:s0,counted:String(book+150),reverse:[plus],named,reason:'عدّيت الخزينة بنفسي',shown_difference:'300'};
 for(const [ch,re] of [[{counted:''},/اكتب الفلوس/],[{counted:'-5'},/اكتب الفلوس/],[{counted:'12.345'},/اكتب الفلوس/],[{shift_id:key()},/مش موجودة/],[{shift_id:d},/للخزينة الرئيسية بس/],[{reverse:'x'},/مش صحيحة/],[{reverse:[key()]},/مش ممكن تترجع/],[{reverse:[minus]},/مش ممكن تترجع/],...[[{amount:'401'},/أكبر من العجز/],[{amount:'0'},/اكتب مبلغ/],[{case_id:plus},/أكبر من العجز/],[{to:'5227'},/راحت فين/],[{to:'4110'},/راحت فين/],[{to:'0101010102'},/راحت فين/],[{to:null},/راحت فين/],[{note:''},/اكتب بيان/],[{date:'2099-01-01'},/لحد النهاردة/],[{date:''},/اختار تاريخ/]].map(([c,re])=>[{named:[{...named[0],...c}]},re]),[{named:[...named,{...named[0],amount:'51'}]},/أكبر من العجز/],[{reason:'لا'},/اكتب السبب/],[{shown_difference:'0'},/راجع الرقم الجديد/],[{shown_difference:null},/راجع الرقم الجديد/],[{counted:String(book),reverse:[],named:[],shown_difference:'0'},/مفيش حاجة تتسجل/]])
  await same(()=>lv('apply',{...good,...ch}),re);
 // money moved after the owner saw the number
 await collect(s0,10,3);await as(1);await same(()=>lv('apply',good),/راجع الرقم الجديد/);good.shown_difference='290';
 const e0=await net('5227'),i0=await net('4119'),b0=await net('1112'),k=key(),r=await lv('apply',good,k);assert.equal(r.posted,4);assert.equal(Number(r.difference),290);
 assert.equal(await num('select clinic_finance.shift_available($1)',[s0]),book+150,'the book is the figure');
 assert.deepEqual([await net('5227')-e0,await net('4119')-i0],[-350,200-290],'350 of the write-off has a name, the false income is gone, the rest is one line');assert.equal(await net('1112')-b0,250);
 {const l=await owner("select e.source,e.source_id,e.shift_id,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source like 'safe_level%' order by e.source,l.debit desc");
  assert.equal(l.length,10);assert(l.filter(z=>z.account===parent).every(z=>z.shift_id===s0));assert(l.filter(z=>['1112','5211'].includes(z.account)).every(z=>z.shift_id===null));
  assert.deepEqual(await owner("select distinct e.business_date::text d from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='safe_level_named' and l.account in ('1112','5211')"),[{d:day}]);}
 assert.equal(await num('select coalesce(sum(debit-credit),0) from clinic_finance.lines'),0,'balanced');
 {const b=await total();assert.equal((await lv('apply',good,k)).replayed,true);assert.equal(await total(),b);await same(()=>lv('apply',{...good,counted:'5'},k),/مستخدم/);}
 // once per case; the cases themselves are not edited
 await same(()=>lv('apply',{...good,named:[]}),/مش ممكن تترجع/);await same(()=>lv('apply',{...good,reverse:[],named:[{...named[0],amount:'50.01'}]}),/أكبر من العجز/);st=(await lv('status')).safes;assert.deepEqual(st[0].cases.map(c=>[c.id,Number(c.open)]),[[minus,50]]);assert.equal(Number(st[0].last.counted),book+150);
 assert.equal((await one('select settle_status s from clinic_finance.cash_cases where id=$1',[plus])).s,'approved');
 // a surplus: Dr safe / Cr 4119
 {const i=await net('4119');await lv('apply',{shift_id:s0,counted:String(book+157.5),reverse:[],reason:'لقيت فلوس زيادة',shown_difference:'7.5'});assert.equal(await net('4119')-i,-7.5);}
 // what may not be reversed: charged to an employee, or a patient's receipt already taken from it
 await owner('delete from clinic_finance.safe_level_moves');await as(1);assert.equal((await lv('status')).safes[0].cases.length,2);
 await owner("update clinic_finance.cash_cases set settle_kind='shortage_employee' where id=$1",[minus]);await owner('insert into clinic_finance.cross_shift_settlements(request_id,case_id) values($1,$2)',[key(),plus]);
 await as(1);assert.deepEqual((await lv('status')).safes[0].cases,[]);
 // a closed month
 await owner('update clinic_finance.cash_cases set settle_kind=$2 where id=$1',[minus,'shortage_expense']);await db.exec('begin');await owner("insert into clinic_finance.periods(closed_through,created_by) values($1,$2)",[day,id(1)]);await as(1);await assert.rejects(()=>lv('preview',{...good,reverse:[]}),/مش مقفولة/);await db.exec('rollback');
 // the safe's shift ended
 await owner("update clinic_finance.shifts set status='reviewed' where id=$1",[s0]);await as(1);await same(()=>lv('apply',good),/اتقفلت/);
 // rollback: refused once used, exact when not
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');await owner('delete from clinic_finance.safe_levels');await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),before);
 {const L=rd('tests/owner-safe-level-live-rollback.sql'),cut=(s,m)=>s.split('-- >>> '+m+' >>>\n')[1].split('-- <<< '+m+' <<<')[0];assert.equal(cut(L,'body'),cut(M,'body'),'live body == migration');assert.equal(cut(L,'rollback'),cut(RB,'rollback'),'live rollback == rollback');}
 console.log('PASS owner safe level: one figure, a false surplus reversed, a wrong write-off named in parts with its own dates, the rest one line, owner only, moved numbers refused, replay, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
