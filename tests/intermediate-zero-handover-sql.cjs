// ci:fast
// 20261213920000 (owner meeting 2026-12-13): an EMPTY drawer may end its shift to the INTERMEDIATE treasury (Mariam) with 0 + a reason.
// Mariam (not the sender) confirms «استلمت» 0 → no ledger line, the sender shift is submitted, a count difference opens a cash case.
// A plain colleague still refuses 0; mid-shift 0 still refused; normal handovers unchanged; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 // the intermediate register lookup exactly as 20261206620000 defines it (the rest of that file is not needed here)
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 const before=(await db.query("select pg_get_functiondef('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 const M=mig('20261213920000');
 {const L=fs.readFileSync('tests/intermediate-zero-handover-live-rollback.sql','utf8');const lb=L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L,/\nrollback;\s*$/);}await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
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
 await collect(s2,500,5);
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]),lines=async()=>Number((await owner('select count(*) n from clinic_finance.lines'))[0].n);
 const zero={'200':0,'100':0,'50':0};
 // a normal (mid-shift) handover to Mariam still moves money through 1119
 await as(5);let h3=await ph('request',{from_shift:s2,to_shift:sm,amount:200});await as(6);await ph('accept',{id:h3.id,counted:200});
 assert.equal(Number((await owner('select clinic_finance.shift_cash($1) c',[sm]))[0].c),200);
 // options: the intermediate flag on colleagues
 await as(4);const o=await ph('options',{});const fl=Object.fromEntries(o.colleagues.map(c=>[c.shift_id,c.intermediate]));assert.equal(fl[sm],true);assert.equal(fl[s2],false);
 // 0 to a plain colleague → old refusal; 0 to Mariam without a reason → refused; mid-shift 0 → refused
 await assert.rejects(()=>ph('request',{from_shift:s1,to_shift:s2,end_shift:true,counts:zero,note:'الدرج فاضي النهارده'}),/مفيش كاش تسلّمه/);
 await assert.rejects(()=>ph('request',{from_shift:s1,to_shift:sm,end_shift:true,counts:zero,note:'فاضي'}),/اكتب السبب/);
 await assert.rejects(()=>ph('request',{from_shift:s1,to_shift:sm,amount:0}),/اكتب المبلغ صح/);
 assert.equal((await owner('select ended_at from clinic_finance.shifts where id=$1',[s1]))[0].ended_at,null,'refusals leave the shift open');
 // 0 + reason to Mariam → pending 0, shift ended; the sender cannot accept it himself
 let h=await ph('request',{from_shift:s1,to_shift:sm,end_shift:true,counts:zero,note:'مفيش تحصيل في الوردية'});assert.equal(Number(h.amount),0);assert.equal(h.status,'pending');assert.equal(h.end_of_shift,true);
 await assert.rejects(()=>ph('accept',{id:h.id,counted:0}),/مش ليك/);
 // reject reopens for a recount (unchanged)
 await as(6);await ph('reject',{id:h.id,note:'استنى نعدّ تاني'});assert.equal((await owner('select ended_at from clinic_finance.shifts where id=$1',[s1]))[0].ended_at,null);
 await as(4);h=await ph('request',{from_shift:s1,to_shift:sm,end_shift:true,counts:zero,note:'مفيش تحصيل في الوردية'});
 const n0=await lines();await as(6);assert.equal((await ph('inbox',{},null)).incoming.length,1);
 await assert.rejects(()=>ph('accept',{id:h.id,counted:10}),/مش زي المبلغ/);
 h=await ph('accept',{id:h.id,counted:0});assert.equal(h.status,'accepted');assert.equal(h.decided_by,id(6));
 assert.equal(await lines(),n0,'a zero handover writes no ledger line');
 const sh=(await owner('select status,counted from clinic_finance.shifts where id=$1',[s1]))[0];assert.equal(sh.status,'submitted');
 assert.equal((await owner('select count(*) n from clinic_finance.cash_cases where shift_id=$1',[s1]))[0].n,0,'expected 0 → no cash case');
 assert.equal((await owner("select count(*) n from clinic_finance.audit where entity_id=$1 and action in ('peer_handover_request','peer_handover_accept')",[h.id]))[0].n,2,'audit kept');
 // a drawer that should have cash but counts 0 → cash case for review
 await as(5);let h2=await ph('request',{from_shift:s2,to_shift:sm,end_shift:true,counts:zero,note:'الفلوس اتسلمت قبل كده'});await as(6);await ph('accept',{id:h2.id,counted:0});
 assert.equal(Number((await owner('select difference d from clinic_finance.cash_cases where shift_id=$1',[s2]))[0].d),-300);
 assert.equal(Number((await owner('select sum(debit-credit) n from clinic_finance.lines'))[0].n),0,'ledger balanced');
 // rollback refused while a zero row exists; after removing the fixtures it restores the exact body
 await db.exec('reset role');const R=fs.readFileSync('supabase/rollbacks/20261213920000_intermediate_zero_handover.rollback.sql','utf8');
 await assert.rejects(()=>db.exec(R),/تسليم بصفر/);await db.exec('rollback');
 await db.exec("alter table clinic_finance.peer_handovers disable trigger user;delete from clinic_finance.audit where entity_id in (select id from clinic_finance.peer_handovers where amount=0);delete from clinic_finance.peer_handovers where amount=0;alter table clinic_finance.peer_handovers enable trigger user;");
 await db.exec(R);
 assert.equal((await db.query("select pg_get_functiondef('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)'::regprocedure) d")).rows[0].d,before,'exact body back');
 assert.match((await db.query("select pg_get_constraintdef(oid) d from pg_constraint where conname='peer_handovers_amount_check'")).rows[0].d,/amount > /);
 await assert.rejects(()=>db.query("insert into clinic_finance.peer_handovers(from_shift,to_shift,amount,end_of_shift,created_by,token) values($1,$2,0,true,$3,gen_random_uuid())",[s1,sm,id(4)]),/check/i);
 console.log('PASS intermediate zero handover: flag in options, 0 only to the intermediate register with a reason, receiver confirms, no ledger line, shift submitted + cash case, normal handover unchanged, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
