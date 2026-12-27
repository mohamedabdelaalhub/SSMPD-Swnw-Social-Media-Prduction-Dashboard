// ci:fast
// 20261223236000: the open shift of a safe follows its live book; any count that differs opens a case; a counted hand-over above the drawer's
// book needs a written reason. The bug first, then the fix, on the real treasury / hand-over code; the live file runs here too.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'mahmoud',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 const rm=await treasury('register_save',{name:'خزينة مريم',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(6),parent_register_id:main.id});
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rm.id]);
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await as(6);const sm=await call('clinic_booking_shift',['open',{register_id:rm.id},key()]);
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 // the shift indexes exactly as LIVE has them (2026-12-17 dump): only an OPEN, not-ended collection shift is unique per register/cashier
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_main_open on clinic_finance.shifts(register_id) where status='open' and is_main;
   create unique index fin_cashier_main_open on clinic_finance.shifts(cashier_id) where status='open' and is_main;
   create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;
   create unique index fin_cashier_collection_open on clinic_finance.shifts(cashier_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000'])await db.exec(mig(n));
 await db.exec(mig('20261218160000'));await db.exec(mig('20261219210000'));await db.exec(mig('20261124190000'));
 const A='supabase/migrations/20261223236000_safe_live_book.sql',rd=f=>fs.readFileSync(f,'utf8'),RB=rd('supabase/rollbacks/20261223236000_safe_live_book.rollback.sql'),L=rd('tests/safe-live-book-live-rollback.sql'),M=rd(A),bd=s=>s.split('\nbegin;\n')[1].split('\ncommit;')[0];
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],bd(M),'live dry-run body == migration body');assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],bd(RB),'live rollback block == rollback file');
 const av=async s=>Number((await owner('select clinic_finance.shift_available($1) a',[s]))[0].a);
 const one=async(q,p)=>(await owner(q,p))[0],exp=async s=>Number((await one('select clinic_finance.shift_cash($1) v',[s])).v),live=async()=>Number((await one('select clinic_finance.treasury_balance($1) v',[main.id])).v);
 const kase=async s=>{const r=await one('select difference d from clinic_finance.cash_cases where shift_id=$1',[s]);return r?Number(r.d):null;};
 const settle=async(shift,v)=>{const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('cash_case_settlement',$1,'تسوية',$2,$3) returning id",[key(),shift,id(3)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'5227',$2,0),($1,'1111',0,$2)",[e,v]);};
 const open=async()=>{await as(3);const r=await fin('open_shift',[main.id,key()]);return r.id||r;},close=async(s,c)=>{await as(3);await fin('close_shift',[s,c,'عدّ']);};
 await owner("insert into clinic_finance.accounts(code,name,kind) values('5227','عجز الخزينة','expense'),('4119','زيادة','income') on conflict do nothing");
 await owner("insert into clinic_finance.account_config(code,is_system) values('5227',true),('4119',true) on conflict do nothing");
 // THE BUG: a settlement lands on the earlier shift while the safe is open; a count at the old figure opens no case
 let m1=await open();await collect(m1,500,3);await close(m1,{'100':5});let m2=await open();assert.equal(await exp(m2),500);
 await settle(m1,300);assert.equal(await live(),200);assert.equal(await exp(m2),500,'before: expected stays on the old figure');
 await close(m2,{'100':5});assert.equal(await kase(m2),null,'before: 300 above the live book, no case');
 // … and a counted hand-over of cash the drawer no longer has is taken without a word
 const ph=(a,p)=>call('clinic_finance_peer_handover',[a,p,key()]);
 await collect(s1,100,4);await as(4);let h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'100':1}});await as(6);await ph('accept',{id:h.id,counted:100});
 await as(4);await assert.rejects(()=>ph('request',{from_shift:s1,to_shift:sm,amount:100}),/المتاح 0/,'a mid-shift hand-over was always checked');
 {const r=await treasury('end_shift',{shift_id:s1,counts:{'100':1}});assert.equal(r.status,'awaiting_receipt','before: the same 100 leaves again through the end of the shift');
  await owner("update clinic_finance.treasury_transfers set status='rejected' where id=$1",[r.transfer_id]);await owner('update clinic_finance.shifts set ended_at=null,end_counted=null,end_expected=null,end_counts=null,note=\'\' where id=$1',[s1]);}
 const shot=async()=>JSON.stringify((await owner("select p.proname n,md5(pg_get_functiondef(p.oid)) m,coalesce(p.proacl::text,'') a from pg_proc p where p.pronamespace='clinic_finance'::regnamespace and p.prokind='f' order by 1,2")))+JSON.stringify(await owner("select tgname from pg_trigger where not tgisinternal order by 1"));
 const s0=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 // 1) the same story now: the open shift follows, the count shows +150
 let m3=await open();assert.equal(await exp(m3),200);await settle(m1,150);assert.equal(await live(),50);assert.equal(await exp(m3),50,'the open shift follows the settlement');
 assert.equal((await owner("select 1 from clinic_finance.audit where action='safe_opening_moved' and entity_id=$1",[m3])).length,1);
 await close(m3,{'100':2});assert.equal(await kase(m3),150,'any difference from the live book opens a case');
 // its own movements are untouched, and a right count opens nothing
 let m4=await open();await collect(m4,50,3);assert.equal(await exp(m4),100);await close(m4,{'100':1});assert.equal(await kase(m4),null);
 // 2) a stale opening from any other cause is put right at the close
 let m5=await open();await owner('update clinic_finance.shifts set opening_book=900 where id=$1',[m5]);await close(m5,{'100':1});assert.equal(await kase(m5),null);assert.equal(await exp(m5),100);
 assert.equal((await owner("select 1 from clinic_finance.audit where action='safe_opening_aligned' and entity_id=$1",[m5])).length,1);
 // a late entry on a DRAWER moves nothing: the next cashier never owes it
 await as(5);await treasury('end_shift',{shift_id:s2,counts:{'1':0},note:'الدرج فاضي'});const s4=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 {const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('treasury_binding',$1,'ربط',$2,$3) returning id",[key(),s2,id(5)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',70,0),($1,'4110',0,70)",[e]);}
assert.equal(await exp(s4),0,'a drawer does not inherit');
 // 3) hand-overs: above the book → refused with the figures, end of shift too, nothing half-done; with a reason → accepted with its difference
 await as(4);await assert.rejects(()=>ph('request',{from_shift:s1,to_shift:sm,end_shift:true,counts:{'100':1}}),/حسب الدفاتر.*زيادة 100/);
 await assert.rejects(()=>treasury('end_shift',{shift_id:s1,counts:{'100':1}}),/اتسلّم قبل كده/);
 {const r=await one('select status,ended_at from clinic_finance.shifts where id=$1',[s1]);assert.equal(r.status,'open');assert.equal(r.ended_at,null,'the shift is still open after the refusal');}
 await collect(s1,40,4);await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'20':2}});assert.equal(Number(h.amount),40,'the exact amount needs no reason');
 await as(6);await ph('accept',{id:h.id,counted:40});await collect(s1,40,4);
 await as(4);{const r=await treasury('end_shift',{shift_id:s1,counts:{'50':1},note:'تحصيل لسه ما اتسجلش'});assert.equal(r.status,'awaiting_receipt');}
 {const r=await one("select amount,expected_amount,difference from clinic_finance.treasury_transfers where from_shift=$1 and status='pending'",[s1]);assert.deepEqual([r.amount,r.expected_amount,r.difference].map(Number),[50,40,10]);}
 // an earlier shift's undecided surplus leaves the DRAWER's book 10 low; the next cashier is compared with her own shift only
 {const m6=await open(),tr=await one("select id from clinic_finance.treasury_transfers where from_shift=$1 and status='pending'",[s1]);await as(3);await treasury('transfer_review',{id:tr.id,approve:true,note:'عدّيت واستلمت'});
  assert.equal(await kase(s1),10,'the surplus waits, undecided');assert.equal(Number((await one('select clinic_finance.treasury_balance($1) v',[r1.id])).v),-10);
  await owner("update clinic_finance.shifts set status='reviewed' where id=$1",[s1]);
  await as(4);const n=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(n,150,4);assert.equal(Number((await one('select clinic_finance.treasury_balance($1) v',[r1.id])).v),140,'the drawer book is short');assert.equal(await av(n),150,'her own shift is not');
  /*MID*/
  await as(4);await assert.rejects(()=>treasury('end_shift',{shift_id:n,counts:{'50':3,'20':1}}),/الدرج فيه 150.*زيادة 20/);
  const e=await treasury('end_shift',{shift_id:n,counts:{'50':3}});assert.equal(e.status,'awaiting_receipt','no question for money with a receipt');
  assert.equal(Number((await one("select difference d from clinic_finance.treasury_transfers where from_shift=$1 and status='pending'",[n])).d),0);}
 // a shortage needs no reason here (it has its own path)
 await collect(s4,30,5);await as(5);{const r=await treasury('end_shift',{shift_id:s4,counts:{'20':1}});assert.equal(r.status,'awaiting_receipt');}
 assert.equal(Number((await one('select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines')).t),0,'balanced');
 for(const f of ['carries_cash(uuid)','safe_book_follow()','safe_close_align()','safe_close_case()','handover_expected()'])assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') g",['clinic_finance.'+f])).g,false,f);
 // exact rollback, then the live file as sent
 await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback');
 await db.exec("create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz)");
 await db.exec('alter table public.admins alter column id set default gen_random_uuid(), add column if not exists user_id uuid, add column if not exists email text, add column if not exists active boolean default true;create table clinic_finance.platform_custody(register_id uuid primary key,holder_id uuid not null,start_date date not null,active boolean not null default true,updated_by uuid,updated_at timestamptz default now())');
 {const out=(await db.exec(L.replace(/\nrollback;\s*$/,'\n'))).pop().rows;await db.exec('rollback');for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);assert.equal(out.length,11);}
 console.log('PASS safe live book: a settlement on an earlier safe shift moves the open one; every count that differs from the live book opens a case; stale openings put right at the close; drawers inherit nothing; a counted hand-over above the drawer needs a reason (end of shift too); exact rollback; live file runs');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
