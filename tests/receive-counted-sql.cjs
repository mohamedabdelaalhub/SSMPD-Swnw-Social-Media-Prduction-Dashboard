// ci:fast
// 20261218180000 (P2, owner-approved cashier-flow plan 2026-12-18): the receiver confirms what she counted (equal / different + note / 0).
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
 await db.exec('reset role');await db.exec(mig('20261213920000'));
 for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000'])await db.exec(mig(n));
 const before=(await db.query("select pg_get_functiondef('public.clinic_finance_peer_handover(text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 const M=mig('20261218180000');
 {const T=fs.readFileSync('tests/receive-counted-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const av=async s=>Number((await owner('select clinic_finance.shift_available($1) a',[s]))[0].a);
 const cash=async s=>Number((await owner('select clinic_finance.shift_cash($1) c',[s]))[0].c);
 const row=async id_=>(await owner('select amount,sent_amount,difference,receiver_note,status from clinic_finance.peer_handovers where id=$1',[id_]))[0];
 // inbox carries the caps flag
 await as(6);{const c=(await ph('inbox',{},null)).caps;assert.equal(c.accept_counted,true);assert.equal(c.blind_receipt,true);}
 // 1) Mariam receives 950 of a counted 1000 → both sides move by 950; the 50 is the giver's difference on that handover
 await collect(s1,1000,4);await as(4);let h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'200':5}});
 const sm0=await cash(sm);
 // blind receipt: her inbox row has no amount
 await as(6);{const ib=await ph('inbox',{},null);const r=ib.incoming.find(x=>x.id===h.id);assert.ok(r&&!('amount' in r)&&!('counts' in r),'no sent amount for the receiver');assert.equal(r.to_intermediate,true,'to the intermediate');assert.ok(r.to_register_id);}
 await as(5);await assert.rejects(()=>ph('accept',{id:h.id,counted:950}),/مش ليك/);
 await as(6);{const a=await ph('accept',{id:h.id,counted:950});assert.ok(!('amount' in a)&&!('difference' in a)&&!('sent_amount' in a),'her answer says nothing about a difference');}
 {const r=await row(h.id);assert.equal(r.status,'accepted');assert.equal(Number(r.amount),950);assert.equal(Number(r.sent_amount),1000);assert.equal(Number(r.difference),-50);assert.equal(r.receiver_note,null,'no note demanded');}
 assert.equal(await cash(sm)-sm0,950,'the receiver holds what arrived');assert.equal(await av(s1),0,'the giver owes nothing more');
 // 2) «استلمت 0» on a mid-shift handover: no ledger line, the whole amount is the giver's difference
 await collect(s1,100,4);await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'100':1}});
 const n0=Number((await owner('select count(*) n from clinic_finance.lines'))[0].n);
 await as(6);await ph('accept',{id:h.id,counted:0});
 assert.equal(Number((await owner('select count(*) n from clinic_finance.lines'))[0].n),n0,'no ledger line');
 {const r=await row(h.id);assert.equal(Number(r.amount),0);assert.equal(Number(r.difference),-100);}
 assert.equal(await av(s1),0);
 // 3) end of shift, received 280 of 300 → the giver's case is −20 (its end_counted becomes the received count)
 await collect(s2,300,5);await as(5);h=await ph('request',{from_shift:s2,to_shift:sm,end_shift:true,counts:{'100':3}});
 await as(6);await ph('accept',{id:h.id,counted:280,note:'ورقة مقطوعة'});
 assert.equal(Number((await owner('select difference d from clinic_finance.cash_cases where shift_id=$1',[s2]))[0].d),-20);
 assert.equal((await owner('select status from clinic_finance.cash_cases where shift_id=$1',[s2]))[0].status,'recorded','the −20 case waits for its own review (the shift itself closes on receipt, as in 20261218020000)');
 // 4) equal receipt unchanged
 await collect(s1,70,4);await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,amount:70});await as(6);await ph('accept',{id:h.id,counted:70});
 {const r=await row(h.id);assert.equal(r.sent_amount,null);assert.equal(Number(r.difference),0);}
 assert.equal(Number((await owner('select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines'))[0].t),0,'ledger balanced');
 // rollback refused while a mid-shift 0 handover exists
 await db.exec('reset role');await assert.rejects(()=>db.exec(fs.readFileSync('supabase/rollbacks/20261218180000_receive_counted.rollback.sql','utf8')),/بصفر/);await db.exec('rollback');
 // the live dry-run fixture itself runs here (real roles: the receiver is impersonated with set local role authenticated)
 {await db.exec('reset role');const T=fs.readFileSync('tests/receive-counted-live-rollback.sql','utf8');
  // like live: the receiver is found from the JWT sub (admins.user_id), not from the harness's test.admin
  await db.exec(`alter table admins add column if not exists user_id uuid;select set_config('test.admin','',false);
   create or replace function my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $q$
    select coalesce(nullif(current_setting('test.admin',true),'')::uuid, (select a.id from public.admins a where a.user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and a.active))$q$;`);
  await owner("insert into admins(id,name,role,user_id) values($1,'Giver Live','reception',$1),($2,'Receiver Live','reception',$2)",[id(7),id(8)]);
  await db.exec("do $$ begin if to_regclass('clinic_finance.platform_custody') is null then create table clinic_finance.platform_custody(register_id uuid); end if; end $$");
  await as(1);await chart('account_create',{code:'0101010105',name:'درج 05',kind:'asset',parent_code:'01010101'});await chart('account_create',{code:'0101010106',name:'درج 06',kind:'asset',parent_code:'01010101'});
  await treasury('register_save',{name:'aa live giver',treasury_kind:'collection',account_code:'0101010105',assigned_to:id(7),parent_register_id:main.id});
  await treasury('register_save',{name:'ab live receiver',treasury_kind:'collection',account_code:'0101010106',assigned_to:id(8),parent_register_id:main.id});
  await db.exec('reset role');await db.query("select set_config('test.admin','',false)");await db.exec('begin');
  await db.exec(T.split('\n').slice(0,T.split('\n').findIndex(l=>l.startsWith('create temp table t_res'))+1).filter(l=>!/^begin;|^set local lock/.test(l)).join('\n'));
  await db.exec(T.split('-- <<< body <<<\n')[1].split('\nselect step,')[0]);
  const res=(await db.query("select step, ok, detail from t_res order by step")).rows;await db.exec('rollback');
  for(const r of res)assert.ok(r.ok,'live fixture step '+r.step+': '+r.detail);assert.ok(res.length>=4,'all live steps ran');}
 assert.ok(before.length>0);
 console.log('PASS receive counted: caps + blind receipt (no amount for the receiver, silent difference, note optional), only the receiver, both sides move by what arrived, the difference lands on the giver handover, «استلمت 0» mid-shift without a ledger line, end-of-shift case = received count, equal receipt unchanged, rollback guarded');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
