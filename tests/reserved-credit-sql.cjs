// ci:fast
// 20261226030000: money that waits for the machine number of «إلغاء واسترداد» cannot be spent meanwhile. The REAL reception ↔ finance bridge on
// PGlite (the setup of tests/cancel-refund-sql.cjs). The same scenario runs BEFORE the file (both doors open) and AFTER it, then the rollback.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const base=fs.readFileSync(path.join(__dirname,'cancel-refund-sql.cjs'),'utf8');
const A0='// ---- أ) nothing paid',E0='})().catch(e=>{console.error(e);process.exit(1);});`';
for(const m of [A0,E0])assert.equal(base.split(m).length,2,'cancel-refund-sql.cjs markers moved: '+m);
const head=base.slice(0,base.indexOf(A0)).replace(/__dirname/g,JSON.stringify(__dirname)),tail=base.slice(base.indexOf(E0)).replace(/cancel-refund-run-/,'reserved-credit-run-');
const mine=String.raw`
const N='20261226030000',M2=mig(N),RB2=fs.readFileSync(path.join(R,'supabase/rollbacks/20261226030000_reserved_credit.rollback.sql'),'utf8'),LV2=fs.readFileSync(path.join(R,'tests/reserved-credit-live-rollback.sql'),'utf8');
for(const [a,b,f,w] of [['-- >>> body >>>\n','\n-- <<< body <<<',M2,'body'],['-- >>> rollback >>>\n','\n-- <<< rollback <<<',RB2,'rollback']])assert.equal(btw(LV2,a,b),btw(f,a,b),'live dry-run == file: '+w);
assert.match(LV2.trim(),/rollback;$/);
const err=async f=>{try{await f();return '';}catch(e){return e.message;}};
const due=async i=>+(await one('select clinic_reception.due($1) d',[i])).d;
const rsvDefs=async()=>{await db.exec('reset role');return (await q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') s from pg_proc p join pg_namespace x on x.oid=p.pronamespace where x.nspname in ('clinic_reception','public') and p.prokind='f' order by 1")).map(z=>z.s);};
// a card payment, cancelled and waiting for its number, and a second performed service of the same patient
const waiting=async()=>{const x=await visitOf();await pay(x,300,'pos');const r=await CR(RC,'submit',sub(x,x.o,'pos'));assert.equal(r.status,'awaiting_machine');assert.equal(await credit(x),0);
 n++;await as(1);const a=(await cmd(live,'book',{patient_id:x.p,provider_id:provider,service_id:svcA,starts_at:day(n)})).id,v=(await cmd(live,'arrive',{id:a,encounter_type:'session'})).id,o=(await one('select id from clinic_reception.orders where visit_id=$1',[v])).id;
 await as(RC);await cmd(live,'execute',{id:o,location_id:loc,materials:[],additional_confirmed:true});return {...x,r,i:(await one('select id from clinic_reception.invoices where order_id=$1',[o])).id,pid:(await one('select id from clinic_reception.payments where patient_id=$1',[x.p])).id};};
const use=async(x,amount)=>{await as(RC);return err(()=>cmd(live,'credit_apply',{invoice_id:x.i,patient_id:x.p,amount}));};
const ask=async(x,amount)=>{await as(RC);return (await cmd(live,'request',{kind:'refund',subject_id:x.pid,amount,reason:'استرداد تجربة',evidence:'تجربة',reference:'RF-'+(++ref),shift_id:s4})).id;};
const decide=async(id_,approve)=>{await as(3);return err(()=>cmd(live,'request_review',{id:id_,approve,note:'تمام'}));};
const finish=async x=>err(()=>CR(RC,'finish',{id:x.r.id,op:'void',reference:'VOID-'+(++ref)}));
// ---- before: both doors take the money, and the real refund cannot be written down any more
let x=await waiting();assert.equal(await use(x,300),'');assert.match(await finish(x),/بقى أقل من المبلغ/);
x=await waiting();assert.equal(await decide(await ask(x,300),true),'');assert.match(await finish(x),/بقى أقل من المبلغ/);
const s0=await rsvDefs();await db.exec(M2);const s1=await rsvDefs();assert.deepEqual(s1.filter(z=>!s0.includes(z)).map(z=>z.split('(')[0]).sort(),['clinic_reception.financial_review_operation','clinic_reception.payment_operation']);assert.equal(s1.length,s0.length);
await rejects(()=>db.exec(M2),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
// ---- after: neither can; the machine number is accepted
x=await waiting();const j0=(await one('select count(*)::int c from clinic_reception.journal')).c;assert.match(await use(x,300),/المتاح من رصيد المريض 0\.00 ج\.م بس — الباقي محجوز/);assert.equal(await due(x.i),300);
const rq=await ask(x,300);assert.match(await decide(rq,true),/محجوزة لـ«إلغاء واسترداد»/);assert.equal((await one('select status from clinic_reception.requests where id=$1',[rq])).status,'pending');assert.equal((await one('select count(*)::int c from clinic_reception.journal')).c,j0,'nothing posted');
assert.equal(await decide(rq,false),'','refusing it still works');assert.equal(await finish(x),'');assert.equal(await bal(x),0);
// money beside the reserved part is still free, to the pound
x=await waiting();await pay(x,120);assert.match(await use(x,121),/المتاح من رصيد المريض 120\.00 ج\.م بس/);assert.equal(await use(x,120),'');assert.equal(await due(x.i),180);assert.equal(await finish(x),'');assert.equal(await bal(x),0);
// a refund request that waits for its approval is kept too, and it is approved as always
x=await waiting();await CR(RC,'keep_credit',{id:x.r.id,reason:'المريض غيّر رأيه'});const r2=await ask(x,200);assert.match(await use(x,101),/المتاح من رصيد المريض 100\.00 ج\.م بس/);assert.equal(await use(x,100),'');assert.equal(await decide(r2,true),'');assert.equal(await bal(x),0);
// more than the patient has at all: the old words
x=await waiting();await CR(RC,'keep_credit',{id:x.r.id,reason:'المريض غيّر رأيه'});assert.match(await use(x,301),/تتجاوز الرصيد أو المديونية/);assert.equal(await use(x,300),'');
assert.equal((await q('select entry_id from clinic_reception.journal_lines group by entry_id having sum(debit)<>sum(credit)')).length,0);
await db.exec('reset role');await db.exec(RB2);assert.deepEqual(await rsvDefs(),s0,'rollback: every function and right as it was');await rejects(()=>db.exec(RB2),/الملف مش متطبق/);await db.exec('rollback');
await db.close();console.log('PASS reserved credit: use by hand + separate refund refused while the machine number is awaited; free part, keep as credit, approval and finish work; exact rollback');
`;
const file=path.join(require('os').tmpdir(),'reserved-credit-src-'+process.pid+'.cjs');
fs.writeFileSync(file,head+mine+tail);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
