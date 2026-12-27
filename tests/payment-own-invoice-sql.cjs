// ci:fast
// 20261224340000 «كل دفعة لفاتورتها». The REAL reception ↔ finance bridge on PGlite (the setup of tests/cancel-refund-sql.cjs) + the real credit,
// arrival, holds, group-payment and follow-up functions. Every scenario runs BEFORE the file (the old wrong answer) and AFTER it; then the whole
// cancel-refund scenario runs again with the file on; then the rollback puts every function back exactly.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const base=fs.readFileSync(path.join(__dirname,'cancel-refund-sql.cjs'),'utf8');
const A0='// ---- أ) nothing paid',Z0='// ---- rollback: refused while operations exist',E0='})().catch(e=>{console.error(e);process.exit(1);});`';
for(const m of [A0,Z0,E0])assert.equal(base.split(m).length,2,'cancel-refund-sql.cjs markers moved: '+m);
const head=base.slice(0,base.indexOf(A0)).replace(/__dirname/g,JSON.stringify(__dirname)),old=base.slice(base.indexOf(A0),base.indexOf(Z0)),tail=base.slice(base.indexOf(E0)).replace(/cancel-refund-run-/,'payment-own-invoice-run-');
const mine=String.raw`
const part=(file,a,b)=>{const t=mig(file),i=t.indexOf(a);assert(i>=0,file+': '+a);const j=t.indexOf(b,i+a.length);assert(j>0,file+': '+b);return t.slice(i,j+b.length);};
const fnAs=(file,name,as)=>fnText(file,name).replace('create function '+name+'(','create or replace function '+(as||name)+'(');
const N='20261224340000',M2=mig(N),RB2=fs.readFileSync(path.join(R,'supabase/rollbacks/20261224340000_payment_own_invoice.rollback.sql'),'utf8'),LV2=fs.readFileSync(path.join(R,'tests/payment-own-invoice-live-rollback.sql'),'utf8');
assert.equal(btw(LV2,'-- >>> body >>>\n','\n-- <<< body <<<'),btw(M2,'-- >>> body (copied verbatim into tests/payment-own-invoice-live-rollback.sql) >>>\n','\n-- <<< body <<<'),'live dry-run body == migration body');
assert.equal(btw(LV2,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),btw(RB2,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),'live dry-run rollback == rollback file');assert.match(LV2.trim(),/rollback;$/);
// ---- the pieces the base setup does not load, from their own migrations
await db.exec('reset role;set check_function_bodies=off');
await db.exec(fnAs('20261204090000','clinic_reception.auto_credit_apply'));
await db.exec('create constraint trigger invoices_auto_credit after insert on clinic_reception.invoices deferrable initially deferred for each row execute function clinic_reception.auto_credit_apply()');
await db.exec(fnAs('20261205100000','clinic_reception.visit_to_collect','clinic_reception.visit_to_collect_before_held'));
await db.exec(fnAs('20261218230000','clinic_reception.visit_held'));await db.exec(fnAs('20261218230000','clinic_reception.visit_to_collect'));
await db.exec(part('20261205100000','create table clinic_reception.arrival_pay_later(',');'));await db.exec(fnAs('20261205100000','public.clinic_reception_arrival','clinic_reception.arrival_before_money_scope'));
await db.exec(part('20261122160000','create table clinic_reception.multi_receipts (',');'));await db.exec(fnAs('20261122160000','clinic_reception.collect_multi'));
await db.exec('create or replace function clinic_reception.family_ids(p uuid) returns uuid[] language sql stable as $f$select array[p]$f$');
await db.exec('alter table clinic_reception.appointments add column if not exists quantity integer not null default 1,add column if not exists continuation_of uuid;alter table clinic_reception.payments add column if not exists note text,add column if not exists receipt_no text,add column if not exists cross_patient boolean');
await db.exec(fnAs('20261120200000','clinic_reception.booking_order_terms'));await db.exec('create trigger booking_order_terms before insert on clinic_reception.orders for each row execute function clinic_reception.booking_order_terms();set check_function_bodies=on');
await as(1);const F=(await cmd(live,'service',{code:'OW-600',name:'خدمة 600',department:'جلدية',price:600,minutes:5,bom:[]})).id,T=(await cmd(live,'service',{code:'OW-1000',name:'خدمة 1000',department:'جلدية',price:1000,minutes:5,bom:[]})).id;
for(const c of ['OW-600','OW-1000']){await as(1);const a=(await cmd(live,'agreement',{provider_id:provider,service_code:c,rate:20,from:date,to:'2030-01-01',reference:'AG-'+c})).id;await as(3);await cmd(live,'agreement_review',{id:a,approve:true});}
const again=async(x,svc)=>{n++;await as(1);const a=(await cmd(live,'book',{patient_id:x.p,provider_id:provider,service_id:svc,starts_at:day(n)})).id,v=(await cmd(live,'arrive',{id:a,encounter_type:'session'})).id;return {p:x.p,a,v,o:(await q('select id from clinic_reception.orders where visit_id=$1',[v])).map(z=>z.id)};};
const exec=async x=>{await as(RC);await cmd(live,'execute',{id:x.o[0],location_id:loc,materials:[],additional_confirmed:true});return (await one('select id from clinic_reception.invoices where order_id=$1',[x.o[0]])).id;};
const due=async i=>+(await one('select clinic_reception.due($1) d',[i])).d,toCollect=async x=>+(await one('select clinic_reception.visit_to_collect($1) d',[x.v])).d;
const collect=async(x,p)=>{await as(RC);return cmd(live,'collect',{patient_id:x.p,method:'cash',shift_id:s4,reference:'OWN-'+(++ref),...p});};
const err=async f=>{try{await f();return '';}catch(e){return e.message;}};
const refundReq=async(pid,amt)=>{await as(RC);const id_=(await cmd(live,'request',{kind:'refund',subject_id:pid,amount:amt,reason:'استرداد تجربة',evidence:'تجربة',reference:'RF-'+(++ref),shift_id:s4})).id;await as(3);return err(()=>cmd(live,'request_review',{id:id_,approve:true,note:'تمام'}));};
const scenarios=async()=>{const o={};let r,a,b,i,j;
 // B1: pays 600 for visit A; visit B (1,000) is performed first
 a=await visitOf([F]);b=await again(a,T);await collect(a,{amount:600,visit_id:a.v});o.b1_left=[await toCollect(a),await toCollect(b)];j=await exec(b);i=await exec(a);o.b1_due=[await due(i),await due(j)];
 // the same without the screen's word: the amount names the visit
 a=await visitOf([F]);b=await again(a,T);await collect(a,{amount:600});j=await exec(b);i=await exec(a);o.b1_guess=[await due(i),await due(j)];
 // B2: cancels the unpaid visit B: A's 600 stays
 a=await visitOf([F]);b=await again(a,T);await collect(a,{amount:600,visit_id:a.v});r=(await CR(RC,'context',{visit_id:b.v,order_ids:b.o},null)).quote;o.b2_offer=+r.amount;o.b2_cash=r.options.some(z=>z.settle==='cash'&&z.ok);
 r=(await CR(RC,'context',{visit_id:a.v,order_ids:a.o},null)).quote;o.b2_own=[+r.amount,r.options.some(z=>z.settle==='cash'&&z.ok)];
 // B3: a paid invoice takes a second payment
 a=await visitOf([F]);i=await exec(a);await collect(a,{amount:600,invoice_id:i});const c3=await cash();o.b3_error=/مدفوعة بالكامل/.test(await err(()=>collect(a,{amount:600,invoice_id:i})));o.b3_taken=await cash()-c3;
 // … and a paid visit before it is performed, from a second window
 a=await visitOf([F]);await collect(a,{amount:600,visit_id:a.v});o.paid_visit=/مدفوعة بالكامل/.test(await err(()=>collect(a,{amount:600,visit_id:a.v,method:'pos'})));
 // a receipt whose money paid a standing invoice is not given back out of a free advance
 a=await visitOf([F]);i=await exec(a);const p1=(await collect(a,{amount:600,invoice_id:i,method:'pos'})).id;const p2=(await collect(a,{amount:300,method:'pos'})).id;o.receipt_standing=!!(await refundReq(p1,300));o.receipt_free=!(await refundReq(p2,300));
 // «استخدام رصيد» by hand does not take another open visit's money
 a=await visitOf([F]);b=await again(a,T);j=await exec(b);await collect(a,{amount:600,visit_id:a.v});await as(RC);o.hand=!!(await err(()=>cmd(live,'credit_apply',{invoice_id:j,patient_id:a.p,amount:600})));
 // A1: a free follow-up moved to another service
 a=await visitOf([F]);const f=async(svc)=>{n++;await as(1);const ap=(await cmd(live,'book',{patient_id:a.p,provider_id:provider,service_id:F,starts_at:day(n)})).id;await db.exec('reset role');await q('update clinic_reception.appointments set continuation_of=$2 where id=$1',[ap,a.o[0]]);
  await as(1);if(svc!==F){n++;await cmd(live,'reschedule',{id:ap,patient_id:a.p,provider_id:provider,service_id:svc,starts_at:day(n)});}const v=(await cmd(live,'arrive',{id:ap,encounter_type:'session'})).id;return +(await one('select price from clinic_reception.orders where visit_id=$1',[v])).price;};
 o.followup=[await f(F),await f(T)];return o;};
const names=(M2.match(/array\['(clinic_reception\.[^']+|arrival)', \$a\$/g)||[]).map(z=>z.split("'")[1]).map(z=>z==='arrival'?'clinic_reception.arrival_before_money_scope(uuid,text,jsonb)':z).filter((z,k,l)=>l.indexOf(z)===k);assert.equal(names.length,10);
const fnSnap=async()=>{await db.exec('reset role');const o={};for(const f of names)o[f]=(await one('select pg_get_functiondef($1::regprocedure) d',[f])).d;o.all=(await q("select p.oid::regprocedure::text||md5(p.prosrc) s from pg_proc p join pg_namespace x on x.oid=p.pronamespace where x.nspname='clinic_reception' order by 1")).map(z=>z.s).join();o.trg=(await q("select tgrelid::regclass||tgname t from pg_trigger where not tgisinternal order by 1")).map(z=>z.t).join();return o;};
const was=await fnSnap(),wrong=await scenarios();
assert.deepEqual(wrong,{b1_left:[0,400],b1_due:[600,400],b1_guess:[600,400],b2_offer:600,b2_cash:true,b2_own:[600,true],b3_error:false,b3_taken:600,paid_visit:false,receipt_standing:false,receipt_free:false,hand:false,followup:[0,0]},'the old answers (the test must fail without the file)');
await db.exec('reset role');await db.exec(M2);await rejects(()=>db.exec(M2),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const right=await scenarios();
assert.deepEqual(right,{b1_left:[0,1000],b1_due:[0,1000],b1_guess:[0,1000],b2_offer:0,b2_cash:false,b2_own:[600,true],b3_error:true,b3_taken:0,paid_visit:true,receipt_standing:true,receipt_free:true,hand:true,followup:[0,1000]});
await db.exec('reset role');
// every credit use names its payment and never more than the payment had; the books balance
assert.equal((await q("select 1 from clinic_reception.credit_uses u join clinic_reception.payments p on p.id=u.payment_id group by p.id,p.credit_amount having sum(u.amount)>p.credit_amount")).length,0);
assert((await q('select 1 from clinic_reception.credit_uses')).length>0);assert.equal((await q("select entry_id from clinic_finance.lines group by entry_id having sum(debit)<>sum(credit)")).length,0);
// a group payment with extra money: the extra is nobody's
{const a=await visitOf([F]),b=await again(a,T),i=await exec(a),j=await exec(b);await as(RC);const m=await call('clinic_reception_command',[live,'collect',{patient_id:a.p,method:'cash',shift_id:s4,reference:'OWN-G',amount:10},key()]).catch(()=>null);
 await db.exec('reset role');assert(m);const t=await one('select how,visit_id from clinic_reception.payment_visits where payment_id=$1',[m.id]);assert.equal(t.how,'unknown','two open visits owe and the amount fits neither');assert.equal(t.visit_id,null);
 const c=(await CR(RC,'context',{visit_id:b.v,order_ids:b.o},null)).quote;assert.equal(+c.amount,0,'money nobody named is not given back from either visit');}
for(const f of ['payment_left(uuid)','payment_tie(uuid,uuid,text)','credit_for_visit(uuid,uuid,uuid)'])assert.equal((await one("select has_function_privilege('authenticated','clinic_reception."+f+"','execute') x")).x,false);
for(const t of ['payment_visits','credit_uses','own_invoice_saved_defs'])assert.equal((await one("select has_table_privilege('authenticated','clinic_reception."+t+"','select') x")).x,false);
console.log('  scenarios: old answers wrong, new answers right');
// ---- the whole cancel & refund scenario again, with the file on
await db.exec("delete from clinic_reception.requests where kind='refund' and status='pending'");
`;
const end=String.raw`
await db.exec('reset role');await db.exec('begin');await db.exec("create or replace function clinic_reception.booking_order_terms() returns trigger language plpgsql as $f$begin return new;end $f$");await rejects(()=>db.exec(btw(RB2,'-- >>> rollback >>>\n','\n-- <<< rollback <<<')),/اتغيّرت بعد الملف ده/);await db.exec('rollback');
await db.exec(RB2);assert.deepEqual(await fnSnap(),was,'exact rollback');assert.equal((await one("select to_regclass('clinic_reception.payment_visits') t")).t,null);
await db.close();console.log('PASS payment-own-invoice: a payment stays with its visit, cancel & refund gives back only that, a paid invoice or visit takes nothing more, a follow-up is free for its own service, the old cancel & refund scenario still passes, exact rollback');
`;
let t=tail;if(process.env.STEP)t=t;
const file=path.join(require('os').tmpdir(),'payment-own-invoice-'+process.pid+'.cjs');
fs.writeFileSync(file,head+mine+old+end+t);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
