// ci:fast
// 20261222130000 a voided PACKAGE session goes back to its package (owner 2026-12-22 «موافق ترجع جلسة للباكج»). Runs on the setup of
// tests/cancel-refund-sql.cjs (the REAL reception ↔ finance bridge, corrections, holds, «إلغاء واسترداد») + the REAL accounts-corrections
// numbers and doctor-debt wrap, the REAL «خصم من باكج بعد التنفيذ», and the REAL posting of «تنازل الطبيب» on a package session.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const cr=fs.readFileSync(path.join(__dirname,'cancel-refund-sql.cjs'),'utf8'),mark='// ---- أ) nothing paid';
assert(cr.includes(mark)&&cr.includes('const body=String.raw`'),'cancel-refund-sql.cjs setup markers moved; update this test');
const setup=cr.slice(cr.indexOf('const body=String.raw`')+'const body=String.raw`'.length,cr.indexOf(mark));
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');
const prefix=src.slice(0,src.indexOf('// A legacy inventory use')).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=String.raw`
{await db.exec('reset role');
const F67=mig('20261206700000'),between=(t,a,b)=>{const i=t.indexOf(a);assert(i>=0,a);return t.slice(i,t.indexOf(b,i)+b.length);};
await db.exec("alter table clinic_reception.requests add column if not exists reviewed_at timestamptz");
await db.exec(fnText('20261206700000','clinic_reception.correction_impact'));await db.exec(fnText('20261206700000','clinic_reception.correction_doctor_receivable'));
await db.exec("create or replace function clinic_finance.is_owner_override() returns boolean language sql as $f$select false$f$");
await db.exec(between(F67,'alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_age_gate;','revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;'));
await db.exec(fnText('20261123110000','clinic_reception.order_use_package'));
const W=mig('20261215170000');await db.exec(between(W,'create table clinic_reception.package_waiver_shares (','check (invoice_part + package_part = share));'));
await db.exec("create function clinic_reception.package_waiver_share(p_order uuid) returns jsonb language sql stable as $f$select case when current_setting('t.waive',true)='1' then jsonb_build_object('term_id',null,'invoice_id',(select id from clinic_reception.invoices where order_id=p_order),'value',100,'rate',30,'share',30) end$f$");
await db.exec(between(W,'create function clinic_reception.package_waiver_on_execute()','for each row execute function clinic_reception.package_waiver_on_execute();'));
// the day report: a stand-in with the exact lines the patch hooks on (the report itself is covered by its own tests)
await db.exec("create function public.clinic_finance_day_movements(a uuid,b date,c date,d uuid) returns jsonb language plpgsql as $f$begin return (select jsonb_build_object('at', (select min(jv.created_at) from clinic_reception.journal jv where jv.workspace_id = q.workspace_id and jv.source_id = q.id\n                               and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor')),\n 'to_credit',0) from clinic_reception.requests q where q.id=d);end$f$");
const P=mig('20261222130000'),PRB=fs.readFileSync(path.join(R,'supabase/rollbacks/20261222130000_package_session_return.rollback.sql'),'utf8');
const D=['clinic_reception.correction_impact(uuid,text,uuid,jsonb)','clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])','public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)','public.clinic_finance_day_movements(uuid,date,date,uuid)'];
const pdefs=async()=>JSON.stringify(await q("select p.oid::regprocedure::text f,md5(pg_get_functiondef(p.oid)) h from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','clinic_finance','public') and p.prokind='f' order by 1",[]));
const d00=await pdefs();await db.exec(P);await assert.rejects(()=>db.exec(P),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const LVP=fs.readFileSync(path.join(R,'tests/package-session-return-live-rollback.sql'),'utf8');
const mb=(s,a,b)=>s.split(a)[1].split(b)[0];
assert.equal(mb(LVP,'-- >>> body >>>\n','\n-- <<< body <<<'),mb(P,'-- >>> body (copied verbatim into tests/package-session-return-live-rollback.sql) >>>\n','\n-- <<< body <<<'),'live dry-run body == migration body');
assert.equal(mb(LVP,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),mb(PRB,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'));assert.match(LVP.trim(),/rollback;$/);
// ---- a package of 3 sessions for 300 (100 each), doctor 20%
await as(1);const tpl=(await cmd(live,'template',{code:'PK-T',name:'باكج تجربة',price:300,visits:3,validity_days:90,terms:'تجربة',lines:[1,2,3].map(visit_no=>({visit_no,service_id:svcA,quantity:1}))})).id;
const FM=3;await as(1);await cmd(live,'member',{admin_id:id(FM),capabilities:['view','review','finance_review']}).catch(()=>{});
const person=async()=>{n++;const arch=(await owner("insert into patients(patient_code,full_name,phone) values($1,'مريض تجربة',$2) returning id",['PK-'+n,'0100001'+String(1000+n)]))[0].id;await as(1);return (await cmd(live,'patient_attach',{patient_id:arch})).id;};
const buy=async(p,paid)=>{await as(1);const pk=(await cmd(live,'package_sell',{template_id:tpl,patient_id:p})).id;if(paid){await as(RC);await cmd(live,'collect',{patient_id:p,package_id:pk,amount:paid,method:'cash',shift_id:s4,reference:'PK-'+(++ref)});}return pk;};
const session=async(p,pk,no,mats=[])=>{n++;await as(1);const a=(await cmd(live,'book',{patient_id:p,provider_id:provider,service_id:svcA,starts_at:day(n),package_id:pk,package_visit_no:no})).id,v=(await cmd(live,'arrive',{id:a,encounter_type:'session'})).id;
 const o=(await one('select id from clinic_reception.orders where visit_id=$1 and entitlement_id is not null',[v])).id;await as(RC);await cmd(live,'execute',{id:o,location_id:loc,materials:mats,additional_confirmed:true,material_note:'تجربة'});await cmd(live,'visit_close',{id:v,reason:'تجربة'});return {p,a,v,o,i:(await one('select id from clinic_reception.invoices where order_id=$1',[o])).id};};
const settle=async(z,amount)=>{await as(RC);await cmd(live,'collect',{patient_id:z.p,invoice_id:z.i,amount,method:'cash',shift_id:s4,reference:'PK-'+(++ref)});};
const st=async(p,pk)=>{const k=await one('select funded::float f,recognized::float r,contract_price::float c,(select sum(used)::float from clinic_reception.entitlements e where e.package_id=k.id) u,(select sum(e.recognized)::float from clinic_reception.entitlements e where e.package_id=k.id) er from clinic_reception.packages k where id=$1',[pk]);
 const L=0-(await one("select clinic_reception.balance($1,'2151','package_id',$2) b",[live,pk])).b,C=0-(await one("select clinic_reception.balance($1,'2150','patient_id',$2) b",[live,p])).b,AR=+(await one("select clinic_reception.balance($1,'1122','patient_id',$2) b",[live,p])).b;
 assert.equal(L,k.f-k.r,'package money on the books = funded − recognized');return {used:k.u,rec:k.r,ent:k.er,funded:k.f,price:k.c,pack:L,credit:C||0,due:AR||0};};
const fee=async()=>0-(await one("select clinic_reception.balance($1,'2120','provider_id',$2) b",[live,provider])).b;
const rev=async()=>0-(await one("select coalesce(sum(l.debit-l.credit),0) b from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where l.account in ('4110','4116','4190','4192')",[])).b;
const ask=async(i,who=RC)=>{await as(who);return (await cmd(live,'request',{kind:'service_void',subject_id:i,amount:1,reason:'خدمة مدخلة بالخطأ',evidence:'تجربة'})).id;};
const decide=async(r,approve=true)=>{await as(FM);return cmd(live,'request_review',{id:r,approve,note:'مراجعة تجربة'});};
const impact=async i=>(await one("select clinic_reception.correction_impact($1,'service_void',$2,'{}') x",[live,i])).x;
// ---- 1) fully paid package, through the accounts' request: the session is back, no patient credit, revenue and fee back to zero
const p1=await person(),k1=await buy(p1,300),r0=await rev(),f0=await fee(),z0=await st(p1,k1);assert.deepEqual(z0,{used:0,rec:0,ent:0,funded:300,price:300,pack:300,credit:0,due:0});
const S1=await session(p1,k1,1);assert.deepEqual(await st(p1,k1),{used:1,rec:100,ent:100,funded:300,price:300,pack:200,credit:0,due:0});assert.equal(await fee(),f0+20);
let im=await impact(S1.i);assert.equal(im.credit,0);assert.equal(im.lines.find(l=>l.key==='package').change,100);assert.match(im.lines.find(l=>l.key==='session').note,/ترجع لباكج/);
let rq=await ask(S1.i);assert.equal((await one('select payload p from clinic_reception.requests where id=$1',[rq])).p.package_return.to_package,100);
await rejects(()=>ask(S1.i),/مستني المراجعة/);await as(RC);await rejects(()=>cmd(live,'request_review',{id:rq,approve:true,note:'أنا اللي طلبت'}),/./);
await decide(rq,false);assert.equal((await st(p1,k1)).used,1,'refused: nothing moves');rq=await ask(S1.i);await decide(rq);
assert.deepEqual(await st(p1,k1),z0,'exactly as before the session');assert.equal(await rev(),r0);assert.equal(await fee(),f0);
assert.equal((await call('clinic_finance_day_movements',[live,date,date,rq])).to_package,100);
await rejects(()=>decide(rq),/./);await rejects(()=>ask(S1.i),/مش منفذة/);assert.deepEqual(await st(p1,k1),z0,'never twice');
// the SAME session is booked, done and voided again: once each
const S1b=await session(p1,k1,1);assert.equal((await st(p1,k1)).used,1);await rejects(()=>ask(S1.i),/مش منفذة/);assert.equal((await st(p1,k1)).used,1,'the old line cannot give back the re-booked session');
await decide(await ask(S1b.i));assert.deepEqual(await st(p1,k1),z0);
// ---- 2) partly paid package (100 of 300) + extra materials: session 1 from the package, session 2 unpaid
const p2=await person(),k2=await buy(p2,100);await session(p2,k2,1);const S2=await session(p2,k2,2);let x=await st(p2,k2);assert.deepEqual([x.used,x.pack,x.due,x.funded],[2,0,100,200]);
im=await impact(S2.i);assert.equal(im.unpaid,100);assert.equal(im.credit,0);await decide(await ask(S2.i));x=await st(p2,k2);assert.deepEqual([x.used,x.pack,x.due,x.credit,x.funded,x.rec],[1,0,0,0,100,100],'unpaid: the receivable is cancelled');
// he pays 60 of the unpaid session: that money is the package's
const S2b=await session(p2,k2,2);await settle(S2b,60);x=await st(p2,k2);assert.equal(x.due,40);await decide(await ask(S2b.i));x=await st(p2,k2);assert.deepEqual([x.used,x.pack,x.due,x.credit,x.funded],[1,60,0,0,160]);
const S2c=await session(p2,k2,2);x=await st(p2,k2);assert.deepEqual([x.used,x.pack,x.due],[2,0,40],'booked again: only the 40 is due');await decide(await ask(S2c.i));
// ---- 3) extra materials he paid stay his credit
const p3=await person(),k3=await buy(p3,300);let S3=await session(p3,k3,1),y0=await st(p3,k3);
await q("update clinic_reception.invoices set amount=amount+50 where id=$1",[S3.i]);await q("select clinic_reception.post($1,'extra_material',$2,'مستلزمات إضافية بسعر البيع','1122','4116',50,jsonb_build_object('patient_id',$3::text,'invoice_id',$4::text))",[live,S3.o,p3,S3.i]);
im=await impact(S3.i);assert.equal(im.unpaid,50);await settle(S3,50);im=await impact(S3.i);assert.equal(im.credit,50);assert.equal(im.lines.find(l=>l.key==='package').change,100);
// from the sheet «إلغاء واسترداد»: the button is there, the 50 of the materials stays his credit, one approval
let cx=await CR(RC,'context',{visit_id:S3.v,order_ids:[S3.o]},null);assert.equal(cx.services[0].state,'performed');assert.equal(+cx.quote.amount,50);
assert.equal((await CR(RC,'board',{appointment_ids:[S3.a]},null)).rows[0].can,true);const dr=await cash();
assert.deepEqual(cx.quote.options.map(o=>o.settle),['credit']);let sb=await CR(RC,'submit',sub(S3,[S3.o],'credit',{expect_amount:50}));assert.equal(sb.status,'waiting_approval');assert.equal((await st(p3,k3)).used,1);
await decide((await one('select request_id r from clinic_reception.cancel_refunds where id=$1',[sb.id])).r);x=await st(p3,k3);assert.deepEqual([x.used,x.pack,x.credit,x.due],[0,300,50,0]);assert.equal(await cash(),dr);
// no extras → the sheet asks nothing about money
S3=await session(p3,k3,1);cx=await CR(RC,'context',{visit_id:S3.v,order_ids:[S3.o]},null);assert.equal(+cx.quote.amount,0);assert.deepEqual(cx.quote.options,[]);
sb=await CR(RC,'submit',sub(S3,[S3.o]));assert.equal(sb.settle,'none');await decide((await one('select request_id r from clinic_reception.cancel_refunds where id=$1',[sb.id])).r);
assert.equal((await one('select status s from clinic_reception.cancel_refunds where id=$1',[sb.id])).s,'done');x=await st(p3,k3);assert.deepEqual([x.used,x.pack,x.credit],[0,300,50]);
// ---- 4) package cancelled / expired: stops at the request, at the approval, and there is no button
const S4=await session(p3,k3,2);rq=await ask(S4.i);
for(const [bad,good,re] of [["status='frozen'","status='active'",/اتلغى.*كلّم الحسابات/],["expires_on=current_date-3","expires_on=current_date+90",/مدته خلصت.*كلّم الحسابات/]]){
 await q('update clinic_reception.packages set '+bad+' where id=$1',[k3]);await rejects(()=>decide(rq),re);await rejects(()=>impact(S4.i),re);
 assert.equal((await CR(RC,'board',{appointment_ids:[S4.a]},null)).rows[0].can,false);cx=await CR(RC,'context',{visit_id:S4.v,order_ids:[S4.o]},null);assert.equal(cx.quote.ok,false);
 await q('update clinic_reception.packages set '+good+' where id=$1',[k3]);}
await decide(rq,false);await q("update clinic_reception.packages set status='frozen' where id=$1",[k3]);await rejects(()=>ask(S4.i),/اتلغى/);await q("update clinic_reception.packages set status='active' where id=$1",[k3]);assert.equal((await st(p3,k3)).used,1);
// ---- 5) the doctor was already paid → the existing debt rule
const owed=await fee();await db.exec('reset role');await q("select clinic_reception.post($1,'doctor_payout',gen_random_uuid(),'صرف تجربة','2120','1112',$2,jsonb_build_object('provider_id',$3::text))",[live,owed,provider]);
await decide(await ask(S4.i));assert.equal(await fee(),0);assert.equal(+(await one("select clinic_reception.balance($1,'1194','provider_id',$2) b",[live,provider])).b,20,'20 is taken from his next payout');
// ---- 6) «تنازل الطبيب» on the session (share 30): paid from the package → its price cut and package credit are undone with it
const p6=await person(),k6=await buy(p6,300),w0=await st(p6,k6),r6=await rev();await db.exec("select set_config('t.waive','1',false)");let S6=await session(p6,k6,1);x=await st(p6,k6);assert.deepEqual([x.pack,x.rec],[230,70]);
im=await impact(S6.i);assert.equal(im.lines.find(l=>l.key==='package').change,70);await decide(await ask(S6.i));assert.deepEqual(await st(p6,k6),w0);assert.equal(await rev(),r6);
// … and on an unpaid session: the share came off the invoice and the price
const p7=await person(),k7=await buy(p7,0),w7=await st(p7,k7);S6=await session(p7,k7,1);x=await st(p7,k7);assert.deepEqual([x.due,x.price,x.funded],[70,270,70]);await decide(await ask(S6.i));assert.deepEqual(await st(p7,k7),w7);assert.equal(await rev(),r6);await db.exec("select set_config('t.waive','0',false)");
// ---- 7) a service switched to the package after it was done (300 → a 100 session): the 200 already credited is not credited again
const V=await visitOf();const k8=await buy(V.p,300);await as(RC);await cmd(live,'execute',{id:V.o[0],location_id:loc,materials:[],additional_confirmed:true});const r7=await rev(),net=async()=>(await fee())-+(await one("select clinic_reception.balance($1,'1194','provider_id',$2) b",[live,provider])).b,f7=await net();
await db.exec('reset role');await q('select clinic_reception.order_use_package($1,$2,$3)',[live,{order_id:V.o[0],entitlement_id:(await one('select id from clinic_reception.entitlements where package_id=$1 and visit_no=1',[k8])).id},id(1)]);
x=await st(V.p,k8);assert.deepEqual([x.used,x.pack,x.due],[1,200,0]);const vi=(await one('select id from clinic_reception.invoices where order_id=$1',[V.o[0]])).id;
im=await impact(vi);assert.equal(im.invoice_before,100);assert.equal(im.credit,0);await decide(await ask(vi));x=await st(V.p,k8);assert.deepEqual([x.used,x.pack,x.credit,x.due,x.funded],[0,300,0,0,300]);assert.equal(await rev(),r7-300);assert.equal(await net(),f7-60,'the whole fee, once (what he is owed minus what he owes)');
// ---- 8) a reduction already given on the session: that part is with the patient, the rest goes back
const p9=await person(),k9=await buy(p9,300),S9=await session(p9,k9,1);await as(RC);rq=(await cmd(live,'request',{kind:'credit_note',subject_id:S9.i,amount:30,reason:'تخفيض تجربة',evidence:'تجربة'})).id;await decide(rq);
await decide(await ask(S9.i));x=await st(p9,k9);assert.deepEqual([x.used,x.pack,x.credit,x.due,x.funded],[0,270,30,0,270]);
// ---- 9) the last session keeps the exact remainder after an earlier one came back
const p10=await person(),k10=await buy(p10,300);const L1=await session(p10,k10,1);await session(p10,k10,2);await session(p10,k10,3);await decide(await ask(L1.i));await session(p10,k10,1);x=await st(p10,k10);assert.deepEqual([x.used,x.rec,x.pack],[3,300,0]);
// ---- 10) a service without a package: exactly as before
const N=await visitOf();await pay(N,300);await as(RC);await cmd(live,'execute',{id:N.o[0],location_id:loc,materials:[],additional_confirmed:true});const ni=(await one('select id from clinic_reception.invoices where order_id=$1',[N.o[0]])).id;im=await impact(ni);assert.equal(im.credit+im.unpaid,300);assert(!im.lines.some(l=>l.key==='package'));
await decide(await ask(ni));assert.equal(await credit(N),300);assert.equal((await one("select count(*)::int n from clinic_reception.journal where source='service_void_package' and dimensions->>'patient_id'=$1",[N.p])).n,0);
// every entry balances, and no client can reach the new functions
assert.equal((await one('select count(*)::int n from (select entry_id from clinic_reception.journal_lines group by 1 having sum(debit)<>sum(credit)) z',[])).n,0);
for(const f of ['package_session_split(uuid)','package_session_return(uuid,uuid,uuid,uuid)','package_price_diff(uuid)','package_session_request()'])assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') p",['clinic_reception.'+f])).p,false);
// ---- rollback, then the live dry-run itself on a clean state
await db.exec(PRB);assert.equal(await pdefs(),d00,'every function is back to its exact text');
await db.exec("reset role;alter table public.admins add column if not exists user_id uuid;alter table public.admins add column if not exists active boolean default true;update public.admins set user_id=id where user_id is null;select set_config('test.admin','',false)");
await db.exec("update clinic_reception.services set active=false where code not in ('CR-A','CR-B')");
await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $f$select coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),nullif(current_setting('test.admin',true),''))::uuid$f$");const d01=await pdefs();
const out=await db.exec(LVP);const rows=out.map(z=>z.rows).filter(z=>z.length&&'step' in z[0]).pop();assert.equal(rows.filter(z=>!z.ok).length,0,JSON.stringify(rows.filter(z=>!z.ok),null,1));assert(rows.some(z=>/^10 approved/.test(z.step))&&rows.length>=18,'every live step ran ('+rows.length+')');
assert.equal(await pdefs(),d01,'the live file leaves nothing');
await db.close();console.log('PASS package session return: paid / part paid / extras / sheet / refused / twice / re-booked / cancelled / expired / doctor paid / waiver / switched later / reduced / remainder / plain service / rollback / live dry-run ('+rows.length+' steps)');}
})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'package-return-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+(setup+body).replace(/\$\{ROOT\}/g,JSON.stringify(path.resolve(__dirname,'..'))));try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
