// ci:fast
// 20261222110000 «إلغاء واسترداد» (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»). The REAL reception ↔ finance bridge on PGlite
// (setup of tests/reception-bridge.cjs up to its first live collection) + the REAL corrections (service_void), holds, arrival_void, drawer
// guard and message-claim migrations; a reception member works on her OWN register and shift. Every amount comes from the system itself.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');
const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const ROOT=JSON.stringify(path.resolve(__dirname,'..'));
const body=String.raw`
const fs=require('fs'),path=require('path'),R=${ROOT};const mig=n=>fs.readFileSync(path.join(R,'supabase/migrations',fs.readdirSync(path.join(R,'supabase/migrations')).find(f=>f.startsWith(n))),'utf8');
const fnText=(file,name)=>{const t=mig(file),a=t.indexOf('create function '+name+'(');assert(a>0,name);const o=t.indexOf('$$',a);return t.slice(a,t.indexOf('$$;',o+2)+3);};
const q=(s,a)=>owner(s,a);const one=async(s,a)=>(await q(s,a))[0];
const M=mig('20261222110000'),RB=fs.readFileSync(path.join(R,'supabase/rollbacks/20261222110000_cancel_refund.rollback.sql'),'utf8');
const LV=fs.readFileSync(path.join(R,'tests/cancel-refund-live-rollback.sql'),'utf8'),btw=(s,a,b)=>s.split(a)[1].split(b)[0];
assert.equal(btw(LV,'-- >>> body >>>\n','\n-- <<< body <<<'),btw(M,'-- >>> body (copied verbatim into tests/cancel-refund-live-rollback.sql) >>>\n','\n-- <<< body <<<'),'live dry-run body == migration body');
assert.equal(btw(LV,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),btw(RB,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),'live dry-run rollback == rollback file');assert.match(LV.trim(),/rollback;$/);
await db.exec('reset role');
for(const [f,n] of [['20261204090000','clinic_reception.credit_free'],['20261204090000','clinic_reception.visit_owed'],['20261205100000','clinic_reception.order_patient_estimate']])await db.exec(fnText(f,n));
await db.exec("alter table clinic_reception.appointments add column if not exists payer_kind text, add column if not exists payer_pending boolean not null default false, add column if not exists patient_owner_provider_id uuid, add column if not exists referrer_kind text, add column if not exists referrer_provider_id uuid");
await db.exec(mig('20261115240000'));await db.exec(mig('20261214180000'));
// the drawer guard exactly as its migration defines it, over the columns it reads
const tr=mig('20261018205000');
await db.exec("alter table clinic_finance.registers add column if not exists treasury_kind text default 'reception', add column if not exists account_code text");
await db.exec("create table if not exists clinic_finance.account_config(code text primary key,is_system boolean default false,active boolean default true,archived boolean default false,is_postable boolean default true)");
await db.exec("create or replace function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $f$select c in ('1111','1131')$f$");
await db.query("insert into clinic_finance.registers(name,treasury_kind,petty_limit,created_by) values('الرئيسية','main',0,$1)",[id(1)]);
await db.exec(tr.slice(tr.indexOf('create function clinic_finance.cash_line_guard()'),tr.indexOf('for each row execute function clinic_finance.cash_line_guard();')+62));
const nt=mig('20261103_'),ca=nt.indexOf('create or replace function public.clinic_reception_message_claim'),ka=nt.indexOf('alter table clinic_reception.outbox add constraint outbox_kind_check');
await db.exec('alter table clinic_reception.outbox drop constraint if exists outbox_kind_check;'+nt.slice(ka,nt.indexOf(';',ka)+1));await db.exec(nt.slice(ca,nt.indexOf('$$;',ca)+3));
await db.exec("alter table clinic_finance.shifts add column if not exists ended_at timestamptz");
await db.exec("create table if not exists public.admin_extra_roles(admin_id uuid,role text)");
await db.exec("create table if not exists clinic_reception.queue_entries(id uuid primary key default gen_random_uuid(),appointment_id uuid,status text check(status in ('waiting','called','in_service','done','cancelled')),updated_by uuid,updated_at timestamptz)");
await db.exec("create table if not exists clinic_reception.order_done(order_id uuid primary key,visit_id uuid,replayed_at timestamptz)");
await db.exec("alter table public.task_notifications alter column task_id drop not null");
await db.exec("create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $f$declare x jsonb;begin if not coalesce(clinic_finance.allowed('review'),false) then return jsonb_build_object('visible',false);end if;select coalesce(jsonb_agg(jsonb_build_object('source','rx_request','kind',r.kind,'id',r.id,'amount',r.amount)),'[]') into x from clinic_reception.requests r where r.status='pending';return jsonb_build_object('visible',true,'requests',x,'counts',jsonb_build_object('requests',jsonb_array_length(x),'total',jsonb_array_length(x)));end$f$");
await db.exec(mig('20261218473000'));
const defs=async()=>{const o={};for(const f of ['clinic_finance.cash_line_guard()','clinic_reception.arrival_void_state(uuid,uuid,uuid,uuid)','clinic_reception.credit_free(uuid,uuid)','public.clinic_review_inbox()'])o[f]=(await one('select pg_get_functiondef($1::regprocedure) d',[f])).d;return o;};
const before=await defs();
await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
// ---- a reception member on her OWN register + shift; a service without materials
await as(1);const RC=4;await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','execute','collect']});await q("update admins set role='financial_manager' where id=$1",[id(3)]);await as(1);
const finReg2=await call('clinic_finance_save_register',[null,'درج نهى',1000,'both']);const reg2=(await cmd(live,'register',{name:'درج نهى',direction:'both'})).id;await cmd(live,'master_link',{kind:'register',id:reg2,external_id:finReg2});
await db.exec('reset role');await q("update clinic_finance.registers set treasury_kind='reception' where id=$1",[finReg2]);
await as(RC);const s4=(await cmd(live,'shift_open',{register_id:reg2})).id;const fs4=(await one('select finance_shift_id f from clinic_reception.shifts where id=$1',[s4])).f;
await as(1);const svcA=(await cmd(live,'service',{code:'CR-A',name:'كشف تجربة',department:'جلدية',price:300,minutes:5,bom:[]})).id,svcB=(await cmd(live,'service',{code:'CR-B',name:'جلسة تجربة',department:'جلدية',price:200,minutes:5,bom:[]})).id;
for(const c of ['CR-A','CR-B']){await as(1);const a=(await cmd(live,'agreement',{provider_id:provider,service_code:c,rate:20,from:date,to:'2030-01-01',reference:'AG-'+c})).id;await as(3);await cmd(live,'agreement_review',{id:a,approve:true});}
let n=0,ref=0;const day=i=>new Date(Date.parse(date+'T09:00:00Z')+i*6*60000).toISOString();
const visitOf=async(svcs=[svcA])=>{n++;const arch=(await owner("insert into patients(patient_code,full_name,phone) values($1,'مريض تجربة',$2) returning id",['CR-'+n,'0100000'+String(1000+n)]))[0].id;await as(1);
 const p=(await cmd(live,'patient_attach',{patient_id:arch})).id;const a=(await cmd(live,'book',{patient_id:p,provider_id:provider,service_id:svcs[0],starts_at:day(n)})).id;const v=(await cmd(live,'arrive',{id:a,encounter_type:'session'})).id;
 for(const x of svcs.slice(1))await cmd(live,'order_add',{visit_id:v,service_id:x,provider_id:provider});
 const o=(await q('select o.id,o.service_id from clinic_reception.orders o where visit_id=$1 order by created_at,id',[v]));return {p,a,v,o:svcs.map(x=>o.find(z=>z.service_id===x).id)};};
const pay=async(x,amount,method='cash',who=RC,sh=s4)=>{await as(who);return (await cmd(live,'collect',{patient_id:x.p,amount,method,shift_id:sh,reference:'PAY-'+(++ref)}));};
const CR=async(who,a,p,t)=>{await as(who);return call('clinic_reception_cancel_refund',[live,a,p||{},t===undefined?key():t]);};
const cash=async f=>+(await one('select clinic_finance.cash_limit($1) c',[f||fs4])).c,credit=async x=>+(await one('select clinic_reception.credit_free($1,$2) c',[live,x.p])).c;
const bal=async x=>0-(await one("select clinic_reception.balance($1,'2150','patient_id',$2) c",[live,x.p])).c;
const sub=(x,o,settle,extra)=>({visit_id:x.v,order_ids:o,settle,reason_code:'changed_mind',...extra});
const rejects=(f,re)=>assert.rejects(f,re);
const inbox=async who=>{await as(who);return call('clinic_review_inbox',[]);};
// ---- أ) nothing paid
const A=await visitOf();let c=await CR(RC,'context',{appointment_id:A.a,order_ids:A.o},null);
assert.equal(c.services[0].state,'free');assert.equal(+c.quote.amount,0);assert.equal(c.quote.ok,true);assert.equal(c.quote.closes_visit,true);
await rejects(()=>CR(RC,'submit',{visit_id:A.v,order_ids:A.o}),/اختار السبب/);await rejects(()=>CR(RC,'submit',{visit_id:A.v,order_ids:A.o,reason_code:'other'}),/اكتب السبب/);
await rejects(()=>CR(2,'submit',sub(A,A.o)),/صلاحية|مسموح|عضو|متاح/);
let r=await CR(RC,'submit',sub(A,A.o));assert.equal(r.status,'done');assert.equal(r.visit_closed,true);
assert.equal((await one('select status from clinic_reception.orders where id=$1',[A.o[0]])).status,'cancelled');assert.equal((await one('select status from clinic_reception.appointments where id=$1',[A.a])).status,'no_show');
// a wrongly entered service leaves the visit open for the right one
const A2=await visitOf();r=await CR(RC,'submit',{...sub(A2,A2.o),reason_code:'wrong_service'});assert.equal(r.visit_closed,false);
// ---- ب) credit
const B=await visitOf();await pay(B,300);const d0=await cash();
await rejects(()=>CR(RC,'submit',sub(B,B.o)),/الفلوس تروح فين/);await rejects(()=>CR(RC,'submit',sub(B,B.o,'pos')),/مش متاحة/);
await rejects(()=>CR(RC,'submit',sub(B,B.o,'credit',{expect_amount:200})),/المبلغ اتغيّر/);
r=await CR(RC,'submit',sub(B,B.o,'credit',{expect_amount:300}));assert.equal(r.status,'done');assert.equal(await credit(B),300);assert.equal(await cash(),d0,'drawer untouched');
// ---- ج) cash, not performed, no approval
const C=await visitOf();await pay(C,300);const d1=await cash();c=await CR(RC,'context',{visit_id:C.v,order_ids:C.o},null);
assert.deepEqual(c.quote.options.map(o=>[o.settle,o.ok]),[['credit',true],['cash',true]]);
const t1=key();r=await CR(RC,'submit',sub(C,C.o,'cash'),t1);assert.equal(r.status,'done');assert.equal(+r.amount,300);assert.equal(await cash(),d1-300,'out of HER drawer');assert.equal(await bal(C),0);
assert.equal((await CR(RC,'submit',sub(C,C.o,'cash'),t1)).replayed,true);assert.equal(await cash(),d1-300,'replay moves nothing');
await rejects(()=>CR(RC,'submit',sub(C,C.o,'cash')),/اختار الخدمة/);
let rq=(await q("select * from clinic_reception.requests where kind='refund' and payload->>'cancel_refund'=$1",[r.id]));assert.equal(rq.length,1);assert.equal(rq[0].status,'approved');assert.equal(+rq[0].amount,300);
assert.equal((await q("select 1 from clinic_reception.requests where kind='refund' and status='pending'")).length,0,'no approval waits');
// ---- partial: one of two services; the money of the one that stays, stays
const P=await visitOf([svcA,svcB]);await pay(P,500);c=await CR(RC,'context',{visit_id:P.v,order_ids:[P.o[1]]},null);assert.equal(+c.quote.amount,200);assert.equal(c.quote.closes_visit,false);
r=await CR(RC,'submit',sub(P,[P.o[1]],'cash'));assert.equal(+r.amount,200);assert.equal(r.visit_closed,false);assert.equal(await credit(P),300);
const P2=await visitOf([svcA,svcB]);await pay(P2,350);c=await CR(RC,'context',{visit_id:P2.v,order_ids:[P2.o[1]]},null);assert.equal(+c.quote.amount,50,'350 paid − 300 still needed');assert.equal(+c.quote.keeps_for_rest,300);
// ---- another cashier's cash → credit only; own open shift needed
const X=await visitOf();await pay(X,300,'cash',1,shift);c=await CR(RC,'context',{visit_id:X.v,order_ids:X.o},null);
assert.equal(c.quote.options.find(o=>o.settle==='cash').ok,false);assert.match(c.quote.options.find(o=>o.settle==='cash').why,/وردية تانية/);
await rejects(()=>CR(RC,'submit',sub(X,X.o,'cash')),/وردية تانية/);assert.equal((await one('select status from clinic_reception.orders where id=$1',[X.o[0]])).status,'ordered','refusal leaves the service');
r=await CR(RC,'submit',sub(X,X.o,'credit'));assert.equal(r.status,'done');
// ---- the cap is an alert now: two cash refunds so far (300 + 200); the third goes through and the manager is notified, no patient data
const note=async()=>q("select * from public.task_notifications where message like 'تنبيه للمراجعة: رد فلوس%'");assert.equal((await note()).length,0);
const K=await visitOf();await pay(K,300);r=await CR(RC,'submit',sub(K,K.o,'cash'));assert.equal(r.status,'done');assert.equal(r.over_cap,true);
let nn=await note();assert.equal(nn.length,1);assert.equal(nn[0].recipient_id,id(3));assert.equal(nn[0].kind,'review');assert.match(nn[0].message,/300\.00/);assert.match(nn[0].message,/رقم 3/);assert.match(nn[0].message,/800\.00/);assert.match(nn[0].message,/Test 4/);assert(!/مريض|0100000/.test(nn[0].message));
// the older «مشي من غير كشف» never waits for approval now either
const AV=await visitOf();await pay(AV,300);await as(RC);let av=await call('clinic_reception_arrival_void_check',[live,AV.v]);assert.equal(av.needs_approval,false);assert.equal(av.over_cap,true);assert.equal(av.count_in_shift,3);
av=await call('clinic_reception_arrival_void',[live,AV.v,'doctor_late',null,key()]);assert.equal(av.status,'done');assert.equal((await note()).length,2,'alert there too');
// ---- و) Visa: cancelled at once, the money waits for the machine number and cannot be spent meanwhile
const V=await visitOf();await pay(V,300,'pos');r=await CR(RC,'submit',sub(V,V.o,'pos'));assert.equal(r.status,'awaiting_machine');assert.equal(await bal(V),300,'nothing posted');assert.equal(await credit(V),0,'reserved');
await rejects(()=>CR(RC,'finish',{id:r.id,reference:'VOID-1'}),/إلغاء عملية ولا رد عملية/);await rejects(()=>CR(RC,'finish',{id:r.id,op:'void',reference:'1'}),/رقم العملية/);
const f0=await CR(RC,'finish',{id:r.id,op:'void',reference:'VOID-0001'});assert.equal(f0.status,'done');assert.equal(await bal(V),0);assert.equal((await CR(RC,'finish',{id:r.id,op:'void',reference:'VOID-0001'})).replayed,true);
const jl=await q("select l.account,l.debit::numeric d,l.credit::numeric c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.source='refund' and j.dimensions->>'cancel_refund'=$1 order by l.debit desc",[r.id]);
assert.deepEqual(jl.map(z=>[z.account,+z.d,+z.c]),[['2150',300,0],['1114',0,300]]);
const V2=await visitOf();await pay(V2,300,'pos');r=await CR(RC,'submit',sub(V2,V2.o,'pos'));await rejects(()=>CR(RC,'finish',{id:r.id,op:'refund',reference:'VOID-0001'}),/./);assert.equal((await one('select status from clinic_reception.cancel_refunds where id=$1',[r.id])).status,'awaiting_machine','a used number is refused');
await rejects(()=>CR(RC,'keep_credit',{id:r.id}),/اكتب السبب/);r=await CR(RC,'keep_credit',{id:r.id,reason:'المريض رجع في كلامه'});assert.equal(r.status,'kept_credit');assert.equal(await credit(V2),300);
// ---- in service → blocked; kept «تنفيذ» → blocked
const S=await visitOf();await q("insert into clinic_reception.queue_entries(appointment_id,status) values($1,'in_service')",[S.a]);c=await CR(RC,'context',{visit_id:S.v,order_ids:S.o},null);assert.equal(c.services[0].state,'started');assert.equal(c.quote.ok,false);await rejects(()=>CR(RC,'submit',sub(S,S.o)),/دخل للدكتور/);
const S2=await visitOf();await q("insert into clinic_reception.order_done(order_id,visit_id) values($1,$2)",[S2.o[0],S2.v]);await rejects(()=>CR(RC,'submit',sub(S2,S2.o)),/إنهاء الزيارة/);
// ---- هـ) cash before the service, no receipt: comes straight back, by its holder only
const H=await visitOf();await as(RC);await call('clinic_reception_holds',[live,'take',{patient_id:H.p,visit_id:H.v,amount:100},key()]);
c=await CR(1,'context',{visit_id:H.v,order_ids:H.o},null);assert.match(c.quote.why,/Test 4/);await rejects(()=>CR(1,'submit',sub(H,H.o)),/هو اللي يرجّعه/);
c=await CR(RC,'context',{visit_id:H.v,order_ids:H.o},null);assert.equal(+c.quote.hold_return,100);const d2=await cash();r=await CR(RC,'submit',sub(H,H.o));assert.equal(+r.hold_returned,100);assert.equal(await cash(),d2);
assert.equal((await one('select status from clinic_reception.pre_service_holds where visit_id=$1',[H.v])).status,'returned');
// ---- د) performed: ONE approval, then void + cash together
const perf=async(method='cash',apply=true)=>{const x=await visitOf();await pay(x,300,method);await as(RC);await cmd(live,'execute',{id:x.o[0],location_id:loc,materials:[],additional_confirmed:true});await as(1);const i=(await one("select id from clinic_reception.invoices where order_id=$1",[x.o[0]])).id;
 if(!apply)return {...x,i};if(+(await one('select clinic_reception.due($1) d',[i])).d>0){await as(RC);await cmd(live,'credit_apply',{invoice_id:i,patient_id:x.p,amount:300});}assert.equal(+(await one('select clinic_reception.due($1) d',[i])).d,0);return {...x,i};};
const D=await perf();c=await CR(RC,'context',{visit_id:D.v,order_ids:D.o},null);assert.equal(c.services[0].state,'performed');assert.equal(+c.quote.amount,300);assert.equal(c.quote.performed,true);
const d3=await cash();r=await CR(RC,'submit',sub(D,D.o,'cash'));assert.equal(r.status,'waiting_approval');assert.equal(await cash(),d3);assert.equal((await one('select status from clinic_reception.orders where id=$1',[D.o[0]])).status,'completed');
await rejects(()=>CR(RC,'submit',sub(D,D.o,'cash')),/مستني المدير المالي/);
let ib=await inbox(3);let row=ib.requests.find(z=>z.kind==='service_void');assert.equal(row.refund_settle,'cash');assert.equal(+row.refund_amount,300);
const rid=(await one('select request_id from clinic_reception.cancel_refunds where id=$1',[r.id])).request_id;
await as(3);await cmd(live,'request_review',{id:rid,approve:true,note:'تمام'});
assert.equal((await one('select status from clinic_reception.cancel_refunds where id=$1',[r.id])).status,'done');assert.equal(await cash(),d3-300,'one approval: void + cash out of the requester\'s drawer');assert.equal(await bal(D),0);assert.equal((await one('select status from clinic_reception.orders where id=$1',[D.o[0]])).status,'cancelled');
// refused: nothing changes, the card says so
const D2=await perf();r=await CR(RC,'submit',sub(D2,D2.o,'cash'));await as(3);await cmd(live,'request_review',{id:(await one('select request_id from clinic_reception.cancel_refunds where id=$1',[r.id])).request_id,approve:false,note:'الخدمة اتعملت فعلا'});
let bd=await CR(RC,'board',{appointment_ids:[D2.a,D.a]},null);assert.equal(bd.can,true);let it=bd.rows.find(z=>z.appointment_id===D2.a).items[0];assert.equal(it.status,'rejected');assert.equal(it.note,'الخدمة اتعملت فعلا');assert.equal(bd.rows.find(z=>z.appointment_id===D.a).can,false,'nothing left to cancel → no button');
// performed, Visa: approval → the machine number
const D3=await perf('pos');r=await CR(RC,'submit',sub(D3,D3.o,'pos'));await as(3);await cmd(live,'request_review',{id:(await one('select request_id from clinic_reception.cancel_refunds where id=$1',[r.id])).request_id,approve:true,note:'تمام'});
assert.equal((await one('select status from clinic_reception.cancel_refunds where id=$1',[r.id])).status,'awaiting_machine');assert.equal((await CR(RC,'finish',{id:r.id,op:'refund',reference:'RET-0009'})).status,'done');assert.equal(await bal(D3),0);
// performed while his money is still credit (not applied to the invoice): it comes back with the same approval
const D4=await perf('cash',false);const d4=await cash();c=await CR(RC,'context',{visit_id:D4.v,order_ids:D4.o},null);assert.equal(+c.quote.amount,300);r=await CR(RC,'submit',sub(D4,D4.o,'cash'));await as(3);await cmd(live,'request_review',{id:(await one('select request_id from clinic_reception.cancel_refunds where id=$1',[r.id])).request_id,approve:true,note:'تمام'});assert.equal(await cash(),d4-300);assert.equal(await bal(D4),0);
// ---- the real cashier on live: collects and books, never «تنفيذ» — the whole not-performed path is hers; without «حجز» there is no button and no way in
await as(1);const NX=await visitOf(),NY=await perf();await pay(NX,300);await as(1);await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','collect']});
await as(RC);await rejects(()=>cmd(live,'order_cancel',{id:NX.o[0],reason:'تجربة'}),/ليس لديك صلاحية هذه المساحة/);await rejects(()=>cmd(live,'execute',{id:NX.o[0],materials:[]}),/ليس لديك صلاحية هذه المساحة/);
bd=await CR(RC,'board',{appointment_ids:[NX.a]},null);assert.equal(bd.can,true);assert.equal(bd.rows[0].can,true);
await as(1);await cmd(live,'member',{admin_id:id(RC),capabilities:['view','collect']});bd=await CR(RC,'board',{appointment_ids:[NX.a]},null);assert.equal(bd.can,false);assert.equal(bd.rows[0].can,false);
for(const z of [()=>CR(RC,'context',{visit_id:NX.v,order_ids:NX.o},null),()=>CR(RC,'submit',sub(NX,NX.o,'cash'))])await rejects(z,/ليس لديك صلاحية هذه المساحة/);
await as(1);await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','collect']});const nx=await cash();r=await CR(RC,'submit',sub(NX,NX.o,'cash'));assert.equal(r.status,'done');assert.equal(await cash(),nx-300);
await db.exec('reset role');assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='order_cancel' and entity_id=$1 and actor_id=$2",[NX.o[0],id(RC)])).n,1,'the activity log keeps the cancelled service');
r=await CR(RC,'submit',sub(NY,NY.o,'cash'));assert.equal(r.status,'waiting_approval','performed: her request still waits for the approval');await as(3);await cmd(live,'request_review',{id:(await one('select request_id from clinic_reception.cancel_refunds where id=$1',[r.id])).request_id,approve:false,note:'تجربة'});
await as(1);await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','execute','collect']});
// ---- package sessions: not performed → plain cancel, the session stays in the package and can be booked again; performed → never from here
await as(1);const tpl=(await cmd(live,'template',{code:'CR-PK',name:'باكج تجربة',price:350,visits:2,validity_days:90,terms:'تجربة',lines:[1,2].map(visit_no=>({visit_no,service_id:svcA,quantity:1}))})).id;
const PKG=await visitOf();r=await CR(RC,'submit',sub(PKG,PKG.o));await as(1);const pk=(await cmd(live,'package_sell',{template_id:tpl,patient_id:PKG.p})).id;await as(RC);await cmd(live,'collect',{patient_id:PKG.p,package_id:pk,amount:350,method:'cash',shift_id:s4,reference:'PAY-PK'});await pay(PKG,300);
const pkVisit=async()=>{n++;await as(1);const a=(await cmd(live,'book',{patient_id:PKG.p,provider_id:provider,service_id:svcA,starts_at:day(n),package_id:pk,package_visit_no:1})).id,v=(await cmd(live,'arrive',{id:a,encounter_type:'session'})).id;return {p:PKG.p,a,v,o:(await q('select id from clinic_reception.orders where visit_id=$1 and entitlement_id is not null',[v])).map(z=>z.id)};};
const en=async()=>{const e=await one('select e.used::float u,e.recognized::float r,p.recognized::float pr from clinic_reception.entitlements e join clinic_reception.packages p on p.id=e.package_id where e.package_id=$1 and e.visit_no=1',[pk]);return [e.u,e.r,e.pr];};
const K1=await pkVisit();assert.equal(K1.o.length,1);c=await CR(RC,'context',{visit_id:K1.v,order_ids:K1.o},null);assert.equal(c.services[0].state,'free');assert.equal(c.services[0].package,true);
assert.equal(+c.quote.amount,0,'his other 300 credit is not offered for a session nobody paid here');assert.deepEqual(c.quote.options,[]);const dk=await cash();
r=await CR(RC,'submit',sub(K1,K1.o,'cash'));assert.equal(r.status,'done');assert.equal(r.settle,'none');assert.equal(+r.amount,0);assert.equal(r.visit_closed,true);assert.equal(await cash(),dk);assert.equal(await credit(PKG),300);assert.deepEqual(await en(),[0,0,0],'the session is still in the package');
const K2=await pkVisit();assert.equal(K2.o.length,1,'the same package session is booked and arrives again');
await as(RC);await cmd(live,'execute',{id:K2.o[0],location_id:loc,materials:[],additional_confirmed:true});assert.deepEqual(await en(),[1,175,175]);
c=await CR(RC,'context',{visit_id:K2.v,order_ids:K2.o},null);assert.equal(c.services[0].state,'blocked');assert.equal(c.services[0].why,'دي جلسة من باكج — كلّم الحسابات');assert.equal(c.quote.ok,false);assert.deepEqual(c.quote.options,[]);
for(const s of ['cash','credit',undefined])await rejects(()=>CR(RC,'submit',sub(K2,K2.o,s)),/دي جلسة من باكج — كلّم الحسابات/);assert.equal(await credit(PKG),300);assert.deepEqual(await en(),[1,175,175]);
bd=await CR(RC,'board',{appointment_ids:[K2.a]},null);assert.equal(bd.rows[0].can,false,'only a used package session → no button');
// ---- the accounts review after the fact; reception never sees it, the maker never reviews
ib=await inbox(3);const rows=ib.requests.filter(z=>z.source==='cancel_refund');assert.equal(rows.length,5);assert.equal(rows[0].over_cap,true,'over the number first');assert.equal(ib.counts.requests,ib.requests.length);assert.equal((await inbox(RC)).visible,false);
await as(RC);await rejects(()=>call('clinic_finance_cancel_refund_review',[rows[0].id,null]),/للحسابات فقط/);await as(3);assert.equal((await call('clinic_finance_cancel_refund_review',[rows[0].id,'تمام'])).status,'reviewed');
assert.equal((await inbox(3)).requests.filter(z=>z.source==='cancel_refund').length,4);
// ---- the drawer door stays shut for anything else; clients cannot touch the tables
await db.exec('reset role');
await rejects(async()=>{await db.exec('begin');try{const e=(await db.query("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('reception_refund',$1,'x',$2,$3) returning id",[key(),fs4,id(1)])).rows[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,credit,debit) values($1,'1111',10,0)",[e]);}finally{await db.exec('rollback');}},/الخزينة الرئيسية فقط/);
await as(RC);await rejects(()=>db.query('select * from clinic_reception.cancel_refunds'),/permission denied/);await rejects(()=>db.query('select clinic_reception.cancel_refund_apply($1,$2,null,null)',[key(),id(RC)]),/permission denied/);
// every finance entry balances
assert.equal((await q("select entry_id from clinic_finance.lines group by entry_id having sum(debit)<>sum(credit)")).length,0);
// ---- rollback: refused while operations exist; exact once none
await db.exec('reset role');await rejects(()=>db.exec(RB),/عمليات إلغاء واسترداد متسجلة/);await db.exec('rollback');await db.exec('delete from clinic_reception.cancel_refunds');await db.exec(RB);assert.deepEqual(await defs(),before);
assert.equal((await one("select to_regclass('clinic_reception.cancel_refunds') t")).t,null);await db.exec(M);await db.exec(RB);
// ---- the WHOLE live dry-run file, as written, on this database (signed in through the jwt claim like live)
await db.exec("alter table public.admins add column if not exists user_id uuid;alter table public.admins add column if not exists active boolean default true;update public.admins set user_id=id where user_id is null;select set_config('test.admin','',false)");
const mad=(await one("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).d;
await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $f$select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid),nullif(current_setting('test.admin',true),'')::uuid)$f$");
await db.exec("insert into public.admins(id,name,role,user_id) values('"+id(77)+"','Test 77','reception','"+id(77)+"')");await db.exec("update clinic_reception.services set active=false where code not in ('CR-A','CR-B')");await as(1);await cmd(live,'member',{admin_id:id(77),capabilities:['view','execute']});await db.exec('reset role');
await db.exec("create table if not exists clinic_reception.payment_proofs(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,admin_id uuid not null,reference text not null,path text not null,created_at timestamptz not null default now(),payment_id uuid)");
// her live shape: she collects and books, she does not perform; a second open drawer is the main treasury
await as(1);await cmd(live,'member',{admin_id:id(RC),capabilities:['view','book','collect']});await db.exec('reset role');
await q("update clinic_finance.registers set treasury_kind='main' where id in (select register_id from clinic_finance.shifts where status='open' and id<>$1)",[fs4]);
// the file brings its own cashier: it needs one idle collection drawer with an assigned cashier; the accountant collects and does not book
await db.exec("alter table public.admins add column if not exists email text;alter table public.admins alter column id set default gen_random_uuid();alter table clinic_finance.registers add column if not exists assigned_to uuid;alter table clinic_finance.shifts add column if not exists is_main boolean not null default false;alter table clinic_finance.shifts add column if not exists ended_at timestamptz");
await db.query("insert into public.admins(id,name,role,user_id) values($1,'Test 78','reception',$1),($2,'Test 79','accountant',$2)",[id(78),id(79)]);
await as(1);const idle=await call('clinic_finance_save_register',[null,'درج فاضي',1000,'both']);await cmd(live,'member',{admin_id:id(79),capabilities:['view','collect']});await db.exec('reset role');await q("update clinic_finance.registers set treasury_kind='collection',assigned_to=$2 where id=$1",[idle,id(78)]);
await db.exec('grant select,insert on all tables in schema pg_temp to public').catch(()=>{});
const lr=(await db.exec(LV)).filter(z=>z.rows&&z.rows.length&&'step' in z.rows[0]).pop().rows;
if(process.env.SHOW)console.log(lr.map(z=>z.step+' | '+z.ok+' | '+z.detail).join('\n'));
const bad=lr.filter(z=>!z.ok);assert.equal(bad.length,0,'live dry-run in PGlite: '+JSON.stringify(bad,null,1));for(const w of ['13 performed service: waits','14 the approval voids it','kind=main · before: let through · after: let through','kind=collection (this cashier) · before: الصرف من الخزينة الرئيسية فقط','no button, submit refused button=false'])assert(lr.some(z=>(z.step+' '+z.detail).includes(w)),'live file covers: '+w);assert(lr.length>=20,'every live step ran ('+lr.length+')');
assert.equal((await one("select to_regclass('clinic_reception.cancel_refunds') t")).t,null,'the live file rolls everything back');
await db.close();console.log('PASS cancel & refund: unpaid / credit / cash / partial / other shift / Visa + machine number / keep credit / started / holds / one approval for a performed service (cash, refused, Visa) / cap = alert only / inbox + review / drawer door / exact rollback / live dry-run');
})().catch(e=>{console.error(e);process.exit(1);});`.replace(/\$\{ROOT\}/g,ROOT);
const file=path.join(require('os').tmpdir(),'cancel-refund-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
