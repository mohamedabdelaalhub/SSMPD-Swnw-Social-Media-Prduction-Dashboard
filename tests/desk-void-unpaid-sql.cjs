// ci:fast
// 20261224160000 a service that was PERFORMED and NOT collected is corrected by the desk at once, with a written reason (owner's rule of
// 2026-12-24). Runs on the setup of tests/cancel-refund-sql.cjs (the REAL reception ↔ finance bridge, corrections, «إلغاء واسترداد») + the
// setup and migration of tests/package-session-return-sql.cjs, so the patched bodies are the ones that are there today.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const rd=n=>fs.readFileSync(path.join(__dirname,n),'utf8'),from=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,'marker moved: '+a);const j=s.indexOf(b,i+a.length);assert(j>0,'marker moved: '+b);return s.slice(i,j);};
const RAW='const body=String.raw`',cr=rd('cancel-refund-sql.cjs'),pk=rd('package-session-return-sql.cjs'),src=rd('reception-bridge.cjs');
const setup=from(cr,RAW,'// ---- أ) nothing paid').slice(RAW.length),setup2=from(pk,"{await db.exec('reset role');",'const LVP=').slice(1);
const prefix=src.slice(0,src.indexOf('// A legacy inventory use')).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=String.raw`
{const V=mig('20261224160000'),VRB=fs.readFileSync(path.join(R,'supabase/rollbacks/20261224160000_desk_void_unpaid.rollback.sql'),'utf8'),LVV=fs.readFileSync(path.join(R,'tests/desk-void-unpaid-live-rollback.sql'),'utf8');
const mid=(s,m)=>s.split('-- >>> '+m+' >>>\n')[1].split('\n-- <<< '+m+' <<<')[0];
assert.equal(mid(LVV,'body'),mid(V,'body'),'live dry-run body == migration body');assert.equal(mid(LVV,'rollback'),mid(VRB,'rollback'),'live dry-run rollback == rollback file');assert.match(LVV.trim(),/rollback;$/);
const v00=await pdefs();await db.exec(V);await rejects(()=>db.exec(V),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const WHY='سجّلت خدمة غلط للمريض';const direct=(x,o,extra)=>({visit_id:x.v,order_ids:o,settle:'none',reason_code:'other',reason_text:WHY,...extra});
const run=async o=>{await as(RC);await cmd(live,'execute',{id:o,location_id:loc,materials:[],additional_confirmed:true});return (await one("select id from clinic_reception.invoices where order_id=$1 and kind='service'",[o])).id;};
const acc=async(a,k,v)=>+(await one("select coalesce(sum(l.debit-l.credit),0)::float b from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where l.account=$1 and j.dimensions->>$2=$3",[a,k,v])).b;
const due=async i=>+(await one('select clinic_reception.due($1)::float d',[i])).d,ost=async o=>(await one('select status s from clinic_reception.orders where id=$1',[o])).s;
// ---- 1) no entity: performed, nothing collected → at once, with a written reason
const A=await visitOf(),ai=await run(A.o[0]);assert.equal(await due(ai),300);
let c=await CR(RC,'context',{visit_id:A.v,order_ids:A.o},null);assert.equal(c.services[0].state,'performed');assert.equal(c.quote.ok,true);assert.equal(c.quote.direct,true);assert.equal(+c.quote.amount,0);assert.equal(+c.quote.payer_amount,0);
for(const z of [{reason_code:'wrong_service',reason_text:null},{reason_text:'غلط'}])await rejects(()=>CR(RC,'submit',direct(A,A.o,z)),/اكتب إيه الغلطة/);assert.equal(await ost(A.o[0]),'completed');
const d0=await cash(),tk=key();let r=await CR(RC,'submit',direct(A,A.o),tk);assert.equal(r.status,'done');assert.equal(r.direct,true);assert.equal(r.performed,true);
assert.equal(await ost(A.o[0]),'cancelled');assert.equal(await due(ai),0);assert.equal(await cash(),d0,'drawer untouched');
for(const a of ['1122','2150','2120','5111'])assert.equal(await acc(a,'invoice_id',ai),0,a+' is back to zero');assert.equal((await acc('4110','invoice_id',ai))+(await acc('4192','invoice_id',ai)),0,'revenue is back to zero');
const q1=await one("select * from clinic_reception.requests where payload->>'cancel_refund'=$1",[r.id]);assert.equal(q1.status,'approved');assert.equal(q1.reviewed_by,null,'nobody is named as an approver');assert.equal(+q1.amount,300);assert.match(q1.reason,new RegExp(WHY));
assert.equal((await CR(RC,'submit',direct(A,A.o),tk)).replayed,true);await rejects(()=>CR(RC,'submit',direct(A,A.o)),/اختار الخدمة/);
assert.equal((await q("select 1 from clinic_reception.requests where kind='service_void' and status='pending'")).length,0,'no approval waits');
// ---- 2) an entity: its claim and the doctor's fee go back in the same step
await as(1);const ent=(await cmd(live,'entity',{name:'جهة تجربة',kind:'insurer'})).id;
const contract=async(code,coverage)=>{await as(1);const k=(await cmd(live,'entity_contract',{entity_id:ent,service_code:code,price:'300',coverage:String(coverage),from:date,to:'2030-01-01',reference:'EC-'+code,terms:'شروط تجربة'})).id;await as(3);await cmd(live,'entity_contract_review',{id:k,approve:true});return k;};
const kA=await contract('CR-A',80),kB=await contract('CR-B',100);
const covered=async(svc,k)=>{const x=await visitOf([svc]);await as(1);await cmd(live,'quote',{order_id:x.o[0],contract_id:k,authorization_ref:'AUTH-1'});return {...x,i:await run(x.o[0])};};
const claim=async i=>one('select amount::float a,paid::float p,contractual::float c,status s,snapshot->>$2 v from clinic_reception.claims where invoice_id=$1',[i,'voided']);
for(const [svc,k,share,payer] of [[svcA,kA,60,240],[svcB,kB,0,300]]){
 const E=await covered(svc,k);assert.deepEqual(await claim(E.i),{a:payer,p:0,c:0,s:'ready',v:null});assert.equal(await due(E.i),share);assert.equal(await acc('1123','invoice_id',E.i),payer);assert(await acc('2120','invoice_id',E.i)<0);
 c=await CR(RC,'context',{visit_id:E.v,order_ids:E.o},null);assert.equal(c.services[0].state,'performed');assert.equal(+c.services[0].amount,share);assert.equal(c.quote.direct,true);assert.equal(+c.quote.payer_amount,payer);
 r=await CR(RC,'submit',direct(E,E.o));assert.equal(r.status,'done');assert.equal(await ost(E.o[0]),'cancelled');assert.deepEqual(await claim(E.i),{a:payer,p:0,c:payer,s:'settled',v:'true'});
 for(const a of ['1122','1123','2150','2120','5111'])assert.equal(await acc(a,'invoice_id',E.i),0,a+' is back to zero, patient share '+share);assert.equal((await acc('4110','invoice_id',E.i))+(await acc('4192','invoice_id',E.i)),0);}
// … a claim that was already sent, or partly paid, stays with the accounts — and the general request still refuses a claim
for(const set of ["status='submitted'","paid=10"]){const E=await covered(svcA,kA);await q('update clinic_reception.claims set '+set+' where invoice_id=$1',[E.i]);
 c=await CR(RC,'context',{visit_id:E.v,order_ids:E.o},null);assert.equal(c.services[0].state,'blocked');assert.match(c.services[0].why,/مطالبة لجهة/);assert.equal(c.quote.ok,false);await rejects(()=>CR(RC,'submit',direct(E,E.o)),/مطالبة لجهة/);assert.equal(await ost(E.o[0]),'completed');}
const F=await covered(svcA,kA);await as(1);for(const extra of [{},{cancel_refund:r.id,direct:true}])await rejects(()=>cmd(live,'request',{kind:'service_void',subject_id:F.i,amount:1,reason:'تجربة طلب',evidence:'تجربة',...extra}),/مطالبة جهة/);
// ---- 3) the roads that do not change: money collected → one approval; not performed → no approval; money sitting as credit → approval
const P=await visitOf(),pi=await run(P.o[0]);await as(RC);await cmd(live,'collect',{patient_id:P.p,invoice_id:pi,amount:100,method:'cash',shift_id:s4,reference:'DV-'+(++ref)});
c=await CR(RC,'context',{visit_id:P.v,order_ids:P.o},null);assert.equal(c.quote.direct,false);assert.equal(+c.quote.amount,100);r=await CR(RC,'submit',direct(P,P.o,{settle:'cash'}));assert.equal(r.status,'waiting_approval');assert.equal(await ost(P.o[0]),'completed');
await as(3);await cmd(live,'request_review',{id:(await one('select request_id r from clinic_reception.cancel_refunds where id=$1',[r.id])).r,approve:true,note:'تمام'});assert.equal(await ost(P.o[0]),'cancelled');
const N=await visitOf();c=await CR(RC,'context',{visit_id:N.v,order_ids:N.o},null);assert.equal(c.quote.direct,false);r=await CR(RC,'submit',sub(N,N.o));assert.equal(r.status,'done');assert.equal(r.direct,false);
const K=await covered(svcA,kA);await pay(K,60);c=await CR(RC,'context',{visit_id:K.v,order_ids:K.o},null);
if(c.quote.direct)assert.fail('he paid: never direct');await rejects(()=>CR(RC,'submit',direct(K,K.o,{settle:'cash'})),/مطالبة لجهة/);
// ---- 4) performed before my shift, or no open shift of mine → the approval road as before
const O=await visitOf(),oi=await run(O.o[0]);await q("update clinic_reception.invoices set created_at=created_at-interval '2 days' where id=$1",[oi]);
c=await CR(RC,'context',{visit_id:O.v,order_ids:O.o},null);assert.equal(c.quote.direct,false);assert.equal(c.quote.ok,true);r=await CR(RC,'submit',sub(O,O.o));assert.equal(r.status,'waiting_approval');
// ---- 5) the doctor was already paid for it → not direct
const G=await visitOf(),gi=await run(G.o[0]);await db.exec('reset role');
if((await one("select to_regclass('clinic_finance.desk_payout_rx') t")).t===null)await db.exec("create table if not exists clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(),status text);create table clinic_finance.desk_payout_rx(payout_id uuid,rx_invoice_id uuid,doctor_key text,fee numeric)");
const dp=key();for(const k of await q("select attname a from pg_attribute where attrelid='clinic_finance.doctor_payouts'::regclass and attnum>0 and attnotnull and attname not in ('id','status')"))await db.exec('alter table clinic_finance.doctor_payouts alter column '+k.a+' drop not null');await db.exec("set session_replication_role=replica");await db.query("insert into clinic_finance.doctor_payouts(id,status) values($1,'approved')",[dp]);await db.exec("set session_replication_role=origin");
await db.query("insert into clinic_finance.desk_payout_rx(payout_id,rx_invoice_id,doctor_key,fee) values($1,$2,'k',60)",[dp,gi]);assert.equal((await CR(RC,'context',{visit_id:G.v,order_ids:G.o},null)).quote.direct,false);
await db.exec('reset role');await db.query("update clinic_finance.doctor_payouts set status='rejected' where id=$1",[dp]);assert.equal((await CR(RC,'context',{visit_id:G.v,order_ids:G.o},null)).quote.direct,true);
// ---- 6) the finance manager: one row each, «راجعت», the maker never
let ib=await inbox(3),rows=ib.requests.filter(z=>z.source==='cancel_refund'&&z.direct);assert.equal(rows.length,3);assert.deepEqual(rows.map(z=>+z.amount),[300,300,300]);assert.deepEqual(rows.map(z=>+z.payer_amount),[0,240,300]);assert.equal(rows[0].reason,WHY);
await as(RC);await rejects(()=>call('clinic_finance_cancel_refund_review',[rows[0].id,null]),/للحسابات فقط/);
await db.exec('reset role');await rejects(()=>db.exec(VRB),/لسه ما اتراجعتش/);await db.exec('rollback');
const c0=ib.counts.requests;for(const z of rows){await as(3);assert.equal((await call('clinic_finance_cancel_refund_review',[z.id,'تمام'])).status,'reviewed');}
ib=await inbox(3);assert.equal(ib.requests.filter(z=>z.direct).length,0);assert.equal(ib.counts.requests,c0-3);
await as(3);await rejects(()=>call('clinic_finance_cancel_refund_review',[r.id,null]),/غير موجودة/);
// ---- 7) closed to clients; every entry balances; the exact rollback; then the WHOLE live dry-run file
await db.exec('reset role');for(const f of ['void_direct_ok(uuid,uuid)','void_direct_apply(uuid,uuid,uuid,text)'])assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') p",['clinic_reception.'+f])).p,false);
assert.equal((await q("select entry_id from clinic_finance.lines group by entry_id having sum(debit)<>sum(credit)")).length,0);assert.equal((await q("select entry_id from clinic_reception.journal_lines group by entry_id having sum(debit)<>sum(credit)")).length,0);
await db.exec(VRB);assert.equal(await pdefs(),v00,'every function is back to its exact text');
await db.close();console.log('desk-void-unpaid-sql ok');}}
})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'void-unpaid-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+(setup+'\n{'+setup2+body).replace(/\$\{ROOT\}/g,JSON.stringify(path.resolve(__dirname,'..'))));try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
