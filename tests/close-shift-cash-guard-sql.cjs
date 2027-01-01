// ci:fast
// 20261218140000 (F1, owner 2026-12-18): a collection drawer holding cash cannot be plain-closed — the cash goes out through «سلّم».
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
 await db.exec('reset role');const before=(await db.query("select pg_get_functiondef('public.clinic_finance_close_shift(uuid,jsonb,text)'::regprocedure) d")).rows[0].d;
 const M=mig('20261218140000');
 {const T=fs.readFileSync('tests/close-shift-cash-guard-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const close=(s,counts)=>call('clinic_finance_close_shift',[s,counts,'قفل']);
 // a drawer with 300 cash → a plain close is refused, the shift stays open
 await collect(s1,300,4);await as(4);
 await assert.rejects(()=>close(s1,{'100':3}),/في الدرج 300 ج كاش/);
 assert.equal((await owner('select status from clinic_finance.shifts where id=$1',[s1]))[0].status,'open');
 // the same drawer counted 0 is NOT blocked by the guard (it reaches the original close, which decides as before)
 await as(5);let err=null;try{await close(s2,{'100':0});}catch(e){err=e;}
 assert.ok(!err||!/في الدرج/.test(err.message),'a zero count is never refused by the guard: '+(err&&err.message));
 // the main treasury and platform custody are not guarded
 await owner("create table if not exists clinic_finance.platform_custody(register_id uuid primary key references clinic_finance.registers(id))");
 await owner('insert into clinic_finance.platform_custody(register_id) values($1)',[rm.id]);await collect(sm,50,6);await as(6);
 let e2=null;try{await close(sm,{'50':1});}catch(e){e2=e;}assert.ok(!e2||!/في الدرج/.test(e2.message),'platform custody not guarded');
 // exact rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261218140000_close_shift_cash_guard.rollback.sql','utf8'));
 assert.equal((await db.query("select pg_get_functiondef('public.clinic_finance_close_shift(uuid,jsonb,text)'::regprocedure) d")).rows[0].d,before,'exact body back');
 assert.equal((await db.query("select to_regprocedure('clinic_finance.close_shift_before_cash_guard(uuid,jsonb,text)') r")).rows[0].r,null);
 console.log('PASS close-shift cash guard: a drawer with cash cannot be plain-closed (stays open), a 0 count passes to the old close, platform custody untouched, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
