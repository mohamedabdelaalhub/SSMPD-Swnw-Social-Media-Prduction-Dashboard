// ci:fast
// docs/ops/2026-12-18-finance-cutover-close.sql + -reverse.sql (owner 2026-12-18 «موافق على الإقفال التجريبي باقتراحاتك»): no delete —
// every register / account to 0 by entries except the kept real balances, shifts + pending items closed; the reverse brings everything back.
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
 {await db.exec('reset role');for(const n of ['20261124190000','20261206300000','20261206610000'])await db.exec(mig(n));}
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const book=async r=>Number((await owner('select clinic_finance.treasury_balance($1) b',[r]))[0].b);
 const bal=async a=>Number((await owner('select coalesce(sum(debit-credit),0) b from clinic_finance.lines where account=$1',[a]))[0].b);
 const trial=async()=>Number((await owner('select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines'))[0].t);
 const plain=async(acct1,acct2,amt)=>{const e=(await owner("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('fixture',gen_random_uuid(),'x',null,$1) returning id",[id(1)]))[0].id;
   await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,$2,$4,0),($1,$3,0,$4)",[e,acct1,acct2,amt]);};
 // trial activity: two drawers collect, one pending end-of-shift handover, a supplier opening, doctor dues, a bank receipt
 await collect(s1,500,4);await collect(s2,300,5);await collect(sm,200,6);
 await as(5);const h=await ph('request',{from_shift:s2,to_shift:sm,end_shift:true,counts:{'100':3}});
 await plain('3199','2111',26507);await plain('5111','2120',1000);await plain('1112','4110',300);
 const before={r1:await book(r1.id),r2:await book(r2.id),rm:await book(rm.id),a2111:await bal('2111'),a2120:await bal('2120'),a1112:await bal('1112'),a4110:await bal('4110'),a3199:await bal('3199')};
 assert.equal(await trial(),0);assert.ok(before.r1===500&&before.r2===300&&before.rm===200,JSON.stringify(before));
 await db.exec('reset role');
 const C=fs.readFileSync('docs/ops/2026-12-18-finance-cutover-close.sql','utf8'),R=fs.readFileSync('docs/ops/2026-12-18-finance-cutover-reverse.sql','utf8');
 assert.match(C,/\nrollback;[^\n]*\n?$/);assert.match(R,/\nrollback;[^\n]*\n?$/);
 const commit=x=>x.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n');
 await db.exec(C);assert.equal(await book(r1.id),500,'dry-run changes nothing');assert.equal((await owner('select status from clinic_finance.peer_handovers where id=$1',[h.id]))[0].status,'pending');
 await db.exec(commit(C));
 for(const r of [r1,r2,rm,main])assert.equal(await book(r.id),0,'register book 0');
 assert.equal(await trial(),0,'trial balance 0');
 assert.equal(await bal('2111'),-26507,'El-Sawy kept');assert.equal(await bal('2120'),-1000,'doctor dues kept (switch on)');
 assert.equal(await bal('1112'),0);assert.equal(await bal('4110'),0);assert.equal(await bal('5111'),0);
 assert.equal(await bal('3199'),27507,'3199 holds exactly the kept balances');
 assert.equal(Number((await owner("select count(*) n from clinic_finance.shifts where status<>'reviewed'"))[0].n),0,'no open shift');
 assert.equal((await owner('select status from clinic_finance.peer_handovers where id=$1',[h.id]))[0].status,'cancelled','pending handover closed');
 await assert.rejects(()=>db.exec(commit(C)),/الإقفال اتعمل قبل كده/);await db.exec('rollback');
 await db.exec(R);assert.equal(await book(r1.id),0,'reverse dry-run changes nothing');
 await db.exec(commit(R));
 assert.equal(await book(r1.id),500);assert.equal(await book(r2.id),300);assert.equal(await book(rm.id),200);
 for(const [k,a] of [['a2111','2111'],['a2120','2120'],['a1112','1112'],['a4110','4110'],['a3199','3199']])assert.equal(await bal(a),before[k],a+' back');
 assert.equal(await trial(),0);
 assert.equal((await owner('select status from clinic_finance.peer_handovers where id=$1',[h.id]))[0].status,'pending','handover pending again');
 assert.equal((await owner('select status from clinic_finance.shifts where id=$1',[s1]))[0].status,'open','shift open again');
 await assert.rejects(()=>db.exec(commit(R)),/اترجع قبل كده/);await db.exec('rollback');
 console.log('PASS finance cut-over close: dry-run no-op, every register 0, trial 0, kept 2111/2120 only, shifts closed, pending closed, run-once; reverse restores books/accounts/rows, run-once');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
