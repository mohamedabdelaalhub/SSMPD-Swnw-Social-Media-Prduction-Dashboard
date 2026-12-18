// ci:fast
// 20261218150000 («كمّل الوردية», owner 2026-12-18): after mid-shift handovers, a plain 0 close with nothing missing closes by itself.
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
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000'])await db.exec(mig(n));
 const before=(await db.query("select pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure) a, pg_get_functiondef('clinic_finance.shift_auto_review_submit()'::regprocedure) b")).rows[0];
 const M=mig('20261218150000');
 {const T=fs.readFileSync('tests/shift-auto-review-zero-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const row=async s=>(await owner('select status,reviewed_by,review_note from clinic_finance.shifts where id=$1',[s]))[0];
 const plainClose=(s,c)=>owner("update clinic_finance.shifts set ended_at=now(),end_counted=$2,closed_at=now(),counted=$2,status='submitted' where id=$1",[s,c]);
 // «كمّل الوردية»: collect 300, hand 200 then 100 mid-shift (each received), then a plain close at 0 → closed by itself, by the last receiver
 await collect(s1,300,4);await as(4);let h=await ph('request',{from_shift:s1,to_shift:sm,amount:200});await as(6);await ph('accept',{id:h.id,counted:200});
 assert.equal((await row(s1)).status,'open','a mid handover keeps the shift running');
 await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,amount:100});await as(6);await ph('accept',{id:h.id,counted:100});
 await plainClose(s1,0);
 {const r=await row(s1);assert.equal(r.status,'reviewed','closed by itself');assert.equal(r.reviewed_by,id(6),'by the last receiver');assert.match(r.review_note,/الدرج فاضي/);}
 // something left (count 0 but 50 missing) → waits for a person
 await collect(s2,250,5);await as(5);h=await ph('request',{from_shift:s2,to_shift:sm,amount:200});await as(6);await ph('accept',{id:h.id,counted:200});
 await plainClose(s2,0);assert.equal((await row(s2)).status,'submitted','a difference still waits for review');
 // a pending handover blocks the auto-close
 await owner("update clinic_finance.shifts set status='open',closed_at=null,counted=null,ended_at=null,end_counted=null where id=$1",[s2]);
 await as(5);h=await ph('request',{from_shift:s2,to_shift:sm,amount:50});
 await assert.rejects(()=>plainClose(s2,0),/معلّق/,'a shift with a pending handover cannot even be submitted (live guard)');
 assert.equal((await row(s2)).status,'open');
 // exact rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261218150000_shift_auto_review_zero.rollback.sql','utf8'));
 const after=(await db.query("select pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure) a, pg_get_functiondef('clinic_finance.shift_auto_review_submit()'::regprocedure) b")).rows[0];
 assert.equal(after.a,before.a,'shift_auto_review body back');assert.equal(after.b,before.b,'submit trigger body back');
 console.log('PASS auto-review zero close: «كمّل» (2 mid handovers) then a 0 close → closed by the last receiver, a difference waits, a pending handover cannot be submitted, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
