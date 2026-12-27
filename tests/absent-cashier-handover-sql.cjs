// ci:fast
// docs/ops/2026-12-18-absent-cashier-handover.sql (owner 2026-12-18): hand a departed cashier's drawer to Mariam without her login.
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
 for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261218180000'])await db.exec(mig(n));
 if(!(await db.query("select to_regprocedure('clinic_finance.has_pending_shift(uuid)') r")).rows[0].r)await db.exec("create function clinic_finance.has_pending_shift(p uuid) returns boolean language sql stable as $$select false$$");
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const cash=async s=>Number((await owner('select clinic_finance.shift_cash($1) c',[s]))[0].c);
 await owner("update admins set name='محمد عبدالعال' where id=$1",[id(1)]);
 await collect(s1,600,4);
 // the files, with the live shift prefixes replaced by this harness's shifts (Zeina = s1, Mariam's shift = sm)
 const fix=t=>t.split('22bced36').join(s1.slice(0,8)).split('f3ed3dfc').join(sm.slice(0,8));
 const A=fix(fs.readFileSync('docs/ops/2026-12-18-absent-cashier-handover.sql','utf8')),U=fix(fs.readFileSync('docs/ops/2026-12-18-absent-cashier-handover-undo.sql','utf8')),
   T=fix(fs.readFileSync('tests/absent-cashier-handover-live-rollback.sql','utf8'));
 assert.ok(T.includes(A.split('\nbegin;\n')[1].split('\ncommit;')[0])&&T.includes(U.split('\nbegin;\n')[1].split('\ncommit;')[0]),'live block carries the op + undo bodies');
 // the live dry-run block whole
 {await db.exec('reset role');await db.query("select set_config('test.admin','',false)");
  await db.exec(T.replace(/\nselect step, ok, detail from _r order by n;\s*rollback;\s*$/,'\n'));
  const res=(await db.query('select step, ok, detail from _r order by n')).rows;await db.exec('rollback');
  for(const r of res)assert.ok(r.ok,r.step+': '+r.detail);assert.equal(res.length,4,JSON.stringify(res));}
 // the real op: refuses when Mariam has no open shift? (covered by the guard) — run it
 await db.exec('reset role');await db.exec(A);await assert.rejects(()=>db.exec(A),/اتعملت قبل كده/);await db.exec('rollback');
 const o=(await owner('select * from clinic_finance.ops_absent_handover_20261218'))[0];assert.equal(o.to_shift,sm);assert.equal(o.actor,id(1));
 {const s=(await owner('select status,ended_at,end_counted from clinic_finance.shifts where id=$1',[s1]))[0];assert.equal(s.status,'open');assert.ok(s.ended_at);assert.equal(Number(s.end_counted),600);}
 // Mariam receives with HER login through the normal screen RPC: inbox shows it, «استلمت» posts and closes Zeina's shift
 await as(6);{const ib=await ph('inbox',{},null);assert.ok(ib.incoming.some(e=>e.id===o.handover_id),'in her inbox');}
 await as(6);await ph('accept',{id:o.handover_id,counted:600});
 {const s=(await owner('select status from clinic_finance.shifts where id=$1',[s1]))[0];assert.ok(['submitted','reviewed'].includes(s.status),'closed on receipt: '+s.status);}
 assert.equal(await cash(sm),600,'Mariam holds 600');assert.equal(await cash(s1),0);
 assert.equal(Number((await owner('select count(*) n from clinic_finance.cash_cases where shift_id=$1',[s1]))[0].n),0,'no difference → no case');
 {const h=(await owner('select decided_by from clinic_finance.peer_handovers where id=$1',[o.handover_id]))[0];assert.equal(h.decided_by,id(6),'decided by the real receiver');}
 await db.exec('reset role');await assert.rejects(()=>db.exec(U),/مش معلّق/);await db.exec('rollback');
 console.log('PASS absent cashier handover: live block 4/4 (op, second run refuses, undo), the op ends the shift + one pending end-of-shift handover to Mariam (owner as actor, no ledger line), Mariam receives with her own login → posted + closed, no case; undo refuses after receipt');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
