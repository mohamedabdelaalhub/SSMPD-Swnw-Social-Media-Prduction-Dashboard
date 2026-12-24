// ci:fast
// 20261224250000: a safe's shortage is not written off after a later count found the safe level. PGlite on the real treasury, settlement, cap, own-difference
// and live-book code. The two write-offs that happened are replayed with INVENTED figures: first as it was, then refused. Then: a fresh short count, the
// same shortage in the next case, the owner's written reason, a request filed before, surpluses, a collection drawer whose old shortage never comes back
// on the next shift, rights, exact rollback, live file = migration.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261224250000_late_shortage_fresh_count',rd=f=>fs.readFileSync(f,'utf8'),M=rd(`supabase/migrations/${N}.sql`),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),L=rd('tests/late-shortage-fresh-count-live-rollback.sql'),part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(L,'body'),part(M,'body'));assert.equal(part(L,'rollback'),part(RB,'rollback'));assert.match(L.trim(),/\nrollback;$/);assert.match(M,/ro_wall_attach\(\); end if; end \$\$;/);
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>rd('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)));
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000','20261116150000','20261118160000','20261122010000'])try{await db.exec(mig(n));}catch(e){if(n!=='20261116150000')throw e;await db.exec('rollback');}
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
  create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$select null::uuid$$;
  create or replace function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$select true$$;alter table clinic_finance.shifts add column if not exists branch_id uuid;`);
 await owner("insert into admins(id,name,role) values($1,'Two','super_admin'),($2,'Three','super_admin')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p)=>fin('treasury_command',[a,p,key()]);
 await as(1);let parent=null;for(let l=1;l<=5;l++)parent=(await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5})).code;
 await chart('account_create',{code:'0101010102',name:'درج',kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000}),dr=await treasury('register_save',{name:'درج تجربة',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 // the shift indexes as live has them
 for(const r of await owner("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')"))await owner('drop index clinic_finance.'+r.indexname);
 for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261219210000','20261124190000','20261125050000','20261206300000','20261206610000']){await db.exec('reset role');await db.exec(mig(n));}
 {const s=mig('20261223235000'),a=s.indexOf('alter function clinic_finance.case_settle_amount('),b=s.indexOf('create function public.clinic_finance_case_reopen(');assert(a>0&&b>a);await db.exec(s.slice(a,b));}
 await db.exec(mig('20261223236000'));
 const one=async(q,p)=>(await owner(q,p))[0],num=async(q,p)=>Number(Object.values(await one(q,p))[0]);
 const collect=async(s,v)=>{const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('fixture',$1,'x',$2,$3) returning id",[key(),s,id(3)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,v]);};
 const open=async()=>{await as(3);const r=await fin('open_shift',[main.id,key()]);return r.id||r;},close=async(s,c)=>{await as(3);await fin('close_shift',[s,c,'عدّ']);};
 const day=async(v,c)=>{const s=await open();if(v)await collect(s,v);await close(s,c);await owner("update clinic_finance.shifts set opened_at=clock_timestamp(),status='reviewed' where id=$1",[s]);return s;};
 const kase=async s=>(await one('select id from clinic_finance.cash_cases where shift_id=$1',[s]))?.id,book=()=>num('select clinic_finance.treasury_balance($1)',[main.id]),amt=c=>num('select clinic_finance.case_settle_amount($1)',[c]);
 const decided=c=>owner("update clinic_finance.cash_cases set status='decided',responsibility='no_employee_fault',decision='no_employee_charge',decision_note='خطأ في العد' where id=$1",[c]);
 const settle=async(who,a,p)=>{await as(who);return call('clinic_finance_case_settle',[a,p,key()]);},req=(c,k='shortage_expense')=>settle(5,'request',{id:c,kind:k,note:'تسوية'}),ok=c=>settle(6,'review',{id:c,approve:true,note:'موافق'}),over=async(who,c,r)=>{await as(who);return call('clinic_finance_case_count_override',[c,r]);};
 const refused=e=>{assert.equal(e.hint,'count_first',e.message);assert.match(e.message,/مفيش عجز باين.*عدّوا الخزنة تاني/);return true;};
 // the story, on one safe: B = a wrong count (240 of 1,900), then counts equal to the book; A = a count typed 0, then a count equal to the book
 const sB=await day(1900,{'20':12}),cB=await kase(sB);await day(100,{'200':10});const sA=await day(3000,{'1':0}),cA=await kase(sA);await day(800,{'200':29});
 assert.deepEqual([await num('select difference from clinic_finance.cash_cases where id=$1',[cB]),await num('select difference from clinic_finance.cash_cases where id=$1',[cA]),await book()],[-1660,-5000,5800]);await decided(cA);await decided(cB);
 // as it was: each is written off, although the last count said 5,800 was there. (After a count of 0, 20261223235000 already stops B once A took the money.)
 const undo=async f=>{await db.exec('reset role');await db.exec('begin');await f();await db.exec('rollback');await db.exec('reset role');assert.equal(await book(),5800);};
 await undo(async()=>{await req(cA);await ok(cA);assert.equal(await book(),800,'5,800 counted, 800 left in the book');await db.exec('savepoint a');await assert.rejects(()=>req(cB),/متظبطة بالفعل/);await db.exec('rollback to a');});
 await undo(async()=>{await req(cB);await ok(cB);assert.equal(await book(),4140,'5,800 counted, 4,140 left in the book');});
 const shot=async()=>JSON.stringify(await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,p.proacl::text a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'public'::regnamespace) and p.prokind='f' order by 1"));
 const s0=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/من قبل/);await db.exec('rollback');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback');
 // a request filed before this file: the approval is stopped too, refusing it still works
 await req(cB);await db.exec('reset role');await db.exec(M);await assert.rejects(()=>ok(cB),refused);await settle(6,'review',{id:cB,approve:false,note:'العدّة الأخيرة مظبوطة'});
 // now: both are refused, nothing moves, and the case is not hidden
 for(const c of [cA,cB]){await assert.rejects(()=>req(c),refused);await assert.rejects(()=>req(c,'shortage_employee'),/مسؤولية موظف|عجز باين/);assert.equal((await one('select clinic_finance.case_todo($1) t',[c])).t,'settle');}
 assert.equal(await book(),5800);
 // the owner only, with a written reason; good for that count only
 await owner("update admins set role='financial_manager' where id=$1",[id(6)]);await assert.rejects(()=>over(6,cA,'سبب كفاية'),/لصاحب المركز/);await owner("update admins set role='super_admin' where id=$1",[id(6)]);
 await assert.rejects(()=>over(5,cA,'لا'),/5 حروف/);await over(5,cA,'العدّة اتنقلت من الشاشة، والفلوس مش موجودة');await req(cA);
 assert.equal((await one("select detail->>'reason' r from clinic_finance.audit where action='cash_case_count_override'")).r,'العدّة اتنقلت من الشاشة، والفلوس مش موجودة');
 await day(0,{'200':29});await assert.rejects(()=>ok(cA),refused,'a new count asks again');await settle(6,'review',{id:cA,approve:false,note:'عدّة جديدة'});
 // a fresh count that is really short: allowed, never above what that count misses, and once for all the cases it shows in
 const sF=await day(0,{'200':25}),cF=await kase(sF);await decided(cF);assert.deepEqual([await amt(cA),await amt(cB),await amt(cF)],[800,800,800]);
 await assert.rejects(()=>over(5,cA,'مش محتاج'),/مش محتاج استثناء/);await req(cF);await ok(cF);assert.equal(await book(),5000,'the book = the real count');for(const c of [cA,cB])await assert.rejects(()=>req(c),refused);assert.equal(await book(),5000);
 // two real shortages, 100 then 300 more: the second case shows 400, together they take 400
 {const c1=await kase(await day(0,{'100':49}));await decided(c1);const c2=await kase(await day(0,{'200':23}));await decided(c2);assert.equal(await num('select difference from clinic_finance.cash_cases where id=$1',[c2]),-400);await req(c1);await ok(c1);assert.equal(await amt(c2),300);await req(c2);await ok(c2);assert.equal(await book(),4600);}
 // a surplus is as today
 {const s=await day(0,{'200':24}),c=await kase(s);await decided(c);const before=await amt(c);await as(5);if(before>0)await req(c,'surplus_income');else await assert.rejects(()=>req(c,'surplus_income'),/متظبطة بالفعل/);}
 // a collection drawer: its shortage has one case, on its own shift; the next shifts start from nothing and only show their own
 const turn=async(v,c)=>{await as(4);const s=await call('clinic_booking_shift',['open',{register_id:dr.id},key()]);await collect(s,v);assert.equal(await num('select clinic_finance.shift_cash($1)',[s]),v,'the old shortage is not in the expected amount');await as(4);await treasury('end_shift',{shift_id:s,counts:c,note:'نهاية الوردية'});
  const m=await open(),t=await one("select id from clinic_finance.treasury_transfers where from_shift=$1 and status='pending'",[s]);if(t){await as(3);await treasury('transfer_review',{id:t.id,approve:true,note:'استلمت'});}
  const b=await num('select clinic_finance.shift_cash($1)',[m]);await close(m,{'1':b});await owner("update clinic_finance.shifts set status='reviewed',closed_at=coalesce(closed_at,now()) where id in ($1,$2)",[s,m]);const k=await one('select difference d from clinic_finance.cash_cases where shift_id=$1',[s]);return k?Number(k.d):null;};
 assert.equal(await turn(500,{'50':9}),-50);assert.equal(await num('select clinic_finance.treasury_balance($1)',[dr.id]),50,'the drawer book still carries it');
 assert.equal(await turn(200,{'200':1}),null,'the next shift does not owe it');assert.equal(await turn(300,{'10':27}),-30,'only its own 30');
 // … and a later level shift does not stop the drawer's own old shortage from being settled
 {const c=(await one("select k.id from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id=k.shift_id where s.register_id=$1 and k.difference=-50",[dr.id])).id;await decided(c);assert.equal(await amt(c),50);await req(c);await ok(c);assert.equal(await num('select clinic_finance.treasury_balance($1)',[dr.id]),30);}
 const g=async(r,f)=>(await one('select has_function_privilege($1,$2,$3) v',[r,f,'execute'])).v;assert.deepEqual([await g('authenticated','public.clinic_finance_case_count_override(uuid,text)'),await g('anon','public.clinic_finance_case_count_override(uuid,text)'),await g('authenticated','clinic_finance.case_last_count(uuid)'),await g('authenticated','clinic_finance.case_count_check(uuid)')],[true,false,false,false]);
 await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback after use');
 console.log('PASS late shortage: both write-offs replayed and refused, a fresh short count goes on once and for no more than it misses, the owner with a reason, a drawer shortage never comes back on the next shift, exact rollback');
}catch(e){console.error(e.message,e.stack.split('\n').filter(l=>/late-short/.test(l)).slice(0,3).join('\n'),e.where||'');process.exitCode=1;}finally{await db.close();process.exit();}
})();
