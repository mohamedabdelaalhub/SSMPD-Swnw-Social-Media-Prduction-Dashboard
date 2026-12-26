// ci:fast
// 20261224240000 a claim made at the desk appears by itself in the entity's dues (owner's order 10, 2026-12-24). Runs on the REAL reception ↔
// finance bridge (the setup of tests/desk-void-unpaid-sql.cjs, that migration included) + the entity claims tables of tests/helpers/entity-claims.cjs
// and the REAL 20261029003626, so the patched bodies are the ones that are there today. Invented data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const rd=n=>fs.readFileSync(path.join(__dirname,n),'utf8'),from=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,'marker moved: '+a);const j=s.indexOf(b,i+a.length);assert(j>0,'marker moved: '+b);return s.slice(i,j);};
const RAW='const body=String.raw`',cr=rd('cancel-refund-sql.cjs'),pk=rd('package-session-return-sql.cjs'),src=rd('reception-bridge.cjs');
const setup=from(cr,RAW,'// ---- أ) nothing paid').slice(RAW.length),setup2=from(pk,"{await db.exec('reset role');",'const LVP=').slice(1);
const prefix=src.slice(0,src.indexOf('// A legacy inventory use')).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=String.raw`
{await db.exec(mig('20261224160000'));
const rf=f=>fs.readFileSync(path.join(R,f),'utf8');
// ---- the entity side: tables and columns of tests/helpers/entity-claims.cjs over this bridge, then the REAL entity migration + the branch patch
const he=rf('tests/helpers/entity-claims.cjs'),cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);const j=s.indexOf(b,i);assert(j>0,b);return s.slice(i,j+b.length);};
await db.exec('set check_function_bodies=off;'+"alter table admins add column if not exists has_price_lists_access boolean default false;alter table public.patients add column if not exists medical_record_no text;alter table contracting_entities add column if not exists category text,add column if not exists receivable_account_code text;alter table contracting_entity_contracts add column if not exists booking_billing_kind text default 'discount',add column if not exists booking_service_ids uuid[],add column if not exists created_at timestamptz default now();alter table patient_visits add column if not exists contract_id uuid,add column if not exists insurance_plan_id uuid;alter table contract_patient_links add column if not exists member_reference text;");
await db.exec(cut(he,'create table insurance_plans(',';')+cut(he,'create table insurance_plan_service_rules(',';')+cut(he,'alter table clinic_finance.insurance_claims add column contract_id',';')+cut(he,'create table clinic_finance.insurance_claim_receipts(',';'));
const pl=mig('20261024162707');await db.exec(pl.slice(0,pl.indexOf('create function public.price_lists_workspace'))+'commit;');
await db.exec("alter table clinic_finance.payments add column if not exists patient_file_ref text");await db.exec(rf('tests/fixtures/entity-claims-existing-collection.sql'));
await db.exec(mig('20261029003626'));
await db.exec("alter table clinic_finance.invoices add column if not exists branch_id uuid;alter table clinic_reception.workspaces add column if not exists branch_id uuid;"
 +"create or replace function public.default_branch_id() returns uuid language sql stable as $f$select 'a0000000-0000-4000-8000-000000000001'::uuid$f$;create or replace function clinic_finance.visible_branches() returns uuid[] language sql stable as $f$select nullif(current_setting('t.vis',true),'')::uuid[]$f$;"
 +"create or replace function clinic_finance.in_branches(b uuid,vis uuid[]) returns boolean language sql stable as $f$select vis is null or coalesce(b,public.default_branch_id())=any(vis)$f$;create or replace function clinic_finance.branch_visible(b uuid) returns boolean language sql stable as $f$select clinic_finance.in_branches(b,clinic_finance.visible_branches())$f$;"
 +"create or replace function clinic_finance.try_uuid(t text) returns uuid language plpgsql immutable as $f$begin return t::uuid;exception when others then return null;end$f$");
const C=mig('20261210430000');await db.exec("create table clinic_finance.branch_scope_c_saved_defs(name text primary key,def text)");await db.exec(cut(C,'create function clinic_finance.branch_scope_claims(','end $$;'));
const iw=rf('tests/fixtures/finance-branch-scope-c-functions-live.sql').split('\n-- ---\n').find(x=>/insurance_claims_workspace\(/.test(x.slice(0,300)));await db.exec(iw);await db.exec('grant execute on function public.insurance_claims_workspace(uuid) to authenticated');
const cdo=C.slice(C.indexOf("do $$\ndeclare\n  p record; d text;"));await db.exec(cdo.slice(0,cdo.indexOf('end $$;')+7).replace("if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;","if p.fn not in (ec,'public.insurance_claims_workspace(uuid)') then continue; end if;").replace('cardinality(done) <> 7','cardinality(done) <> 2'));
await db.exec(cut(rf('supabase/live-capture/20261107_public_b.sql'),'CREATE OR REPLACE FUNCTION public.insurance_bill_visit(','end $function$;'));
const M=mig('20261224240000'),MR=rf('supabase/rollbacks/20261224240000_desk_claims_entity_dues.rollback.sql');
const LVD=rf('tests/desk-claims-entity-dues-live-rollback.sql'),mid=(t,m)=>t.split('-- >>> '+m+' >>>\n')[1].split('\n-- <<< '+m+' <<<')[0];assert.equal(mid(LVD,'body'),mid(M,'body'),'live dry-run body == migration body');assert.equal(mid(LVD,'rollback'),mid(MR,'rollback'),'live dry-run rollback == rollback file');assert.match(LVD.trim(),/rollback;$/);
const shape=async()=>JSON.stringify([await q("select p.oid::regprocedure::text f,md5(pg_get_functiondef(p.oid)) h,(select string_agg(a.grantee::text||a.privilege_type,',' order by a.grantee::text,a.privilege_type) from aclexplode(p.proacl) a) acl from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','clinic_finance','public') and p.prokind='f' order by 1"),
 await q("select table_schema,table_name,column_name,is_nullable from information_schema.columns where table_schema in ('clinic_reception','clinic_finance') order by 1,2,3"),await q("select tgrelid::regclass::text t,tgname from pg_trigger where not tgisinternal order by 1,2"),await q("select conrelid::regclass::text t,conname from pg_constraint order by 1,2")]);
// ---- desk side: an entity with a finance contract, a service at 80% and one at 100%
const WHY='سجّلت خدمة غلط للمريض',direct=(x,o)=>({visit_id:x.v,order_ids:o,settle:'none',reason_code:'other',reason_text:WHY});
const run=async o=>{await as(RC);await cmd(live,'execute',{id:o,location_id:loc,materials:[],additional_confirmed:true});return (await one("select id from clinic_reception.invoices where order_id=$1 and kind='service'",[o])).id;};
await db.exec('reset role');const feId=(await one("insert into contracting_entities(name,category) values('جهة تجربة','insurance') returning id")).id;
await as(1);const ent=(await cmd(live,'entity',{name:'جهة تجربة',kind:'insurer'})).id;await q('update clinic_reception.entities set contracting_entity_id=$2 where id=$1',[ent,feId]);
const contract=async(code,coverage)=>{await as(1);const k=(await cmd(live,'entity_contract',{entity_id:ent,service_code:code,price:'300',coverage:String(coverage),from:date,to:'2030-01-01',reference:'EC-'+code,terms:'شروط تجربة'})).id;await as(3);await cmd(live,'entity_contract_review',{id:k,approve:true});return k;};
const kA=await contract('CR-A',80),kB=await contract('CR-B',100);
const xk=(await q("insert into contracting_entity_contracts(entity_id,status,contract_number) values($1,'active','T-1') returning id",[feId]))[0].id;await q('update clinic_reception.entity_contracts set external_contract_id=$2 where id=$1',[kA,xk]);
const covered=async(svc,k)=>{const x=await visitOf([svc]);await as(1);await cmd(live,'quote',{order_id:x.o[0],contract_id:k,authorization_ref:'AUTH-1'});return {...x,i:await run(x.o[0])};};
const acc=async(a,k,v)=>+(await one("select coalesce(sum(l.debit-l.credit),0)::float b from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where l.account=$1 and j.dimensions->>$2=$3",[a,k,v])).b;
const claim=async i=>one('select id,amount::float a,paid::float p,contractual::float c,allowance::float l,status s from clinic_reception.claims where invoice_id=$1',[i]);
const fin=async i=>one('select k.*,clinic_finance.claim_due(k.id)::float due from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id=k.desk_claim_id where c.invoice_id=$1',[i]);
const b1121=async()=>+(await one("select coalesce(sum(debit-credit),0) b from clinic_finance.lines where account='1121'")).b,entries=async()=>+(await one('select count(*) n from clinic_finance.entries')).n;
const F=new Date(Date.now()-40*864e5).toISOString().slice(0,10),T=new Date(Date.now()+3*864e5).toISOString().slice(0,10);const ws=async(who,e=null,t='')=>{await as(who);return call('entity_claims_workspace',[e,F,T,t]);};
const acct=(await one("select clinic_reception.account('1123') a")).a;if(acct!=='1121')await db.exec("reset role;alter function clinic_reception.account(text) rename to account_before_rcm;create function clinic_reception.account(p text) returns text language sql stable as $f$select case when p='1123' then '1121' else clinic_reception.account_before_rcm(p) end$f$");
// ---- 1) claims that are already there: linked once by the migration, no entry, 1121 unchanged; a partly paid one links what is left
const O1=await covered(svcA,kA),O2=await covered(svcB,kB),O3=await covered(svcA,kA),O4=await covered(svcA,kA);
await q("update clinic_reception.claims set paid=40 where invoice_id=$1",[O2.i]);await q("update clinic_reception.claims set allowance=5 where invoice_id=$1",[O4.i]);await q("update clinic_reception.claims set paid=amount,status='settled' where invoice_id=$1",[O3.i]);
const O5=await covered(svcA,kA);await as(1);await cmd(live,'request',{kind:'claim_correction',subject_id:(await claim(O5.i)).id,amount:'0',reason:'تجربة طلب',evidence:'تجربة'});
const s0=await shape(),bal0=await b1121(),e0=await entries();
await db.exec(M);await rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
assert.equal(await b1121(),bal0,'1121 before = after');assert.equal(await entries(),e0,'no new entry');
let k=await fin(O1.i);assert.equal(k.due,240);assert.equal(k.invoice_id,null);assert.equal(k.receivable_account_code,'1121');assert.equal(k.contract_id,xk);assert.equal((await fin(O2.i)).due,260,'what is left of the partly paid one');assert.equal(await fin(O3.i),undefined,'settled: not linked');assert.equal(await fin(O4.i),undefined,'carries an allowance: stays on the desk path');
assert.equal(await fin(O5.i),undefined,'a desk request on it waits: not yet');assert.equal((await one("select clinic_finance.desk_claims_sync() n")).n,0,'again = nothing');
// the way back right after it: everything as it was
await db.exec(MR);assert.equal(await shape(),s0,'rollback: functions, rights, columns, triggers, constraints');assert.equal(await b1121(),bal0);assert.equal((await q("select 1 from clinic_reception.claims where snapshot ? 'finance_claim_id'")).length,0);
await db.exec(M);
const p5=(await one("select r.id from clinic_reception.requests r where r.kind='claim_correction'")).id;await as(3);await cmd(live,'request_review',{id:p5,approve:true,note:'تمام'});assert.equal((await claim(O5.i)).s,'correction');
// ---- 2) a new claim at «نفّذ»: one finance row by itself; its only entries are the desk's own
const N=await covered(svcA,kA);k=await fin(N.i);assert.equal(k.due,240);assert.equal(await b1121(),bal0+240);assert.equal((await fin(O5.i)).due,240,'decided → linked with the next claim');
const src1=await q("select e.source from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where l.account='1121' and e.created_at>=(select created_at from clinic_reception.claims where invoice_id=$1)".replace('created_at from clinic_reception.claims where invoice_id','created_at from clinic_reception.invoices where id'),[N.i]);assert.deepEqual(src1.map(x=>x.source),['reception_payer_ar'],'one posting on 1121, the desk one');
let w=await ws(3,feId),row=w.invoices.find(x=>x.invoice_id===N.i);assert.equal(w.totals.count,4);assert.equal(+w.totals.remaining,240+260+240+240);assert.equal(row.claim_id,k.id);assert.equal(+row.remaining,240);assert.equal(row.voided,false);assert.equal(row.snapshot.entity_name,'جهة تجربة');assert.equal(+row.snapshot.patient_total,60);assert.equal(+row.snapshot.entity_total,240);assert.match(row.reference,/^RX-/);
assert.equal((await ws(3,key())).invoices.length,0,'another entity');assert.equal((await ws(3,feId,row.reference)).invoices.length>=1,true);assert.equal((await ws(3,feId,'مفيش كده')).invoices.length,0);
await rejects(()=>ws(4,feId),/لا تملك عرض/);
let doc=await (await as(3),call('entity_claim_document',['invoice',N.i]));assert.equal(doc.claim_id,k.id);assert.equal(doc.desk_claim,true);assert.equal(doc.lines.length,1);await as(4);await rejects(()=>call('entity_claim_document',['invoice',N.i]),/غير موجود|صلاحية/);
// ---- 3) the same visit is never billed twice
const vis=(await one('select archive_visit_id v from clinic_reception.visits where id=$1',[N.v])).v;assert(vis);await as(3);
await rejects(()=>call('entity_service_bill',[{visit_id:vis,service_id:key(),reference:'DUP-1',items:[],payment_method:'cash',payment_reference:'DUP-1',shift_id:key(),expected_quote:{}},key()]),/اتنفذت واتحاسبت في الاستقبال/);
await q('update patient_visits set contract_id=$2,insurance_plan_id=$3 where id=$1',[vis,key(),key()]);await as(3);await rejects(()=>call('entity_billing_context',[vis]),/اتنفذت واتحاسبت في الاستقبال/);await db.exec('reset role');
await as(3);await rejects(()=>db.query("select public.insurance_bill_visit($1,$2,'DUP-2','cash','DUP-2',$3,$4)",[vis,key(),key(),key()]),/اتنفذت واتحاسبت في الاستقبال|permission denied/);
// ---- 4) one path: the desk's claim requests stop at a linked claim; an unlinked one still works
const cid=(await claim(N.i)).id;for(const kind of ['claim_payment','claim_contractual','claim_loss','claim_submit','claim_correction']){await as(1);await rejects(()=>cmd(live,'request',{kind,subject_id:cid,amount:'10',reason:'تجربة طلب',evidence:'تجربة',method:'bank',reference:'X-1',shift_id:s4}),/بقت في الحسابات/);}
// ---- 5) collection in finance: once, off 1121; the desk claim follows
let e1=await entries(),b1=await b1121();const tk=key();await as(3);await call('entity_claim_collect',[k.id,100,'bank','TR-1',null,tk]);await as(3);await call('entity_claim_collect',[k.id,100,'bank','TR-1',null,tk]);
assert.equal(await entries(),e1+1);assert.equal(await b1121(),b1-100);assert.deepEqual({...(await claim(N.i)),id:0},{id:0,a:240,p:100,c:0,l:0,s:'ready'});
await as(3);await rejects(()=>call('entity_claim_collect',[k.id,141,'bank','TR-2',null,key()]),/يتجاوز/);
// ---- 6) a contractual cut, approved by a second person: 4153/1121 once, the desk claim and the doctor's fee follow
const fee0=await acc('2120','invoice_id',N.i);await as(1);const ad=await call('entity_claim_adjust',['request',{claim_id:k.id,kind:'contractual',amount:40,reference:'ADJ-1',reason:'خطاب استقطاع تجربة'},key()]);assert.equal((await claim(N.i)).c,0,'waiting: nothing moved');
b1=await b1121();await as(3);await call('entity_claim_adjust',['review',{id:ad,approve:true,note:'راجعنا الخطاب'},key()]);assert.equal(await b1121(),b1-40);assert.equal((await claim(N.i)).c,40);assert.equal((await fin(N.i)).due,100);
const rq=await one("select * from clinic_reception.requests where subject_id=$1 and kind='claim_contractual'",[cid]);assert.equal(rq.status,'approved');assert.equal(+rq.amount,40);
assert.equal(await acc('2120','invoice_id',N.i)-fee0,8,'20% of the 40 cut leaves the doctor');
// … a loss, then the rest is collected: settled on both sides
await as(1);const ls=await call('entity_claim_adjust',['request',{claim_id:k.id,kind:'credit_loss',amount:20,reference:'LS-1',reason:'تعثر تجربة'},key()]);await as(3);await call('entity_claim_adjust',['review',{id:ls,approve:true,note:'مراجعة'},key()]);assert.equal((await claim(N.i)).l,20);
await as(3);await call('entity_claim_collect',[k.id,100,'bank','TR-3',null,key()]);assert.deepEqual({...(await claim(N.i)),id:0},{id:0,a:240,p:200,c:40,l:0,s:'settled'});assert.equal((await fin(N.i)).due,0);
// ---- 7) a batch: create → approve → sent; the desk claim follows; a claim in it cannot be voided at the desk
const B1=await covered(svcB,kB),kb=await fin(B1.i);await as(1);const bt=await call('entity_claim_batch_command',['create',{entity_id:feId,reference:'CLM-D1',from:F,to:T,claim_ids:[kb.id]},key()]);
const bd=async()=>{await as(3);return call('entity_claim_document',['batch',bt]);};let d=await bd();assert.equal(d.lines.length,1);assert.equal(+d.lines[0].claimed_amount,300);assert.equal((await ws(3,feId)).batches.find(x=>x.id===bt).invoice_count,1);assert.equal((await ws(3,feId)).invoices.find(x=>x.invoice_id===B1.i).batch_id,bt);
let c=await CR(RC,'context',{visit_id:B1.v,order_ids:B1.o},null);assert.equal(c.quote.ok,false,'in a batch: not at the desk');await rejects(()=>CR(RC,'submit',direct(B1,B1.o)),/مطالبة لجهة/);
await as(1);await call('entity_claim_batch_command',['submit_review',{id:bt,revision:d.revision,note:'للمراجعة'},key()]);d=await bd();await as(3);await call('entity_claim_batch_command',['approve',{id:bt,revision:d.revision,note:'راجعنا المستندات'},key()]);d=await bd();assert.equal(d.status,'approved');
await as(1);await call('entity_claim_batch_command',['sent',{id:bt,revision:d.revision,note:'تسليم يدوي'},key()]);assert.equal((await claim(B1.i)).s,'submitted');
// the older «تحصيل تأمين» button in the accounts lands on the same path
await as(3);await call('clinic_finance_insurance_collect',[kb.id,30,'bank','TR-OLD',null,key()]);assert.equal((await claim(B1.i)).p,30);assert.equal((await fin(B1.i)).due,270);
// ---- 8) voided at the desk: both sides back to zero, no new road in finance
const V=await covered(svcA,kA),kv=await fin(V.i);b1=await b1121();c=await CR(RC,'context',{visit_id:V.v,order_ids:V.o},null);assert.equal(c.quote.direct,true);assert.equal((await CR(RC,'submit',direct(V,V.o))).status,'done');
assert.equal(await b1121(),b1-240);assert.equal((await fin(V.i)).status,'cancelled');assert.equal((await fin(V.i)).due,0);w=await ws(3,feId);row=w.invoices.find(x=>x.invoice_id===V.i);assert.equal(row.voided,true);assert.equal(row.claim_id,null);assert.equal(+row.remaining,0);
await as(3);await rejects(()=>call('entity_claim_collect',[kv.id,10,'bank','TR-V',null,key()]),/./);await as(1);await rejects(()=>call('entity_claim_batch_command',['create',{entity_id:feId,reference:'CLM-D2',from:F,to:T,claim_ids:[kv.id]},key()]),/./);
// ---- 9) the older finance screens still read the claim, without an invoice of its own
await as(3);const sn=await call('clinic_finance_snapshot',[F,T,0]);assert.equal((sn.insurance_claims||[]).find(x=>x.id===kb.id).invoice_reference,kb.reference);const iwk=await call('insurance_claims_workspace',[null]);assert(JSON.stringify(iwk).includes(kb.id));
// an accountant who did not run the service sees the same claims, in the entity's dues, in the accounts' list and as a document (before: 0 rows)
{const all=(await ws(3,feId)).invoices.length;assert(all>0);await db.exec('reset role');const old=(await one('select role from public.admins where id=$1',[id(4)])).role;await q("update public.admins set role='accountant' where id=$1",[id(4)]);await q("insert into public.admin_module_permissions(admin_id,module_key,can_view,can_create) values($1,'accounting',true,true) on conflict do nothing",[id(4)]);
 const mine=await ws(4,feId);assert.equal(mine.can_review,false);assert.equal(mine.invoices.length,all);await as(4);assert((await call('clinic_finance_snapshot',[F,T,0])).insurance_claims.some(x=>x.id===kb.id));
 await db.exec('reset role');await q('update public.admins set role=$2 where id=$1',[id(4),old]);await as(4);await rejects(async()=>{const r=await ws(4,feId);if(!r.can_view)throw Error('لا');},/./);}
await db.exec("select set_config('t.vis','{b0000000-0000-4000-8000-000000000002}',false)");assert.equal((await ws(3,feId)).invoices.length,0,'another branch sees nothing');await as(3);assert(!JSON.stringify(await call('insurance_claims_workspace',[null])).includes(kb.id));await db.exec("reset role;select set_config('t.vis','',false)");
// ---- 10) «نفّذ» never stops because of the link, and what failed is linked with the next claim
await db.exec("alter function clinic_finance.desk_claim_doc(uuid) rename to desk_claim_doc_x;create function clinic_finance.desk_claim_doc(p uuid) returns jsonb language plpgsql as $f$begin raise exception 'تجربة';end$f$");
const X=await covered(svcA,kA);assert.equal((await claim(X.i)).a,240);assert.equal(await fin(X.i),undefined);assert.equal((await q("select 1 from clinic_finance.audit where action='desk_claim_link_failed'")).length>0,true);
await db.exec("reset role;drop function clinic_finance.desk_claim_doc(uuid);alter function clinic_finance.desk_claim_doc_x(uuid) rename to desk_claim_doc");await covered(svcA,kA);assert.equal((await fin(X.i)).due,240);
// ---- 11) an approval that arrives after the service: the claim's own price, the cash price above it, the difference as a discount
const L=await visitOf([svcA]),li=await run(L.o[0]);await q("insert into clinic_reception.claims(workspace_id,invoice_id,entity_id,amount,authorization_ref,snapshot) values($1,$2,$3,160,'AUTH-L',$4)",[live,li,ent,JSON.stringify({after_service:true,price:200,quantity:1,coverage:80,contract_id:xk})]);
await as(3);doc=await call('entity_claim_document',['invoice',li]);assert.deepEqual([+doc.lines[0].gross,+doc.lines[0].discount,+doc.total,+doc.patient_total,+doc.entity_total,doc.authorization_ref],[300,100,200,40,160,'AUTH-L']);assert.equal((await fin(li)).due,160);
// ---- 12) what the entity owes in finance = what the desk claims say, line by line; closed helpers; balanced; rollback refused once used
assert.equal((await q("select 1 from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id=k.desk_claim_id where clinic_finance.claim_due(k.id)<>c.amount-c.paid-c.contractual")).length,0);
for(const f of ['desk_claim_link(uuid)','desk_claims_sync()','desk_claim_doc(uuid)','desk_claim_money(uuid,numeric,numeric,text)','entity_claims_workspace_before_desk(uuid,date,date,text)'])assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f])).p,false);
assert.equal((await q("select entry_id from clinic_finance.lines group by entry_id having sum(debit)<>sum(credit)")).length,0);assert.equal((await q("select entry_id from clinic_reception.journal_lines group by entry_id having sum(debit)<>sum(credit)")).length,0);
await db.exec('reset role');await rejects(()=>db.exec(MR),/اشتغلت على مطالبات/);await db.exec('rollback');
await db.close();console.log('desk-claims-entity-dues-sql ok');}}
})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'desk-claims-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+(setup+'\n{'+setup2+body).replace(/\$\{ROOT\}/g,JSON.stringify(path.resolve(__dirname,'..'))));try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
