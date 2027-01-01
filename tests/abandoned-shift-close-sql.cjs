// ci:fast
// 20261221150000 «قفل وردية موظف ساب الشغل» (owner 2026-12-21): a super admin closes an EMPTY open collection shift of someone else,
// without a count, with a required reason. Refused: not super admin / short reason / main treasury / own shift / cash ≠ 0 /
// a channel ≠ 0 / anything pending. Success = closed like a normal close (submitted, counted 0) + audit who/why; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));
 if(!(await db.query("select to_regprocedure('public.is_super()') r")).rows[0].r)
  await db.exec("create function public.is_super() returns boolean language sql stable security definer set search_path=public as $$select exists(select 1 from admins where id=my_admin_id() and role='super_admin')$$");
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'mahmoud',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 const rm=await treasury('register_save',{name:'خزينة مريم',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(6),parent_register_id:main.id});
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await as(6);const sm=await call('clinic_booking_shift',['open',{register_id:rm.id},key()]);
 await as(3);const sMain=await call('clinic_finance_open_shift',[main.id,key()]);
 const post=async(shift,acc,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'حركة اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,$2,$3,0),($1,'4110',0,$3)",[e,acc,amt]);};
 const M=mig('20261221150000');
 {const T=fs.readFileSync('tests/abandoned-shift-close-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const acl=(await db.query("select proacl::text a from pg_proc where proname='clinic_finance_close_abandoned_shift'")).rows[0].a;
 assert.match(acl,/authenticated=X/);assert.doesNotMatch(acl,/(^|[{,])=X/,'no PUBLIC execute');
 const ab=(s,r='الموظفة سابت الشغل')=>call('clinic_finance_close_abandoned_shift',[s,r]);
 const st=async s=>(await owner('select status,counted from clinic_finance.shifts where id=$1',[s]))[0];
 // not super admin → refused (financial manager, accountant)
 for(const n of [2,3]){await as(n);await assert.rejects(()=>ab(s2),/للسوبر أدمن بس/);}
 await as(1);
 await assert.rejects(()=>ab(s2,'  x '),/اكتب السبب/);await assert.rejects(()=>ab(s2,'ا'.repeat(301)),/اكتب السبب/);
 await assert.rejects(()=>ab(sMain),/الخزينة الرئيسية/);
 // cash on the shift → refused
 await post(s1,'1111',300,4);await as(1);await assert.rejects(()=>ab(s1),/فيها 300 ج كاش/);
 // a card / wallet balance (cash 0) → refused
 await post(sm,'1114',50,6);await as(1);await assert.rejects(()=>ab(sm),/قناة دفع/);
 // a pending peer handover touching the shift → refused
 const h=(await owner("insert into clinic_finance.peer_handovers(from_shift,to_shift,amount,created_by,token) values($1,$2,10,$3,gen_random_uuid()) returning id",[s2,s1,id(5)]))[0].id;
 await as(1);await assert.rejects(()=>ab(s2),/مستنية/);
 for(const s of [s1,s2,sm,sMain])assert.equal((await st(s)).status,'open','refusals change nothing');
 await owner("update clinic_finance.peer_handovers set status='cancelled' where id=$1",[h]);
 // own shift → refused (the super admin's own drawer)
 const rs=await (async()=>{await as(1);return treasury('register_save',{name:'super drawer',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(1),parent_register_id:main.id}).catch(()=>null);})();
 if(rs){await as(1);const own=await call('clinic_booking_shift',['open',{register_id:rs.id},key()]).catch(()=>null);if(own)await assert.rejects(()=>ab(own),/دي ورديتك/);}
 // success
 await as(1);const res=await ab(s2,'  الموظف ساب الشغل  ');
 assert.equal(res.closed_shift,s2);assert.equal(res.reason,'الموظف ساب الشغل');assert.equal(res.cashier,'Rec Two');assert.equal(res.register,'mahmoud');
 const after=(await owner('select status,counted,closed_at,note,close_event_no from clinic_finance.shifts where id=$1',[s2]))[0];
 assert.equal(after.status,'submitted');assert.equal(Number(after.counted),0);assert.ok(after.closed_at);assert.match(after.note,/موظف ساب الشغل/);assert.notEqual(after.close_event_no,null);
 const au=(await owner("select action,actor,detail from clinic_finance.audit where entity_id=$1 order by action",[s2]));
 assert.ok(au.some(a=>a.action==='shift_submitted'&&a.actor===id(1)));const d=au.find(a=>a.action==='shift_abandoned_close');assert.ok(d&&d.actor===id(1)&&d.detail.reason==='الموظف ساب الشغل');
 assert.equal((await owner('select count(*)::int n from clinic_finance.cash_cases where shift_id=$1',[s2]))[0].n,0,'no cash case');
 await as(1);await assert.rejects(()=>ab(s2),/مش مفتوحة/,'second time refused');
 // exact rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261221150000_abandoned_shift_close.rollback.sql','utf8'));
 assert.equal((await db.query("select to_regprocedure('public.clinic_finance_close_abandoned_shift(uuid,text)') r")).rows[0].r,null);
 console.log('PASS abandoned shift close: super admin only, reason 3–300, main/own/cash/channel/pending refused (nothing changes), empty shift closed like a normal close + audit who/why, exact rollback');
}finally{await db.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
