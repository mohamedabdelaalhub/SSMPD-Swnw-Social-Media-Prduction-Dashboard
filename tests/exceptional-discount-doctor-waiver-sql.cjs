// ci:fast
// 20261214170000 «خصم استثنائي + تنازل الطبيب عن أتعابه» (owner GO 2026-12-14). PGlite, reception bridge boot (real reception commands
// + execute), the REAL live fee_rate (20261202230000 → 20261210900000 → 20261210910000, md5 checked at each step), the real
// platform_cut / referral_cut / order_is_offer / booking_discount_max / money_scope / report_my_doctor_keys, and service_operation's fee
// line patched to fee_rate exactly as 20261202230000 does. Checks: the exceptional discount (above the 30% ceiling, bands ≤50 GM/FM/SA,
// >50 SA only, maker ≠ checker, reason, reject reason, withdraw), the doctor waiver (share on the net after the centre discount, the
// doctor confirms from his own account / the super admin records it with a reference / the doctor files it himself → at once; GM and
// accountant refused), the line discount = centre + doctor parts, execution → doctor_fee 0 and the right net, no stacking (generic
// discount refused while a relief is pending; a line with another discount, a package, an insurance quote refused), the contract term
// (accountant requests, maker ≠ checker, GM approves → fee 0 on the next executions, per-line waiver refused, ended by FM), the reads
// (lines: no share for reception; pending; visit_split; waived_lines with fee 0 + flag), audit, the exact rollback, live body == migration body.
const boot=require('./helpers/reception-bridge.cjs'),prereqs=require('./helpers/line-relief-prereqs.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const MIG=fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261214170000_exceptional_discount_doctor_waiver.rollback.sql','utf8');
{const L=fs.readFileSync('tests/exceptional-discount-doctor-waiver-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/rollback;$/);}
(async()=>{const x=await boot([]),{db,as,call,key,id}=x;
try{
 const owner=async(q,v)=>{await db.exec('reset role');return (await db.query(q,v)).rows;};
 await db.exec('reset role');
 // ---------- live-shaped prerequisites (the real functions + the live fee_rate, md5-checked) ----------
 await db.exec(`insert into admins(id,name,role) values('${id(5)}','المدير العام','general_manager'),('${id(6)}','د. متنازل','sono_doctor'),('${id(7)}','رسبشن تاني','reception');`);
 const feeBefore=await prereqs(db);
 // ---------- the migration ----------
 assert.equal((await db.query("select to_regprocedure('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)') p")).rows[0].p,null);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 assert.match((await db.query("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).rows[0].d,/case when clinic_reception\.fee_waived\(p_order, p_contract\) then 0::numeric else coalesce\(\(/);
 // ---------- fixture: workspace, members, a doctor with a 40% contract, 9 open visits ----------
 await as(1);const w=await call('clinic_reception_bootstrap');const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]);
 const LR=(a,p,k=key())=>call('clinic_reception_line_relief',[w,a,p||{},k]);
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 let s=await call('clinic_reception_snapshot',[w,day,day]);const pro=s.providers[0].id;
 await cmd('member',{admin_id:id(4),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(7),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(2),capabilities:['view','review']});
 await cmd('service',{code:'KSHF',name:'كشف استشاري',department:s.providers[0].department,price:1000,minutes:15,bom:[]});
 await cmd('service',{code:'SESS',name:'جلسة',department:s.providers[0].department,price:800,minutes:15,bom:[]});
 const ag=(await cmd('agreement',{provider_id:pro,service_code:'KSHF',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-W'})).id;
 const ag2=(await cmd('agreement',{provider_id:pro,service_code:'SESS',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-S'})).id;
 await as(2);await cmd('agreement_review',{id:ag,approve:true});await cmd('agreement_review',{id:ag2,approve:true});
 const C=(await owner("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,status,payload,created_by,token) values('EMP-DOC','د. متنازل','KSHF','2020-01-01','2030-12-31',40,'performed','service','none','proportional_revenue','C-W','active','{}',$1,gen_random_uuid()) returning id",[id(1)]))[0].id;
 await owner("update clinic_reception.doctor_agreements set finance_contract_id=$1 where id in ($2,$3)",[C,ag,ag2]);
 await owner("update clinic_reception.providers set doctor_key='EMP-DOC' where id=$1",[pro]);await owner("insert into clinic_people.people(admin_id,doctor_key) values($1,'EMP-DOC')",[id(6)]);
 await as(1);await cmd('availability',{provider_id:pro,starts_at:new Date(Date.now()-3600e3).toISOString(),ends_at:new Date(Date.now()+12*3600e3).toISOString()});
 s=await call('clinic_reception_snapshot',[w,day,day]);const K=s.services.find(v=>v.code==='KSHF').id,S=s.services.find(v=>v.code==='SESS').id;
 const pats=(await owner("select id from clinic_reception.patients where workspace_id=$1 order by file_no",[w])).map(r=>r.id);
 let slot=0;const visit=async(svc,i)=>{await as(4);const b=(await cmd('book',{patient_id:pats[i%pats.length],provider_id:pro,service_id:svc,starts_at:new Date(Math.ceil(Date.now()/900e3)*900e3+(slot++)*900e3).toISOString(),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
  const v=(await cmd('arrive',{id:b})).id;return (await owner('select id from clinic_reception.orders where visit_id=$1',[v]))[0].id;};
 const O=[];for(let i=0;i<9;i++)O.push(await visit(i===8?S:K,i));
 const ord=async o=>(await owner('select * from clinic_reception.orders where id=$1',[o]))[0];
 const rate=async o=>Number((await owner('select clinic_reception.fee_rate($1,$2,40) r',[o,C]))[0].r);
 // ---------- 1) exceptional discount ----------
 await as(4);
 await assert.rejects(()=>LR('discount_request',{order_id:O[0],percent:30,reason:'حالة إنسانية'}),/فوق 30 ٪/,'≤ the normal ceiling → normal path');
 await assert.rejects(()=>LR('discount_request',{order_id:O[0],percent:45,reason:'لأ'}),/اكتب السبب/);
 await assert.rejects(()=>LR('discount_request',{order_id:O[0],percent:101,reason:'حالة إنسانية'}),/لحد 100/);
 const tk=key();let d1=await LR('discount_request',{order_id:O[0],percent:45,reason:'حالة إنسانية — قريب موظف'},tk);
 assert.equal(d1.status,'pending');assert.equal(d1.band,'manager');assert.equal(+d1.amount,450);
 assert.equal((await LR('discount_request',{order_id:O[0],percent:45,reason:'حالة إنسانية — قريب موظف'},tk)).id,d1.id,'same token replays');
 await assert.rejects(()=>LR('discount_request',{order_id:O[0],percent:50,reason:'طلب تاني على نفس الخدمة'}),/طلب خصم استثنائي بالفعل/);
 await assert.rejects(()=>cmd('discount',{id:O[0],percent:5,reason:'خصم عادي'}),/خصم استثنائي أو تنازل طبيب/,'no other discount while pending');
 await assert.rejects(()=>LR('decide',{id:d1.id,approve:true}),/إنت اللي عامله/,'maker ≠ checker');
 await as(2);await assert.rejects(()=>LR('decide',{id:d1.id,approve:true}),/الموافقة للسوبر أدمن أو المدير العام أو المدير المالي/,'accountant cannot approve');
 await as(6);await assert.rejects(()=>LR('decide',{id:d1.id,approve:true}),/الموافقة للسوبر أدمن/,'doctor cannot approve a discount');
 await as(3);let pend=await LR('pending',{});assert(pend.items.some(i=>i.id===d1.id&&i.can_decide),'FM sees it to decide');
 d1=await LR('decide',{id:d1.id,approve:true,note:'موافق'});assert.equal(d1.status,'approved');assert.equal(+(await ord(O[0])).discount,45);
 // > 50% → super admin only
 await as(4);let d2=await LR('discount_request',{order_id:O[1],percent:60,reason:'حالة خاصة جداً'});assert.equal(d2.band,'owner');
 await as(5);await assert.rejects(()=>LR('decide',{id:d2.id,approve:true}),/فوق 50٪ موافقته للسوبر أدمن بس/);await as(3);await assert.rejects(()=>LR('decide',{id:d2.id,approve:true}),/فوق 50٪/);
 await as(5);assert.equal((await LR('pending',{})).items.some(i=>i.id===d2.id),false,'GM does not get the >50% one');
 await as(1);d2=await LR('decide',{id:d2.id,approve:true});assert.equal(d2.status,'approved');assert.equal(+(await ord(O[1])).discount,60);
 // reject needs a reason; withdraw by the maker only
 await as(4);let d3=await LR('discount_request',{order_id:O[2],percent:40,reason:'طلب للرفض'});
 await as(5);await assert.rejects(()=>LR('decide',{id:d3.id,approve:false}),/سبب الرفض/);d3=await LR('decide',{id:d3.id,approve:false,note:'مش مقنع'});assert.equal(d3.status,'rejected');assert.equal(+(await ord(O[2])).discount,0);
 await as(4);const d4=await LR('discount_request',{order_id:O[2],percent:40,reason:'طلب للسحب'});await as(7);await assert.rejects(()=>LR('cancel',{id:d4.id}),/اللي طلب بس/);
 await as(4);assert.equal((await LR('cancel',{id:d4.id})).status,'cancelled');
 // ---------- 2) doctor waiver ----------
 // on O[0]: net after the centre's 45% = 550 → share 40% = 220 = 22% of the line
 const w1=await LR('waiver_request',{order_id:O[0],reason:'الدكتور متنازل — قريبه'});assert.equal(w1.status,'pending');assert.equal(w1.amount,undefined,'reception does not see the doctor share');
 await as(5);await assert.rejects(()=>LR('decide',{id:w1.id,approve:true}),/الدكتور نفسه/,'GM cannot confirm');
 await as(2);await assert.rejects(()=>LR('decide',{id:w1.id,approve:true}),/الدكتور نفسه/,'accountant cannot confirm');
 await as(6);pend=await LR('pending',{});const pi=pend.items.find(i=>i.id===w1.id);assert(pi&&pi.can_decide&&pi.as_doctor,'the doctor sees it to confirm');
 assert.equal(await rate(O[0]),40,'fee rate unchanged before the confirmation');
 let c1=await LR('decide',{id:w1.id,approve:true});assert.equal(c1.status,'approved');assert.equal(c1.confirm_mode,'doctor');assert.equal(+c1.percent,22);assert.equal(+c1.amount,220);
 assert.equal(+(await ord(O[0])).discount,67,'line = 45 centre + 22 doctor');assert.equal(await rate(O[0]),0,'fee_rate 0 on the waived line');
 await as(4);await assert.rejects(()=>LR('waiver_request',{order_id:O[0],reason:'تاني على نفس الخدمة'}),/عليها تنازل بالفعل/);
 // execute → doctor fee 0, revenue = 1000 − 670
 await cmd('execute',{id:O[0]});let e0=await ord(O[0]);assert.equal(e0.status,'completed');assert.equal(+e0.doctor_fee,0);assert.equal(+e0.net_revenue,330);
 assert.equal((await owner("select count(*)::int n from clinic_reception.journal where source='doctor_fee' and source_id=$1",[O[0]]))[0].n,0,'no doctor fee posted');
 // a normal line executes with the normal fee (unchanged): O[5] 1000 × 40% = 400
 await cmd('execute',{id:O[5]});assert.equal(+(await ord(O[5])).doctor_fee,400);
 // super admin records the doctor's confirmation (reference required) on O[3]
 const w2=await LR('waiver_request',{order_id:O[3],reason:'تنازل بالتليفون'});
 await as(1);await assert.rejects(()=>LR('decide',{id:w2.id,approve:true}),/مرجع تأكيد الدكتور/);
 const c2=await LR('decide',{id:w2.id,approve:true,confirm_ref:'مكالمة مع الدكتور 10:30'});assert.equal(c2.confirm_mode,'recorded');assert.equal(+c2.percent,40);assert.equal(+(await ord(O[3])).discount,40);
 // the doctor files it himself → confirmed at once
 await as(6);const w3=await LR('waiver_request',{order_id:O[4],reason:'متنازل عن الكشف ده'});assert.equal(w3.status,'approved');assert.equal(w3.confirm_mode,'doctor');assert.equal(+(await ord(O[4])).discount,40);
 // the doctor may reject a waiver filed for him
 await as(4);const w4=await LR('waiver_request',{order_id:O[1],reason:'طلب تنازل للرفض'});await as(6);await assert.rejects(()=>LR('decide',{id:w4.id,approve:false}),/سبب الرفض/);
 assert.equal((await LR('decide',{id:w4.id,approve:false,note:'مش متنازل'})).status,'rejected');assert.equal(+(await ord(O[1])).discount,60);
 // centre approved AFTER a confirmed waiver: O[4] has 40% doctor → a 61% exceptional would make 101% → refused at request
 await as(4);await assert.rejects(()=>LR('discount_request',{order_id:O[4],percent:61,reason:'كتير أوي'}),/أكتر من سعر الخدمة/);
 const d5=await LR('discount_request',{order_id:O[4],percent:35,reason:'مع تنازل الدكتور'});await as(3);await LR('decide',{id:d5.id,approve:true});assert.equal(+(await ord(O[4])).discount,75);
 // ---------- 3) no stacking / exclusions ----------
 await as(4);await cmd('discount',{id:O[6],percent:5,reason:'خصم عادي صغير'});assert.equal(+(await ord(O[6])).discount,5);
 await assert.rejects(()=>LR('discount_request',{order_id:O[6],percent:40,reason:'فوق الخصم العادي'}),/عليها خصم تاني/);
 await assert.rejects(()=>LR('waiver_request',{order_id:O[6],reason:'فوق الخصم العادي'}),/عليها خصم تاني/);
 await owner("update clinic_reception.appointments set payer_kind='contract' where id=(select appointment_id from clinic_reception.visits where id=(select visit_id from clinic_reception.orders where id=$1))",[O[7]]);
 await as(4);await assert.rejects(()=>LR('discount_request',{order_id:O[7],percent:40,reason:'على التأمين'}),/جهة تعاقد \/ تأمين/);
 await assert.rejects(()=>LR('waiver_request',{order_id:O[7],reason:'على التأمين'}),/جهة تعاقد \/ تأمين/);
 await assert.rejects(()=>LR('discount_request',{order_id:O[0],percent:40,reason:'بعد التنفيذ'}),/قبل التحصيل بس/);
 // ---------- 4) reads ----------
 let L=await LR('lines',{});const l3=L.lines.find(l=>l.order_id===O[3]);assert(l3,'line listed');assert.equal(L.can_request,true);assert.equal(l3.share,null,'reception: no doctor share');
 assert.equal(L.lines.find(l=>l.order_id===O[2]).block,null);assert.match(L.lines.find(l=>l.order_id===O[6]).block,/خصم تاني/);
 await as(3);L=await LR('lines',{});assert.equal(+L.lines.find(l=>l.order_id===O[2]).share.share,400,'FM sees the share');assert.equal(L.approver,'manager');
 await as(1);assert.equal((await LR('lines',{})).approver,'owner');
 await as(4);const vs=await LR('visit_split',{visit_id:e0.visit_id});assert.equal(+vs.centre,450);assert.equal(+vs.waiver,220);
 await assert.rejects(()=>LR('waived_lines',{}),/للحسابات والدكتور نفسه/,'reception: no statement');
 await as(3);let WL=await LR('waived_lines',{});assert.equal(WL.lines.length,3);const wl0=WL.lines.find(l=>l.order_id===O[0]);assert.equal(+wl0.doctor_fee,0);assert.equal(wl0.flag,'تنازل عن أتعاب الخدمة دي');assert.equal(wl0.executed,true);
 await as(6);assert.equal((await LR('waived_lines',{})).lines.length,3,'the doctor sees his own');
 // ---------- 5) contract term ----------
 await as(4);await assert.rejects(()=>LR('term_request',{contract_id:C,service_code:'SESS',reason:'تنازل دائم'}),/بتطلبه الحسابات/);
 await as(2);await assert.rejects(()=>LR('term_request',{contract_id:C,service_code:'NOPE',reason:'تنازل دائم'}),/اختار الخدمة/);
 const t1=await LR('term_request',{contract_id:C,service_code:'SESS',reason:'الدكتور شريك — الجلسات من غير أتعاب'});assert.equal(t1.status,'pending');
 await assert.rejects(()=>LR('term_request',{contract_id:C,service_code:'SESS',reason:'تاني نفس الحاجة'}),/بالفعل/);
 await assert.rejects(()=>LR('term_decide',{id:t1.id,approve:true}),/الموافقة للسوبر أدمن/,'accountant cannot approve');
 assert.equal(await rate(O[8]),40,'before approval: normal rate');
 await as(3);let T=await LR('terms',{});assert.equal(T.can_decide,true);assert(T.contracts.some(k=>k.id===C));assert(T.services.some(v=>v.code==='SESS'));
 await as(5);const t1a=await LR('term_decide',{id:t1.id,approve:true});assert.equal(t1a.status,'active');assert.equal(await rate(O[8]),0,'term → fee_rate 0 for that contract + service');
 assert.equal(await rate(O[2]),40,'other service of the same contract unchanged');
 await as(4);await assert.rejects(()=>LR('waiver_request',{order_id:O[8],reason:'تنازل على جلسة'}),/مفيش أتعاب للدكتور/);
 assert.equal((await LR('lines',{})).lines.find(l=>l.order_id===O[8]).waivable,false,'lines: not waivable under a term (no «تنازل الطبيب» button)');
 await cmd('execute',{id:O[8]});assert.equal(+(await ord(O[8])).doctor_fee,0);assert.equal(+(await ord(O[8])).net_revenue,800,'patient price unchanged with a term');
 await as(3);WL=await LR('waived_lines',{});assert(WL.lines.some(l=>l.order_id===O[8]&&l.source==='term'&&l.flag==='تنازل دائم في العقد'&&+l.doctor_fee===0));
 await assert.rejects(()=>LR('term_end',{id:t1.id}),/سبب الإنهاء/);assert.equal((await LR('term_end',{id:t1.id,note:'العقد اتغير'})).status,'ended');
 assert.equal(+(await ord(O[8])).doctor_fee,0,'past execution unchanged');
 // a request withdrawn by its maker; rejected by a decider with a reason
 await as(2);const t2=await LR('term_request',{contract_id:C,service_code:'KSHF',reason:'كشف من غير أتعاب'});await as(3);await assert.rejects(()=>LR('term_cancel',{id:t2.id}),/اللي طلب بس/);
 await as(2);assert.equal((await LR('term_cancel',{id:t2.id})).status,'cancelled');
 // ---------- audit ----------
 const acts=(await owner("select distinct action from clinic_reception.audit where action like 'line_relief_%' or action like 'doctor_fee_waiver_term_%' order by 1")).map(r=>r.action);
 for(const a of ['line_relief_discount_request','line_relief_discount_approved','line_relief_discount_rejected','line_relief_discount_cancelled','line_relief_waiver_request','line_relief_waiver_approved','line_relief_waiver_rejected','doctor_fee_waiver_term_request','doctor_fee_waiver_term_active','doctor_fee_waiver_term_ended','doctor_fee_waiver_term_cancelled'])assert(acts.includes(a),'audit '+a);
 assert.equal((await owner("select has_function_privilege('anon','public.clinic_reception_line_relief(uuid,text,jsonb,uuid)','execute') x"))[0].x,false);
 // ---------- rollback: refused while applied; exact after removing the fixtures ----------
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/اتطبّق على خدمة/);await db.exec('rollback');
 await db.exec("delete from clinic_reception.line_reliefs where status='approved'");await assert.rejects(()=>db.exec(RB),/تنازل دائم/);await db.exec('rollback');
 await db.exec("delete from clinic_finance.doctor_fee_waiver_terms where status in ('active','ended')");await db.exec(RB);
 assert.equal((await db.query("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).rows[0].d,feeBefore,'fee_rate exact text back');
 for(const t of ['clinic_reception.line_reliefs','clinic_finance.doctor_fee_waiver_terms','clinic_reception.line_relief_saved_defs'])assert.equal((await db.query('select to_regclass($1) t',[t])).rows[0].t,null,t+' dropped');
 assert.equal((await db.query("select count(*)::int n from pg_trigger where tgname='line_relief_no_other_discount'")).rows[0].n,0);
 await db.exec(MIG);await db.exec(RB);assert.equal((await db.query("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).rows[0].d,feeBefore,'apply + rollback again: exact');
 console.log('PASS exceptional discount + doctor waiver: bands (≤50 GM/FM/SA, >50 SA), maker ≠ checker, doctor confirms / SA records with a reference / doctor self-files, line discount = centre + doctor parts, execution fee 0 + net, no stacking, insurance excluded, contract term (fee 0, price unchanged, ended), reads (no share for reception, split, waived lines with fee 0 + flag), audit, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
