// «استلام عهدة الخزينة الرئيسية» (owner 2026-11-30, approved mockup main-custody-handover.html; mig 20261130320000): a main custodian who is
// not the holder counts and takes custody (holder's main shift closed with that count for review + cash case on a difference, new main shift
// in the taker's name), can then receive the pending reception handover; the old holder sees it until «تمام» and takes it back the same way.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000','20261120110000'])await db.exec(mig(n));
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception')",[id(5)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 await chart('account_create',{code:'0101010102',name:'درج 1',kind:'asset',parent_code:'01010101'});await chart('account_create',{code:'0101010103',name:'درج 2',kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'خزينة منار',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'خزينة مازن',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 await as(3);const sm=await call('clinic_booking_shift',['open',{register_id:main.id},key()]);
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(s1,1800,4);
 await treasury('end_shift',{shift_id:s1,counts:{'200':9}});await as(3);let t=(await owner("select id from clinic_finance.treasury_transfers where from_shift=$1",[s1]))[0].id;await treasury('transfer_review',{id:t,approve:true,note:'استلمت'});
 const M=mig('20261122200000');await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // ---- main custody
 const C=mig('20261130320000');await db.exec('reset role');await db.exec(C);await assert.rejects(()=>db.exec(C),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const cu=(a,p={},k=null)=>call('clinic_finance_main_custody',[a,p,k]);
 // a second reception shift with a pending end-of-shift handover to main
 await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);await collect(s2,600,5);await treasury('end_shift',{shift_id:s2,counts:{'200':3}});
 const pendT=(await owner("select id from clinic_finance.treasury_transfers where from_shift=$1 and status='pending'",[s2]))[0].id;
 // FM holds it: nothing to take
 await as(3);let st=await cu('status');assert.equal(st.holder.mine,true);assert.equal(st.can_take,false);assert.equal(st.expected,null);
 // super admin: can take, sees the book and the pending handover; cannot receive it while the main shift is the FM's
 await as(1);st=await cu('status');assert.equal(st.can_take,true);assert.equal(st.holder.name,'Test 3');assert.equal(+st.expected,1800);
 assert.equal(st.pending.length,1);assert.equal(+st.pending[0].amount,600);assert.equal(st.pending[0].end_of_shift,true);
 await assert.rejects(()=>treasury('transfer_review',{id:pendT,approve:true,note:'استلمت'}),/افتح وردية الخزينة الرئيسية باسم المستلم/);
 // accountant / reception: no take
 await as(2);await assert.rejects(()=>cu('take',{counts:{'200':9},reason:'vacation'},key()),/للمالك والمدير العام والمدير المالي/);
 await as(2);assert.equal((await cu('status')).can_take,false);
 await as(4);await assert.rejects(()=>cu('take',{counts:{'200':9},reason:'vacation'},key()),/للمالك والمدير العام والمدير المالي|صلاحية/,'reception refused');
 // validation
 await as(1);await assert.rejects(()=>cu('take',{counts:{'200':9},reason:'x'},key()),/اختار سبب/);
 await assert.rejects(()=>cu('take',{counts:{'200':9},reason:'other',note:''},key()),/اكتب السبب/);
 await assert.rejects(()=>cu('take',{counts:{},reason:'vacation'},key()),/جرد الفئات/);
 await assert.rejects(()=>cu('take',{counts:{'7':1},reason:'vacation'},key()),/غير صالحة/);
 // take: counted 1700 vs book 1800 → closed for review with a cash case of -100, new main shift for the super admin
 const fmShift=st.holder&&(await owner("select id from clinic_finance.shifts where is_main and status='open'"))[0].id;
 const k1=key();const t1=await cu('take',{counts:{'200':8,'100':1},reason:'vacation',note:'أجازة لحد الخميس'},k1);
 assert.deepEqual([+t1.counted,+t1.expected,+t1.difference,t1.closed_shift],[1700,1800,-100,fmShift]);
 assert.deepEqual(await cu('take',{counts:{'200':8,'100':1},reason:'vacation',note:'أجازة لحد الخميس'},k1),t1,'replay returns the same result');
 await assert.rejects(()=>cu('take',{counts:{'200':9},reason:'vacation',note:'أجازة لحد الخميس'},k1),/مفتاح مكرر/);
 let old=(await owner("select status,counted,cashier_id from clinic_finance.shifts where id=$1",[fmShift]))[0];assert.deepEqual([old.status,+old.counted,old.cashier_id],['submitted',1700,id(3)]);
 assert.equal(+(await owner("select difference from clinic_finance.cash_cases where shift_id=$1",[fmShift]))[0].difference,-100,'cash case, nothing deducted');
 let nw=(await owner("select cashier_id,status,is_main from clinic_finance.shifts where id=$1",[t1.new_shift]))[0];assert.deepEqual([nw.cashier_id,nw.status,nw.is_main],[id(1),'open',true]);
 assert.equal((await owner("select count(*)::int n from clinic_finance.shifts where is_main and status='open'"))[0].n,1,'still ONE open main shift');
 await assert.rejects(()=>cu('take',{counts:{'200':1},reason:'vacation'},key()),/معاك بالفعل/);
 // now the super admin receives the pending handover
 st=await cu('status');assert.equal(st.holder.mine,true);assert.equal(st.can_take,false);
 await treasury('transfer_review',{id:pendT,approve:true,note:'استلمت المبلغ في الخزينة الرئيسية'});
 assert.equal((await owner("select status from clinic_finance.treasury_transfers where id=$1",[pendT]))[0].status,'approved');
 // the FM sees it until «تمام», then takes it back the same way (reason «رجوع»)
 await as(3);st=await cu('status');assert.equal(st.taken_from_me.length,1);assert.equal(st.taken_from_me[0].by,'Test 1');assert.equal(+st.taken_from_me[0].difference,-100);
 assert.equal(st.can_take,true);await cu('seen');assert.equal((await cu('status')).taken_from_me.length,0);
 // the book follows the ledger (1800 + 600 received), like a normal main count; the -100 stays in the cash case until it is decided
 const t2=await cu('take',{counts:{'200':12},reason:'return'},key());assert.equal(+t2.counted,2400);assert.equal(+t2.expected,2400,'book 1800 + 600 received');assert.equal(+t2.difference,0);
 st=await cu('status');assert.equal(st.holder.mine,true);assert.deepEqual(st.log.map(l=>[l.from,l.to,l.reason]),[['Test 1','Test 3','return'],['Test 3','Test 1','vacation']]);
 assert.equal((await owner("select count(*)::int n from clinic_finance.cash_cases where shift_id=$1",[t1.new_shift]))[0].n,0,'no case when the count matches');
 // the super admin's quick actions: a collection register assigned to him and free → my_collection_register
 await as(1);assert.equal((await cu('status')).my_collection_register,null);
 await chart('account_create',{code:'0101010104',name:'درج المالك',kind:'asset',parent_code:'01010101'});
 const r3=await treasury('register_save',{name:'خزينة تحصيل — المالك',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(1),parent_register_id:main.id});
 assert.equal((await cu('status')).my_collection_register.id,r3.id);
 // existing rule: his main shift closed by the take-back waits for review (maker ≠ checker) before he can open another shift
 await assert.rejects(()=>call('clinic_finance_open_shift',[r3.id,key()]),/مستنية المراجعة/);
 await as(3);await fin('review_shift',[t2.closed_shift,'مراجعة استلام العهدة']);await as(1);
 const s3=await call('clinic_finance_open_shift',[r3.id,key()]);assert(s3,'the super admin opens his own collection shift');assert.equal((await cu('status')).my_collection_register,null,'hidden once open');
 // read-only status; rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261130320000_main_custody.rollback.sql','utf8'));
 assert.equal((await owner("select to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') r"))[0].r,null);assert.equal((await owner("select to_regclass('clinic_finance.main_custody_log') t"))[0].t,null);
 console.log('PASS main custody: SA/GM/FM custodian takes the main treasury from the holder with a count (closed for review + cash case, new main shift, still one open), validation, replay/idempotent, accountant refused, then receives the pending handover; holder sees it until «تمام» and takes it back («رجوع»); log; my_collection_register for quick actions; rollback');
}finally{await db.close();}
})().catch(e=>{console.error(e);process.exit(1);});
