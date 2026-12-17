// ci:fast
// docs/ops/2026-12-18-close-main-shift.sql (owner 2026-12-18 «أقفلها»): clean close of the running main shift, refuses while anything waits on it.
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
 await owner("create table if not exists clinic_finance.platform_custody(register_id uuid primary key references clinic_finance.registers(id))");
 const st=async s=>(await owner('select status from clinic_finance.shifts where id=$1',[s]))[0].status;
 const book=async r=>Number((await owner('select clinic_finance.treasury_balance($1) b',[r]))[0].b);
 const commit=x=>x.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n');
 const M=fs.readFileSync('docs/ops/2026-12-18-close-main-shift.sql','utf8'),R=fs.readFileSync('docs/ops/2026-12-18-close-open-shifts-reverse.sql','utf8');
 // a running main shift holding 8,160 (fixture: guards off for the insert only)
 const g=(await owner("select tgname from pg_trigger where tgrelid='clinic_finance.shifts'::regclass and not tgisinternal")).map(r=>r.tgname);
 for(const t of g)await owner(`alter table clinic_finance.shifts disable trigger ${t}`);
 const ms=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,is_main) values($1,$2,gen_random_uuid(),8160,true) returning id",[main.id,id(3)]))[0].id;
 for(const t of g)await owner(`alter table clinic_finance.shifts enable trigger ${t}`);
 // a pending handover to the main treasury → refused
 await collect(s1,200,4);await as(4);
 const tr=await fin('treasury_command',['transfer_request',{from_shift:s1,to_register:main.id,amount:200,reason:'تسليم',reference:'T-1'},key()]);
 await db.exec('reset role');await assert.rejects(()=>db.exec(commit(M)),/مستنية على وردية الخزينة الرئيسية/);await db.exec('rollback');
 assert.equal(await st(ms),'open');
 await owner("update clinic_finance.treasury_transfers set status='rejected' where id=$1",[tr.id]);
 await db.exec('reset role');await db.exec(M);assert.equal(await st(ms),'open','dry-run changes nothing');
 const n0=Number((await owner('select count(*) n from clinic_finance.lines'))[0].n);
 await db.exec(commit(M));
 const r=(await owner('select status,end_counted,end_expected,review_note from clinic_finance.shifts where id=$1',[ms]))[0];
 assert.equal(r.status,'reviewed');assert.equal(Number(r.end_counted),8160);assert.equal(Number(r.end_expected),8160);assert.match(r.review_note,/قفل بأمر المالك/);
 assert.equal(Number((await owner('select count(*) n from clinic_finance.lines'))[0].n),n0,'no ledger line');
 assert.equal((await owner("select count(*) n from clinic_finance.shifts where register_id=$1 and status<>'reviewed'",[main.id]))[0].n,0);
 await db.exec('reset role');await db.exec(commit(R));assert.equal(await st(ms),'open','reverse reopens the main shift');
 console.log('PASS close main shift: refused while a transfer to main is pending, dry-run no-op, closed clean (counted = expected = 8,160, no ledger line), reverse reopens');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
