// ci:fast
// 20261218010000 (owner 2026-12-17 via main chat 10): a reception drawer's new shift opened while the previous end-of-shift handover was
// still waiting for «استلمت» copied that cash into opening_book (Zeina 5,710 owed twice). Reproduce on the old code, then: collection
// drawers open at 0, the later receipt does not bring the phantom back, main / platform custody unchanged, exact rollback.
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
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const cash=async s=>Number((await owner('select clinic_finance.shift_cash($1) c',[s]))[0].c);
 const ob=async s=>Number((await owner('select opening_book o from clinic_finance.shifts where id=$1',[s]))[0].o);
 const counts={'200':2,'100':1};   // 500
 // BEFORE the fix: Zeina's case — the drawer hands 500 to Mariam at the end of the shift; the next shift opens BEFORE Mariam presses «استلمت»
 await collect(s2,500,5);await as(5);let h=await ph('request',{from_shift:s2,to_shift:sm,end_shift:true,counts});assert.equal(h.status,'pending');
 await as(5);const bad=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 const badOpen=await ob(bad);
 await as(6);await ph('accept',{id:h.id,counted:500});
 const badCash=await cash(bad);
 console.log('before fix: opening',badOpen,'→ owed after receipt',badCash);
 assert.equal(badOpen,500,'reproduces the snapshot of the not-yet-received handover');assert.equal(badCash,500,'the phantom 500 stays owed');
 // the ops cleanup (docs/ops/2026-12-18-phantom-shift-openings.sql) on the phantom: dry-run rolls back, a COMMIT run zeroes it and keeps the old values
 {await owner("create table if not exists clinic_finance.platform_custody(register_id uuid primary key references clinic_finance.registers(id))");
  await db.exec('reset role');for(const n of ['20261124190000','20261206300000','20261206610000'])await db.exec(mig(n));
  // a phantom shortage case like the ones the owner's reviews opened: the shift ended with count 0, own difference 0, case -500
  await owner("update clinic_finance.shifts set ended_at=now(),end_counted=0,end_expected=500 where id=$1",[bad]);
  await owner('alter table clinic_finance.cash_cases disable trigger cash_case_new_difference');
  const cs=(await owner('insert into clinic_finance.cash_cases(shift_id,difference) values($1,-500) returning id',[bad]))[0].id;
  await owner('alter table clinic_finance.cash_cases enable trigger cash_case_new_difference');
  const O=fs.readFileSync('docs/ops/2026-12-18-phantom-shift-openings.sql','utf8');assert.match(O,/\nrollback;[^\n]*\n?$/);
  // a LEGITIMATE carry the count already matched (old difference 0) must be kept, not turned into a fake +300
  // a reviewed drawer shift with a real −50 count difference and an open cash case on it → «ننضف العجز»: case closed, stored diff 0
  const dsh=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,status,ended_at,end_counted,end_expected,counted) values($1,$2,gen_random_uuid(),0,'reviewed',now(),100,150,100) returning id",[r2.id,id(5)]))[0].id;
  await owner('alter table clinic_finance.cash_cases disable trigger cash_case_new_difference');
  const dcs=(await owner('insert into clinic_finance.cash_cases(shift_id,difference) values($1,-50) returning id',[dsh]))[0].id;
  await owner('alter table clinic_finance.cash_cases enable trigger cash_case_new_difference');
  // a shortage already referred «على الموظف» is a DEBT → the owner: «المديونيات تفضل» — untouched
  const esh=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,status,ended_at,end_counted,end_expected,counted) values($1,$2,gen_random_uuid(),0,'reviewed',now(),10,40,10) returning id",[r1.id,id(4)]))[0].id;
  await owner('alter table clinic_finance.cash_cases disable trigger cash_case_new_difference');
  const ecs=(await owner("insert into clinic_finance.cash_cases(shift_id,difference,status,responsibility,responsible_id,decision) values($1,-30,'responsibility','employee',$2,'refer_management') returning id",[esh,id(4)]))[0].id;
  await owner('alter table clinic_finance.cash_cases enable trigger cash_case_new_difference');
  const legit=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,status,ended_at,end_counted,end_expected,counted) values($1,$2,gen_random_uuid(),300,'reviewed',now(),300,300,300) returning id",[r1.id,id(4)]))[0].id;
  // step 5: two reviewed drawers with opposite old residues (+70 / −70) — zeroed against each other through 1119, nothing else touched
  const rv=async(reg,who,amt)=>{const sh=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,status,ended_at,end_counted,end_expected,counted) values($1,$2,gen_random_uuid(),0,'reviewed',null,0,0,0) returning id",[reg,who]))[0].id;
    const e=(await owner("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('fixture',gen_random_uuid(),'old residue',$1,$2) returning id",[sh,who]))[0].id;
    if(amt)await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);return sh;};
  const endIt=sh=>owner("update clinic_finance.shifts set ended_at=now() where id=$1",[sh]);
  const ra=await rv(r1.id,id(4),70);const rb2=await rv(rm.id,id(6),0);
  {const e=(await owner("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('treasury_transfer_out',gen_random_uuid(),'old residue',$1,$2) returning id",[rb2,id(6)]))[0].id;
   await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'4110',70,0),($1,'1111',0,70)",[e]);}
  await endIt(ra);await endIt(rb2);
  const bookOf=async reg=>Number((await owner("select clinic_finance.treasury_balance($1) b",[reg]))[0].b);
  const owedOf=async reg=>Number((await owner("select coalesce(sum(clinic_finance.shift_cash(id)),0) o from clinic_finance.shifts where register_id=$1 and status<>'reviewed'",[reg]))[0].o);
  const res1=await bookOf(r1.id)-await owedOf(r1.id), resm=await bookOf(rm.id)-await owedOf(rm.id);
  await db.exec('reset role');await db.exec(O);assert.equal(await ob(bad),500,'dry-run changes nothing');
  await db.exec(O.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n'));assert.equal(await ob(bad),0);assert.equal(await cash(bad),0,'the phantom is gone');
  const o=(await owner('select old_opening,old_shift_cash,new_shift_cash from clinic_finance.ops_phantom_opening_20261218 where shift_id=$1',[bad]))[0];
  assert.equal(Number(o.old_opening),500);assert.equal(Number(o.old_shift_cash),500);assert.equal(Number(o.new_shift_cash),0);
  assert.equal(await ob(legit),300,'a carry the count matched is kept');
  assert.equal(await bookOf(r1.id)-await owedOf(r1.id),0,'r1 residue zeroed');assert.equal(await bookOf(rm.id)-await owedOf(rm.id),0,'rm residue zeroed');
  assert.ok(res1!==0||resm!==0,'there was a residue to zero');
  assert.equal(Number((await owner("select coalesce(sum(l.debit-l.credit),0) n from clinic_finance.lines l where l.account='1119'"))[0].n),Number((await owner("select coalesce(sum(l.debit-l.credit),0) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where l.account='1119' and e.description not like 'خطأ في النظام — تصفير الخزن%'"))[0].n),'step 5 nets to 0 on 1119');
  assert.equal(Number((await owner("select count(*) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.description like 'خطأ في النظام — تصفير الخزن%' and l.account not in ('1119','1111','0101010102','0101010103','0101010104')"))[0].n),0,'no revenue / expense / main line');
  const cc=(await owner('select status,carried_duplicate,difference,original_difference from clinic_finance.cash_cases where id=$1',[cs]))[0];
  assert.equal(cc.status,'decided');assert.equal(cc.carried_duplicate,true);assert.equal(Number(cc.original_difference),-500,'the phantom shortage is closed, nobody charged');
  const n1=(await owner("select count(*) n from clinic_finance.cash_case_fixes"))[0].n;await db.exec('reset role');await db.exec(O.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n'));
  assert.equal((await owner("select count(*) n from clinic_finance.cash_case_fixes"))[0].n,n1,'a second run changes nothing');
  {const d=(await owner('select status,decision_note from clinic_finance.cash_cases where id=$1',[dcs]))[0];assert.equal(d.status,'decided','open cash case closed');assert.match(d.decision_note,/تنضيف بأمر المالك/);
   assert.equal(Number((await owner('select end_expected e from clinic_finance.shifts where id=$1',[dsh]))[0].e),100,'stored difference → 0');
   assert.equal((await owner('select status from clinic_finance.cash_cases where id=$1',[ecs]))[0].status,'responsibility','employee debt case untouched');
   assert.equal(Number((await owner('select difference d from clinic_finance.cash_cases where id=$1',[ecs]))[0].d),-30,'its amount untouched too');
   assert.equal(Number((await owner('select end_expected e from clinic_finance.shifts where id=$1',[esh]))[0].e),40,'its difference stays');
   assert.equal(Number((await owner("select count(*) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.description like 'خطأ في النظام — تنضيف%' and l.account not in ('1119','1111','0101010102','0101010103','0101010104')"))[0].n),0,'no P&L line (debts switch off)');}
  // the reverse brings everything back
  {const RV=fs.readFileSync('docs/ops/2026-12-18-phantom-shift-openings-reverse.sql','utf8');assert.match(RV,/\nrollback;[^\n]*\n?$/);
   await db.exec('reset role');await db.exec(RV);assert.equal(await ob(bad),0,'reverse dry-run changes nothing');
   await db.exec(RV.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n'));
   assert.equal(await ob(bad),500,'opening back');assert.equal(Number((await owner('select end_expected e from clinic_finance.shifts where id=$1',[dsh]))[0].e),150,'stored expected back');
   assert.notEqual((await owner('select status from clinic_finance.cash_cases where id=$1',[dcs]))[0].status,'decided','case open again');
   assert.equal(Number((await owner('select difference d from clinic_finance.cash_cases where id=$1',[cs]))[0].d),-500,'step-4 case back');
   assert.equal(await bookOf(r1.id)-await owedOf(r1.id),res1,'step-5 residue back');
   await assert.rejects(()=>db.exec(RV.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n')),/اترجع قبل كده/);await db.exec('rollback');}}
 // close the bad shift out of the way (fixture only)
 try{await owner("update clinic_finance.shifts set status='reviewed',ended_at=now() where id=$1",[bad]);}catch(e){console.error('UPD',e.message);throw e;}
 // apply the fix
 await db.exec('reset role');const M=mig('20261218010000');
 {const T=fs.readFileSync('tests/shift-opening-zero-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const M2=mig('20261218020000');
 {const T=fs.readFileSync('tests/shift-auto-review-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M2.split('\nbegin;\n')[1].split('\ncommit;')[0],'auto-review live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M2);await assert.rejects(()=>db.exec(M2),/تم تطبيق/);await db.exec('rollback');
 // the same story again on drawer r1: collect 300, end-of-shift handover pending, next shift opens before the receipt
 await collect(s1,300,4);await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,end_shift:true,counts:{'100':3}});
 await as(4);const good=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);
 assert.equal(await ob(good),0,'a collection drawer opens at 0');assert.equal(await cash(good),0);
 await as(6);await ph('accept',{id:h.id,counted:300});
 assert.equal(await cash(good),0,'after the receipt the new shift still owes nothing');
 {const r=(await owner('select status,reviewed_by,review_note from clinic_finance.shifts where id=$1',[s1]))[0];
  assert.equal(r.status,'reviewed','the handed shift is closed the moment its receipt is confirmed');assert.equal(r.reviewed_by,id(6),'closed by the receiver, not the cashier');
  assert.match(r.review_note,/تلقائي بعد الاستلام/);
  assert.equal((await owner("select count(*) n from clinic_finance.audit where action='shift_reviewed' and entity_id=$1 and (detail->>'auto')='true'",[s1]))[0].n,1,'audited like a manual review');}
 // a mid-shift handover (not the end) never closes the shift
 await collect(good,40,4);await as(4);let hm=await ph('request',{from_shift:good,to_shift:sm,amount:40});await as(6);await ph('accept',{id:hm.id,counted:40});
 assert.equal((await owner('select status from clinic_finance.shifts where id=$1',[good]))[0].status,'open');
 assert.equal(await cash(sm),840,'the receiver holds both end handovers + the mid-shift 40');
 // the new shift's own collection is all it owes
 await collect(good,120,4);assert.equal(await cash(good),120,'own collections only (40 in, 40 handed, 120 in)');
 // the main treasury still carries its book (not a collection register)
 const guards=(await owner("select tgname from pg_trigger where tgrelid='clinic_finance.shifts'::regclass and not tgisinternal and tgname<>'ab_shift_opening_zero'")).map(r=>r.tgname);
 for(const g of guards)await owner(`alter table clinic_finance.shifts disable trigger ${g}`);
 await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,is_main) values($1,$2,gen_random_uuid(),777,true)",[main.id,id(3)]);
 assert.equal(Number((await owner("select opening_book o from clinic_finance.shifts where register_id=$1 and opening_book=777",[main.id]))[0].o),777,'main keeps its opening');
 // a platform custody register keeps its carry (its holder holds money across shifts by design)
 await owner("create table if not exists clinic_finance.platform_custody(register_id uuid primary key references clinic_finance.registers(id))");
 await owner("insert into clinic_finance.platform_custody(register_id) values($1)",[r2.id]);
 const pc=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,gen_random_uuid(),55) returning id",[r2.id,id(1)]))[0].id;
 assert.equal(await ob(pc),55,'platform custody keeps its opening');
 await owner("update clinic_finance.shifts set status='reviewed',ended_at=now() where id=$1",[pc]);
 for(const g of guards)await owner(`alter table clinic_finance.shifts enable trigger ${g}`);
 assert.equal(Number((await owner('select sum(debit-credit) n from clinic_finance.lines'))[0].n),0,'ledger balanced');
 // exact rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261218020000_shift_auto_review.rollback.sql','utf8'));
 assert.equal((await db.query("select count(*) n from pg_trigger where tgname='zz_shift_auto_review'")).rows[0].n,0);assert.equal((await db.query("select to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') r")).rows[0].r,null);
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261218010000_shift_opening_zero.rollback.sql','utf8'));
 assert.equal((await db.query("select to_regprocedure('clinic_finance.shift_opening_zero()') r")).rows[0].r,null);
 assert.equal((await db.query("select count(*) n from pg_trigger where tgname='ab_shift_opening_zero'")).rows[0].n,0);
 console.log('PASS shift opening zero + auto review: reproduced the phantom carry, fixed (opens at 0, receipt keeps it 0, own collections only), handed shift closed by the receiver at receipt (audited), mid-shift handover keeps it open, main + platform custody untouched, ops dry-run/commit/idempotent, exact rollbacks');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
