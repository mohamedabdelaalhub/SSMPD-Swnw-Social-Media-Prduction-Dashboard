// ci:fast
// 20261218160000 («كمّل الوردية», owner 2026-12-18): a count + difference on every handover, available = cash − in transit, end_empty.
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
 const defs=async()=>(await db.query("select pg_get_functiondef('public.clinic_finance_peer_handover(text,jsonb,uuid)'::regprocedure) a, pg_get_functiondef('public.clinic_finance_treasury_command(text,jsonb,uuid)'::regprocedure) b")).rows[0];
 const before=await defs();
 const M=mig('20261218160000');
 {const T=fs.readFileSync('tests/handover-available-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const av=async s=>Number((await owner('select clinic_finance.shift_available($1) a',[s]))[0].a);
 const hrow=async id_=>(await owner('select amount,expected_amount,difference,counts,status from clinic_finance.peer_handovers where id=$1',[id_]))[0];
 // 1) collect 1000, hand the drawer counted 950 (a 50 shortage) mid-shift: available 0 at once, the row keeps expected 1000 / difference −50
 await collect(s1,1000,4);assert.equal(await av(s1),1000);
 await as(4);let h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'200':4,'100':1,'50':1}});
 {const r=await hrow(h.id);assert.equal(Number(r.amount),950);assert.equal(Number(r.expected_amount),1000);assert.equal(Number(r.difference),-50);}
 assert.equal(await av(s1),0,'available 0 right after sending');
 // blind count: the cashier and the receiver never read the expected / difference / available figures
 await as(4);await assert.rejects(()=>call('clinic_finance_shift_available',[s1]),/للمراجعين/);
 await as(6);{const ib=await ph('inbox',{},null);const row=(ib.incoming||[]).find(r=>r.id===h.id);assert.ok(row,'in the inbox');
   assert.ok(!('expected_amount' in row)&&!('difference' in row),'no blind figure for the receiver: '+JSON.stringify(Object.keys(row)));}
 // a typed amount cannot hand cash already in transit
 await as(4);await assert.rejects(()=>ph('request',{from_shift:s1,to_shift:sm,amount:10}),/في الطريق|أكبر/);
 await as(6);await ph('accept',{id:h.id,counted:950});assert.equal(await av(s1),0,'still 0 after «استلمت»');
 // 2) «كمّل»: collect 200, send it counted, the receiver refuses → the 200 is back in the drawer
 await collect(s1,200,4);await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'100':2}});assert.equal(await av(s1),0);
 await as(6);await ph('reject',{id:h.id,note:'رجّعها'});assert.equal(await av(s1),200,'reject puts it back');
 await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,counts:{'100':2}});await as(6);await ph('accept',{id:h.id,counted:200});
 assert.equal((await owner('select status from clinic_finance.shifts where id=$1',[s1]))[0].status,'open','running');
 // 3) «أقفل الوردية» with nothing left: ends + submits; one cash case for the shift = −50 (the handover shortage); waits for review
 await as(4);const e=await call('clinic_finance_end_empty',[s1,null]);assert.equal(e.status,'submitted');
 assert.equal(Number((await owner('select difference d from clinic_finance.cash_cases where shift_id=$1',[s1]))[0].d),-50,'one case per shift = Σ handover differences');
 assert.equal((await owner('select status from clinic_finance.shifts where id=$1',[s1]))[0].status,'submitted','a shortage waits for review');
 // 4) a clean shift: collect 300, hand it counted 300 to a colleague, «أقفل» → closed by itself by the receiver
 await collect(s2,300,5);await as(5);h=await ph('request',{from_shift:s2,to_shift:sm,counts:{'100':3}});
 // the popup «أقفل الوردية» right after sending (option A): the just-sent handover becomes the END one; the shift stops now
 await as(5);{const r=await call('clinic_finance_end_empty',[s2,null]);assert.equal(r.closes_on_receipt,true);}
 {const r=(await owner('select status,ended_at,end_counted from clinic_finance.shifts where id=$1',[s2]))[0];assert.ok(r.ended_at,'stopped collecting');assert.equal(Number(r.end_counted),300);}
 assert.equal((await owner('select end_of_shift from clinic_finance.peer_handovers where id=$1',[h.id]))[0].end_of_shift,true);
 await as(6);await ph('accept',{id:h.id,counted:300});
 {const r=(await owner('select status,reviewed_by from clinic_finance.shifts where id=$1',[s2]))[0];assert.equal(r.status,'reviewed','closed on receipt');assert.equal(r.reviewed_by,id(6));}

 assert.equal(Number((await owner('select count(*) n from clinic_finance.cash_cases where shift_id=$1',[s2]))[0].n),0,'no case without a difference');
 assert.equal(Number((await owner('select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines'))[0].t),0,'ledger balanced');
 // exact rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261218160000_handover_available.rollback.sql','utf8'));
 const after=await defs();assert.equal(after.a,before.a,'peer handover body back');assert.equal(after.b,before.b,'treasury command body back');
 assert.equal((await db.query("select to_regprocedure('clinic_finance.shift_available(uuid)') r")).rows[0].r,null);
 console.log('PASS handover available: counted handover → its own difference, available 0 at send/after receipt, typed amount cannot hand cash in transit, reject returns it, end_empty → one case per shift (Σ differences) or auto-closed by the receiver, «أقفل» right after sending closes on receipt (option A), exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
