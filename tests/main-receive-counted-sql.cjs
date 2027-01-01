// ci:fast
// 20261218220000 (P4, owner-approved cashier-flow plan 2026-12-18): the main custodian confirms what he counted on a handover to the main
// (equal / different / 0) — blind for him; the difference lands on the giver's handover; pending vouchers / cash settlements hold a shift.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;
 create table if not exists clinic_finance.cash_vouchers(id uuid primary key default gen_random_uuid(),shift_id uuid,status text not null default 'pending');
 create table if not exists clinic_finance.month_end_parties(key text primary key,direction text);insert into clinic_finance.month_end_parties values('vezeeta','payable');
 create table if not exists clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),party text default 'vezeeta',month date,amount numeric,method text,shift_id uuid,reference text,created_by uuid,token uuid,status text not null default 'pending');
 -- the three reads stand in with their LIVE signatures and the shapes the wrappers touch (holder.mine + pending[].amount, handovers[].id/amount)
 create function public.clinic_finance_main_custody(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
 declare s clinic_finance.shifts%rowtype; begin
  select * into s from clinic_finance.shifts where is_main and status='open' order by opened_at desc limit 1;
  return jsonb_build_object('configured',true,'holder',jsonb_build_object('mine',s.cashier_id=public.my_admin_id()),
   'pending',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'amount',t.amount)) from clinic_finance.treasury_transfers t where t.status='pending'),'[]'::jsonb)); end $$;
 create function public.clinic_finance_main_count_status() returns jsonb language sql stable security definer as $$select jsonb_build_object('configured',true)$$;
 create function public.clinic_review_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('handovers',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'amount',t.amount,'rpc','clinic_finance_treasury_command','action','transfer_review')) from clinic_finance.treasury_transfers t where t.status='pending'),'[]'::jsonb)) $$;
 grant execute on function public.clinic_finance_main_custody(text,jsonb,uuid), public.clinic_finance_main_count_status(), public.clinic_review_inbox() to authenticated;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception')",[id(5)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'mahmoud',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_main_open on clinic_finance.shifts(register_id) where status='open' and is_main;
   create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261218180000','20261218270000'])await db.exec(mig(n));
 // the main custodian (FM) opens the main shift in his name
 await as(3);const sm=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,$3,0) returning id",[main.id,id(3),key()]))[0].id;
 const fnames=['public.clinic_finance_treasury_command(text,jsonb,uuid)','public.clinic_finance_main_custody(text,jsonb,uuid)','public.clinic_finance_main_count_status()','public.clinic_review_inbox()','clinic_finance.has_pending_shift(uuid)'];
 const defs=async()=>{await db.exec('reset role');return (await db.query('select '+fnames.map((f,i)=>`pg_get_functiondef('${f}'::regprocedure) f${i}`).join(','))).rows[0];};
 const before=await defs();
 const M=mig('20261218220000');
 {const T=fs.readFileSync('tests/main-receive-counted-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 const n=async(q,a)=>Number(Object.values((await owner(q,a))[0])[0]);
 const cash=s=>n('select clinic_finance.shift_cash($1) c',[s]),av=s=>n('select clinic_finance.shift_available($1) a',[s]);
 const tc=(a,p)=>call('clinic_finance_treasury_command',[a,p,key()]);
 const send=async(amt)=>{await as(4);return tc('transfer_request',{from_shift:s1,to_register:main.id,amount:amt,reason:'تسليم للرئيسية',reference:'R-'+key().slice(-6)});};
 await collect(s1,1000,4);
 // 1) blind for the receiver: his inbox row and his custody card carry no amount; a reviewer who is NOT the holder still sees it
 const t1=await send(300);
 await as(3);{const ib=await call('clinic_review_inbox',[]);const r=ib.handovers.find(h=>h.id===t1.id);assert.ok(r&&!('amount' in r)&&r.blind_receipt,'inbox row blind: '+JSON.stringify(r));assert.equal(ib.handover_caps.blind_receipt,true);}
 await as(3);{const c=await call('clinic_finance_main_custody',['status',{},null]);assert.ok(c.pending.length&&c.pending.every(p=>!('amount' in p)),'custody card blind');assert.equal(c.caps.accept_counted,true);}
 await as(1);{const ib=await call('clinic_review_inbox',[]);assert.equal(Number(ib.handovers.find(h=>h.id===t1.id).amount),300,'a reviewer who does not receive keeps the amount');}
 assert.equal((await call('clinic_finance_main_count_status',[])).caps.blind_receipt,true);
 // 2) counted less (290): both sides move by 290; the giver's handover difference −10; the answer tells him nothing
 await as(3);{const r=await tc('transfer_review',{id:t1.id,approve:true,counted:290});assert.ok(!('amount' in r)&&!('difference' in r)&&!('sent_amount' in r),'blind answer '+JSON.stringify(r));}
 {const r=(await owner('select amount,sent_amount,difference,status,receiver_note from clinic_finance.treasury_transfers where id=$1',[t1.id]))[0];
  assert.equal(r.status,'approved');assert.equal(Number(r.amount),290);assert.equal(Number(r.sent_amount),300);assert.equal(Number(r.difference),-10);}
 assert.equal(await cash(sm),290,'main got what arrived');assert.equal(await cash(s1),710,'giver book −290');assert.equal(await av(s1),700,'available = 1000 − 300 sent (the 10 is his shortage on that handover)');
 // 3) counted more (surplus 25 on 100) and «استلمت 0» (on 50)
 const t2=await send(100);await as(3);await tc('transfer_review',{id:t2.id,approve:true,counted:125});
 assert.equal(Number((await owner('select difference d from clinic_finance.treasury_transfers where id=$1',[t2.id]))[0].d),25);assert.equal(await cash(sm),415);
 const t3=await send(50);await as(3);await tc('transfer_review',{id:t3.id,approve:true,counted:0,note:''});
 {const r=(await owner('select amount,sent_amount,difference,status from clinic_finance.treasury_transfers where id=$1',[t3.id]))[0];assert.equal(r.status,'approved');assert.equal(Number(r.amount),0);assert.equal(Number(r.difference),-50);}
 assert.equal(await cash(sm),415,'nothing arrived');assert.equal(await av(s1),550,'what he really still holds: 1000 − 300 − 100 − 50 sent');
 // 4) END of shift: he counts 535 of 550 (−15), the custodian counts 530 (−5 more) → ONE case = −10 +25 −50 −15 −5 = −55
 await as(4);const e=await tc('end_shift',{shift_id:s1,counts:{'5':107}});
 await as(3);await tc('transfer_review',{id:e.transfer_id,approve:true,counted:530});
 {const s=(await owner('select status,end_counted from clinic_finance.shifts where id=$1',[s1]))[0];assert.equal(s.status,'reviewed');assert.equal(Number(s.end_counted),530);}
 assert.equal(await n('select difference d from clinic_finance.cash_cases where shift_id=$1',[s1]),-55,'one case per shift = Σ handover differences');
 // 5) the old button (no counted) still works exactly as before
 await collect(s2,80,5);await as(5);const t5=await tc('transfer_request',{from_shift:s2,to_register:main.id,amount:80,reason:'تسليم',reference:'R-old'});
 await as(3);{const r=await tc('transfer_review',{id:t5.id,approve:true,note:'استلمت المبلغ'});assert.equal(r.status,'approved');}
 assert.equal(await cash(sm),1025,'415 + 530 + 80');
 // 6) T4/T5: a pending voucher / cash settlement holds the shift
 assert.equal((await owner('select clinic_finance.has_pending_shift($1) h',[sm]))[0].h,false);
 await owner("insert into clinic_finance.cash_vouchers(shift_id) values($1)",[sm]);assert.equal((await owner('select clinic_finance.has_pending_shift($1) h',[sm]))[0].h,true);
 await owner("update clinic_finance.cash_vouchers set status='approved'");await owner("insert into clinic_finance.month_end_settlements(amount,method,shift_id) values(10,'bank',$1)",[sm]);
 assert.equal((await owner('select clinic_finance.has_pending_shift($1) h',[sm]))[0].h,false,'a bank settlement does not hold the cash shift');
 await owner("insert into clinic_finance.month_end_settlements(amount,method,shift_id) values(10,'cash',$1)",[sm]);assert.equal((await owner('select clinic_finance.has_pending_shift($1) h',[sm]))[0].h,true);
 assert.equal(await n('select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines'),0,'ledger balanced');
 assert.equal(await n("select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines where account='1119'"),0,'nothing stuck in 1119');
 // the live dry-run fixture itself (claims only, the custodian is found from the JWT sub)
 {await db.exec('reset role');const T=fs.readFileSync('tests/main-receive-counted-live-rollback.sql','utf8');
  await db.exec(`alter table admins add column if not exists user_id uuid;select set_config('test.admin','',false);
   create or replace function my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $q$
    select coalesce(nullif(current_setting('test.admin',true),'')::uuid, (select a.id from public.admins a where a.user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and a.active))$q$;`);
  await owner("update admins set user_id=id where id=$1",[id(3)]);
  await owner("insert into admins(id,name,role,user_id) values($1,'Live A','reception',$1)",[id(7)]);
  await db.exec("do $$ begin if to_regclass('clinic_finance.platform_custody') is null then create table clinic_finance.platform_custody(register_id uuid); end if; end $$");
  await as(1);await chart('account_create',{code:'0101010105',name:'درج 05',kind:'asset',parent_code:'01010101'});
  await treasury('register_save',{name:'aa live giver',treasury_kind:'collection',account_code:'0101010105',assigned_to:id(7),parent_register_id:main.id});
  await db.exec('reset role');await db.query("select set_config('test.admin','',false)");await db.exec('begin');
  await db.exec("create temp table t_res(step text, ok boolean, detail text) on commit drop;");
  await db.exec(T.split('-- <<< body <<<\n')[1].split('\nselect step,')[0]);
  const res=(await db.query("select step, ok, detail from t_res order by step")).rows;await db.exec('rollback');
  for(const r of res)assert.ok(r.ok,'live fixture step '+r.step+': '+r.detail);assert.equal(res.length,6,'all live steps ran: '+JSON.stringify(res));}
 // exact rollback (no «استلمت 0» rows may remain for the old check: the rollback refuses — shown first, then cleared for the test)
 await db.exec('reset role');await assert.rejects(()=>db.exec(fs.readFileSync('supabase/rollbacks/20261218220000_main_receive_counted.rollback.sql','utf8')),/استلمت 0/);await db.exec('rollback');
 await db.exec('alter table clinic_finance.treasury_transfers disable trigger user');await owner('update clinic_finance.treasury_transfers set amount=0.01 where amount=0');await db.exec('alter table clinic_finance.treasury_transfers enable trigger user');
 await db.exec(fs.readFileSync('supabase/rollbacks/20261218220000_main_receive_counted.rollback.sql','utf8'));
 const after=await defs();for(const k of Object.keys(before))assert.equal(after[k],before[k],'body back: '+fnames[Number(k.slice(1))]);
 console.log('PASS main receive counted: blind for the holder (inbox, custody card, answer) / reviewers keep amounts, less / more / 0 move both sides by what arrived, difference on the giver handover, end-of-shift case = Σ differences, old button unchanged, vouchers + cash settlements hold the shift (T4/T5), live fixture, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
