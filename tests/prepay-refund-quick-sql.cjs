// ci:fast
// 20261214160000 «التحصيل قبل الخدمة + استرداد المقدّم» (owner GO 2026-12-14). Real reception ↔ finance bridge on PGlite (the live setup of
// tests/reception-bridge.cjs up to its first live cash collection) + the real treasury guard (20261018205000) with a MAIN treasury and a
// RECEIVE-only reception drawer, + the refund-settlement door in cash_line_guard exactly as 20261207850000 writes it.
//   - «رجّع المقدّم» as RECEPTION (her own open drawer): a cash advance before the service → an approved 'refund' request filed + approved
//     in one transaction by the existing financial_review_operation; the ledger rows have the SAME shape as a request approved by a second
//     person (journal 'refund' Dr 2150 / Cr 1111, same dims keys; finance 'reception_refund' on the drawer's shift); drawer cash and free
//     credit drop; idempotent by token; audit row.
//   - refused: more than the receipt / free credit, more than the drawer's cash, no open shift, a non-cash advance (→ normal request),
//     after the service (an invoice after the payment) or after the visit closed; the maker ≠ checker rule and the receive-only rule stay
//     for every other request (also a forged payload flag); the guard still refuses any other cash line on the reception drawer.
//   - «سبب التنفيذ من غير تحصيل»: execute_check (self-pay uncovered → reason; exempt: package, payer, own case) + unpaid_reason audit.
//   - «أعمار رصيد المرضى»: buckets by the oldest unapplied receipt; reception without «manage» refused; GM allowed.
//   - re-apply refused, live dry-run body == migration body, exact rollback (refused while quick refunds exist).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');
const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const ROOT=JSON.stringify(path.resolve(__dirname,'..'));
const body=`
const fs=require('fs'),path=require('path'),R=${ROOT};const mig=n=>fs.readFileSync(path.join(R,'supabase/migrations',fs.readdirSync(path.join(R,'supabase/migrations')).find(f=>f.startsWith(n))),'utf8');
const fnText=(file,name)=>{const t=mig(file),a=t.indexOf('create function '+name+'(');assert(a>0,name);const o=t.indexOf('$$',a);return t.slice(a,t.indexOf('$$;',o+2)+3);};
const q=(s,a)=>owner(s,a);const one=async(s,a)=>(await q(s,a))[0];
const M=mig('20261214160000');
{const L=fs.readFileSync(path.join(R,'tests/prepay-refund-quick-live-rollback.sql'),'utf8');assert.equal(L.split('-- >>> body >>>\\n')[1].split('\\n-- <<< body <<<')[0],M.split('\\nbegin;\\n')[1].split('\\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
// ---- the live pieces this harness does not load, each exactly as its own migration defines it
await db.exec('reset role');
await db.exec(fnText('20261204090000','clinic_reception.credit_free'));
await db.exec(fnText('20261205100000','clinic_reception.order_patient_estimate'));
for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));
await db.exec(fnText('20261207850000','clinic_reception.refund_drawer_ok').replace(/select exists \\(select 1 from clinic_reception\\.refund_settlements[\\s\\S]*?\\)\\n\\$\\$;/,()=>'select false\\n$$;'));
{const g=(await one("select pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) d")).d;const a="and e.source<>'treasury_transfer_out'";assert.equal(g.split(a).length,2);
 await db.exec(g.replace(a,"and e.source<>'treasury_transfer_out' and not (e.source='reception_refund_settlement' and clinic_reception.refund_drawer_ok(e.source_id,e.shift_id,new.credit))"));}
await db.exec("alter table clinic_reception.appointments add column if not exists payer_kind text, add column if not exists payer_pending boolean not null default false, add column if not exists patient_owner_provider_id uuid, add column if not exists referrer_kind text, add column if not exists referrer_provider_id uuid");
// ---- a reception member with her own drawer
await as(1);const RC=4;await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','execute','collect']});
const finReg2=await call('clinic_finance_save_register',[null,'درج نهى',1000,'both']);const reg2=(await cmd(live,'register',{name:'درج نهى',direction:'both'})).id;await cmd(live,'master_link',{kind:'register',id:reg2,external_id:finReg2});
await as(RC);const s4=(await cmd(live,'shift_open',{register_id:reg2})).id;
const credit=async p=>+(await one('select clinic_reception.credit_free($1,$2) c',[live,p])).c;
const drawer=async sid=>+(await one('select clinic_finance.cash_limit(finance_shift_id) c from clinic_reception.shifts where id=$1',[sid])).c;
// ---- «💵 دفع مقدّم»: a NEW patient (nothing executed) pays 500 cash in her drawer → patient credit (existing collect, no invoice)
await as(1);const archA=(await owner("insert into patients(patient_code,full_name,phone) values('RX-T0','مريض مقدم','01000000009') returning id"))[0].id;await as(1);const pA=(await cmd(live,'patient_attach',{patient_id:archA})).id;
await as(RC);await cmd(live,'collect',{patient_id:pA,amount:500,method:'cash',shift_id:s4,reference:'PRE-1'});
const pre=await one("select * from clinic_reception.payments where reference='PRE-1'");assert.equal(+pre.credit_amount,500);
assert.equal(await credit(pA),500);assert.equal(await drawer(s4),500);
// the shape of an ordinary refund approved by a SECOND person (before the guard is switched on, so it can post): 30 back
const normal=(await cmd(live,'request',{kind:'refund',subject_id:pre.id,amount:30,shift_id:s4,reference:'NORMAL-30',reason:'استرداد عادي للمقارنة',evidence:'إيصال'})).id;
await as(3);await cmd(live,'request_review',{id:normal,approve:true,note:'مراجعة طرف تاني'});
const shape=async rid=>{const j=await one("select j.source,j.dimensions from clinic_reception.journal j where j.source='refund' and j.source_id=$1",[rid]);
 const l=(await q("select l.account,(l.debit>0) dr from clinic_reception.journal_lines l join clinic_reception.journal j on j.id=l.entry_id where j.source='refund' and j.source_id=$1 order by l.debit desc",[rid])).map(x=>x.account+(x.dr?'+':'-'));
 const f=await one("select e.source,e.shift_id,(select string_agg(case when l.debit>0 then 'D' else 'C' end,'' order by l.debit desc) from clinic_finance.lines l where l.entry_id=e.id) dc from clinic_finance.entries e join clinic_reception.journal j on j.finance_entry_id=e.id where j.source='refund' and j.source_id=$1",[rid]);
 return {source:j.source,dims:Object.keys(j.dimensions).sort(),lines:l,fin:f.source,dc:f.dc,shift:f.shift_id};};
const S0=await shape(normal);assert.deepEqual(S0.lines,['2150+','1111-']);assert.equal(S0.fin,'reception_refund');assert.equal(await credit(pA),470);assert.equal(await drawer(s4),470);
// ---- switch the real treasury guard on: a MAIN treasury exists, her drawer is a receive-only collection drawer (fixture, triggers off)
await db.exec('reset role');await db.exec("set session_replication_role=replica");
await db.query("insert into clinic_finance.registers(name,treasury_kind,operation_mode,petty_limit,created_by) values('الخزينة الرئيسية','main','both',0,$1)",[id(1)]);
await db.query("update clinic_finance.registers set treasury_kind='collection',operation_mode='receive' where id=$1",[finReg2]);
await db.query("update clinic_reception.registers set direction='receive' where id=$1",[reg2]);await db.exec("set session_replication_role=origin");
// before this migration the same ordinary refund cannot leave her drawer any more
await as(RC);const n2=(await cmd(live,'request',{kind:'refund',subject_id:pre.id,amount:20,shift_id:s4,reference:'NORMAL-20',reason:'استرداد عادي بعد القفل',evidence:'إيصال'})).id;
await as(3);await assert.rejects(()=>cmd(live,'request_review',{id:n2,approve:true,note:'مراجعة طرف تاني'}),/الخزينة لا تسمح بالصرف/);
await db.exec('reset role');await q("update clinic_reception.requests set status='rejected',reviewed_by=$2,review_note='اختبار' where id=$1",[n2,id(3)]);
// ---- apply
const before={fro:(await one("select pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure) d")).d,guard:(await one("select pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) d")).d};
await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const P=(a,p,t)=>call('clinic_reception_prepay',[live,a,p||{},t===undefined?key():t]);
// ---- access (what the screen may show)
await as(RC);assert.deepEqual(await P('access',{},null),{live:true,aging:false,refund:true});await as(3);assert.deepEqual(await P('access',{},null),{live:true,aging:true,refund:true});
// ---- list (reception)
await as(RC);let L=await P('list',{patient_id:pA});assert.equal(+L.credit_free,470);assert.equal(L.can_refund,true);assert.equal(L.my_shift.id,s4);assert.equal(L.my_shift.direction,'receive');assert.equal(+L.my_shift.cash,470);
let rp=L.receipts.find(r=>r.payment_id===pre.id);assert.equal(+rp.left,470);assert.equal(rp.before_service,true);assert.equal(rp.quick,true);
// ---- refusals
await assert.rejects(()=>P('refund_quick',{payment_id:pre.id,amount:471}),/أقصى مبلغ/);
await assert.rejects(()=>P('refund_quick',{payment_id:pre.id,amount:0}),/اكتب المبلغ/);
await assert.rejects(()=>P('refund_quick',{payment_id:pre.id,amount:10},null),/مفتاح العملية/);
await as(3);await assert.rejects(()=>P('refund_quick',{payment_id:pre.id,amount:10}),/افتح ورديتك/,'GM has collect but no open drawer of her own');
// ---- «رجّع المقدّم» 200 as reception from her receive-only drawer
await as(RC);const T=key();const cash0=+(await one("select coalesce(sum(debit-credit),0) n from clinic_finance.lines where clinic_finance.is_cash_account(account)")).n;
const r1=await P('refund_quick',{payment_id:pre.id,amount:200,note:'المريض مش هيكمل النهارده'},T);assert.equal(+r1.amount,200);assert.match(r1.reference,/^PRQ-/);
assert.equal((await P('refund_quick',{payment_id:pre.id,amount:200},T)).replayed,true,'same token replays');
const rq=await one('select * from clinic_reception.requests where id=$1',[r1.request_id]);assert.equal(rq.kind,'refund');assert.equal(rq.status,'approved');assert.equal(rq.created_by,id(RC));assert.equal(rq.reviewed_by,id(RC));assert.equal(rq.payload.quick_before_service,true);
const S1=await shape(r1.request_id);assert.deepEqual({...S1,shift:null},{...S0,shift:null},'same ledger shape as an approved refund');
assert.equal(S1.shift,(await one('select finance_shift_id f from clinic_reception.shifts where id=$1',[s4])).f,'on her drawer shift');
assert.equal(await credit(pA),270);assert.equal(await drawer(s4),270);assert.equal(+r1.cash_left,270);
assert.equal(+(await one("select coalesce(sum(debit-credit),0) n from clinic_finance.lines where clinic_finance.is_cash_account(account)")).n,cash0-200);
assert.equal((await q("select 1 from clinic_reception.prepay_quick_refunds")).length,1);assert.equal((await q("select 1 from clinic_reception.audit where action='prepay_refund_quick'")).length,1);
assert.equal((await one("select current_setting('clinic_reception.prepay_quick',true) s")).s||'','','txn-local flag cleared');
assert.equal(+(await one("select sum(debit-credit) n from clinic_finance.lines")).n,0,'ledger balanced');
// drawer cash limit: another patient's advance in the GM's drawer; her drawer holds 270 only
await as(1);const arch2=(await owner("insert into patients(patient_code,full_name,phone) values('RX-T2','مريضة تانية','01000000002') returning id"))[0].id;await as(1);const pat2=(await cmd(live,'patient_attach',{patient_id:arch2})).id;
await cmd(live,'collect',{patient_id:pat2,amount:400,method:'cash',shift_id:shift,reference:'PRE-2'});const pre2=await one("select * from clinic_reception.payments where reference='PRE-2'");
await as(RC);await assert.rejects(()=>P('refund_quick',{payment_id:pre2.id,amount:300}),/الكاش اللي في درجك/);
await P('refund_quick',{payment_id:pre2.id,amount:100});assert.equal(await drawer(s4),170);assert.equal(await credit(pat2),300);
// non-cash advance → normal request
await as(1);await cmd(live,'collect',{patient_id:pat2,amount:150,method:'instapay',shift_id:shift,reference:'IP-778899'});const pre3=await one("select * from clinic_reception.payments where reference='IP-778899'");
await as(RC);await assert.rejects(()=>P('refund_quick',{payment_id:pre3.id,amount:50}),/طلب استرداد عادي/);
L=await P('list',{patient_id:pat2});assert.equal(L.receipts.find(r=>r.payment_id===pre3.id).quick,false);
// maker ≠ checker and receive-only stay for any other request, even with the payload flag forged
await as(RC);const forged=(await cmd(live,'request',{kind:'refund',subject_id:pre.id,amount:10,shift_id:s4,reference:'FORGED-10',reason:'محاولة اعتماد ذاتي',evidence:'إيصال'})).id;
await db.exec('reset role');await q("update clinic_reception.requests set payload=payload||'{\\"quick_before_service\\":true}' where id=$1",[forged]);
await assert.rejects(()=>q("select clinic_reception.financial_review_operation($1,$2,$3)",[live,{id:forged,approve:true,note:'اعتماد ذاتي'},id(RC)]),/مراجعًا آخر/);
await db.exec('begin');await q("select set_config('clinic_reception.prepay_quick',$1,true)",[forged]);
await assert.rejects(()=>q("select clinic_reception.financial_review_operation($1,$2,$3)",[live,{id:forged,approve:true,note:'اعتماد ذاتي'},id(RC)]),/مراجعًا آخر/,'flag without its quick row');await db.exec('rollback');
await as(3);await assert.rejects(()=>cmd(live,'request_review',{id:forged,approve:true,note:'مراجعة طرف تاني'}),/الخزينة لا تسمح بالصرف/,'receive-only unchanged for ordinary refunds');
// the guard still refuses any other cash line on the reception drawer
await db.exec('reset role');const fs4=(await one('select finance_shift_id f from clinic_reception.shifts where id=$1',[s4])).f;
const e9=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('reception_refund',gen_random_uuid(),'x',$1,$2) returning id",[fs4,id(RC)])).id;
await assert.rejects(()=>q("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'2150',5,0),($1,'1111',0,5)",[e9]),/الصرف من الخزينة الرئيسية فقط/);await q('delete from clinic_finance.entries where id=$1',[e9]);
// after the service: an invoice of the patient after the receipt → request path only
await as(RC);const pre4=(await cmd(live,'collect',{patient_id:pat2,amount:80,method:'cash',shift_id:s4,reference:'PRE-4'}));const p4=await one("select * from clinic_reception.payments where reference='PRE-4'");
await db.exec('reset role');const inv9=(await one("insert into clinic_reception.invoices(workspace_id,patient_id,kind,amount,description,created_at) values($1,$2,'service',50,'خدمة بعد الدفع',now()+interval '1 second') returning id",[live,pat2])).id;
await as(RC);await assert.rejects(()=>P('refund_quick',{payment_id:p4.id,amount:20}),/الخدمة اتنفذت أو الزيارة خلصت/);
L=await P('list',{patient_id:pat2});assert.equal(L.receipts.find(r=>r.payment_id===p4.id).before_service,false);
await db.exec('reset role');await q('delete from clinic_reception.invoices where id=$1',[inv9]);
// after the visit closed → same
await q("update clinic_reception.visits set status='completed',closed_at=now()+interval '2 seconds' where patient_id=$1",[pA]);
await db.exec('reset role');const vA=(await one("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,now(),now()+interval '30 minutes','arrived',$5) returning id",[live,pA,provider,service,id(1)])).id;
const visA=(await one("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by,status,closed_at) values($1,$2,$3,$4,'completed',now()+interval '2 seconds') returning id",[live,vA,pA,id(1)])).id;
await as(RC);await assert.rejects(()=>P('refund_quick',{payment_id:pre.id,amount:5}),/الخدمة اتنفذت أو الزيارة خلصت/);
await db.exec('reset role');await q("delete from clinic_reception.visits where id=$1",[visA]);await q("delete from clinic_reception.appointments where id=$1",[vA]);
// edge (coordinator): pay AFTER an execution → void → reopen the visit → still refused. The bridge patient's order was executed today;
// he pays a pure advance later; the order is voided (cancelled, completed_at kept) and its money becomes 2150 credit; the visit is
// reopened (status open, closed_at NULL). Same-day execution → never quick; the void credit is no receipt → never quick.
await as(RC);await cmd(live,'collect',{patient_id:pat,amount:60,method:'cash',shift_id:s4,reference:'PRE-6'});const p6=await one("select * from clinic_reception.payments where reference='PRE-6'");
await assert.rejects(()=>P('refund_quick',{payment_id:p6.id,amount:10}),/الخدمة اتنفذت أو الزيارة خلصت/,'executed earlier the same day');
await db.exec('reset role');await q("update clinic_reception.orders set status='cancelled' where id=$1",[order]);
await q("update clinic_reception.visits set status='completed',closed_at=now() where id=$1",[visit]);await q("update clinic_reception.visits set status='open',closed_at=null where id=$1",[visit]);
{const j=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values($1,'service_void_credit',gen_random_uuid(),'إلغاء خدمة بعد الدفع',$2,$3) returning id",[live,{patient_id:pat},id(3)])).id;await q("insert into clinic_reception.journal_lines values($1,'4110',106,0),($1,'2150',0,106)",[j]);}
await as(RC);await assert.rejects(()=>P('refund_quick',{payment_id:p6.id,amount:10}),/الخدمة اتنفذت أو الزيارة خلصت/,'void + reopen does not make it «before service»');
L=await P('list',{patient_id:pat});assert.ok(L.receipts.every(r=>!r.quick),'no quick receipt for that patient');assert.ok(+L.credit_free>=166,'the void credit is credit, but only through the approval path');
const lc=await one("select id from clinic_reception.payments where reference='LIVE-CASH'");assert.equal((await one('select clinic_reception.prepay_before_service($1) b',[lc.id])).b,false,'a receipt that paid an invoice is no advance');
// ---- «سبب التنفيذ من غير تحصيل»
await db.exec('reset role');const v2=(await one("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,source,created_by) values($1,$2,$3,$4,now(),now()+interval '30 minutes','arrived','phone',$5) returning id",[live,pat2,provider,service,id(1)])).id;
const vis2=(await one("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by) values($1,$2,$3,$4) returning id",[live,v2,pat2,id(1)])).id;
const ord=async(price,extra={})=>(await one("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,created_by) values($1,$2,$3,$4,$5,$6,$7) returning id",[live,vis2,service,provider,price,{name:'جلسة '+price},id(1)])).id;
const o1=await ord(200),o2=await ord(400);
await as(RC);let C=await P('execute_check',{order_ids:[o1]});assert.equal(C.live,true);assert.equal(C.needs_reason,false,'credit 530 covers 200');
C=await P('execute_check',{order_ids:[o1,o2]});assert.equal(C.needs_reason,true);assert.equal(+C.uncovered,70);assert.equal(C.orders.length,2);
await db.exec('reset role');await q("update clinic_reception.appointments set payer_kind='contract' where id=$1",[v2]);await as(RC);
C=await P('execute_check',{order_ids:[o1,o2]});assert.equal(C.needs_reason,false);assert.ok(C.orders.every(o=>o.exempt==='payer'));
await db.exec('reset role');await q("update clinic_reception.appointments set payer_kind=null,source='doctor_referral',referrer_kind='internal',referrer_provider_id=$2 where id=$1",[v2,provider]);await as(RC);
C=await P('execute_check',{order_ids:[o1,o2]});assert.equal(C.needs_reason,false);assert.ok(C.orders.every(o=>o.exempt==='own_case'));
await db.exec('reset role');await q("update clinic_reception.appointments set source='own_patient',referrer_kind=null,patient_owner_provider_id=gen_random_uuid() where id=$1",[v2]);await as(RC);
C=await P('execute_check',{order_ids:[o1,o2]});assert.equal(C.needs_reason,true,'another doctor\\'s case is not exempt');
await assert.rejects(()=>P('unpaid_reason',{order_ids:[o1,o2],reason:'لسه'}),/5 حروف/);
const ur=await P('unpaid_reason',{order_ids:[o1,o2],reason:'هيدفع بعد الكشف مع والده',uncovered:70,context:'execute_many'});assert.equal(ur.rows,2);
const au=await q("select detail from clinic_reception.audit where action='unpaid_execute_reason' order by id");assert.equal(au.length,2);assert.equal(au[0].detail.unpaid_execute_reason,'هيدفع بعد الكشف مع والده');
// ---- «أعمار رصيد المرضى»
await as(RC);await assert.rejects(()=>P('aging',{}),/للحسابات والإدارة/);
await db.exec('reset role');await q("update clinic_reception.journal set created_at=now()-interval '40 days' where source='patient_credit' and dimensions->>'payment_id'=$1",[pre.id]);
await as(3);const A=await P('aging',{});const ra=A.rows.find(r=>r.patient_id===pA);assert.equal(+ra.amount,270);assert.equal(ra.bucket,'30');assert.ok(ra.age_days>=40);assert.equal(ra.last_visit_at,null);
const r2=A.rows.find(r=>r.patient_id===pat2);assert.equal(r2.bucket,'0');assert.ok(r2.last_visit_at);assert.equal(+A.total,A.rows.reduce((a,r)=>a+ +r.amount,0));assert.equal(A.buckets['30'].count,1);
// ---- rollback: refused while quick refunds exist; after removing the fixtures it restores the exact bodies
await db.exec('reset role');const RB=fs.readFileSync(path.join(R,'supabase/rollbacks/20261214160000_prepay_refund_quick.rollback.sql'),'utf8');
await assert.rejects(()=>db.exec(RB),/استرداد مقدّم/);await db.exec('rollback');
await db.exec('delete from clinic_reception.prepay_quick_refunds');await db.exec(RB);
assert.equal((await one("select pg_get_functiondef('clinic_reception.financial_review_operation(uuid,jsonb,uuid)'::regprocedure) d")).d,before.fro,'exact financial_review_operation back');
assert.equal((await one("select pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) d")).d,before.guard,'exact cash_line_guard back');
assert.equal((await one("select to_regprocedure('public.clinic_reception_prepay(uuid,text,jsonb,uuid)') p")).p,null);assert.equal((await one("select to_regclass('clinic_reception.prepay_quick_refunds') t")).t,null);
await db.exec(M);await db.exec(RB);
await db.close();console.log('PASS prepay refund quick: reception refunds a cash advance before the service from her own receive-only drawer (same ledger shape as an approved refund, idempotent, audit), refusals (amount / drawer cash / no shift / non-cash / after service / after visit / pay-after-execution → void → reopen / non-advance receipt), maker≠checker + receive-only + guard unchanged otherwise, execute_check + unpaid_reason, credit aging, exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'prepay-refund-quick-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
