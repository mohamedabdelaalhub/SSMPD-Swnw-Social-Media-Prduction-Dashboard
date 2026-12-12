// ci:fast
// «تعديل الزيارة» (owner 2026-12-12 «نفّذ»; mig 20261212300000). PGlite with stubs of the reception / finance pieces + the real migration.
// Checks: ONE request for a finished visit (names only, no fee in the request), the new doctor must have a contract, guards (same doctor,
// open service, pending request, «الزيارة اتسجلت غلط» pending, nurse-performed); the employee cannot approve or see the fees; the
// reviewer's «قبل / بعد» shows the fee move; approve X-ray د. رشاد 90 (30%) → د. هبة 150 (50%) via Dr 2120/Cr 5111 + Dr 5111/Cr 2120,
// order + agreement follow; a part already in a payout → Dr 1194; a unit with 0% → the execution formula; «مريض الدكتور نفسه» rate is
// asked with the new doctor and the order is NOT left changed; reject changes nothing; the notice label; rollback + re-apply.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const A={rec:'00000000-0000-0000-0000-0000000000a1',rec2:'00000000-0000-0000-0000-0000000000a2',fin:'00000000-0000-0000-0000-0000000000f1'};
 const WS='11111111-1111-1111-1111-111111111111';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text);insert into public.admins values('${A.rec}','منى'),('${A.rec2}','سارة'),('${A.fin}','المدير المالي');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select current_setting('t.me',true)='${A.fin}'$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${WS}','live');
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language sql stable as $$select public.my_admin_id()$$;
  create function clinic_reception.today() returns date language sql stable as $$select current_date$$;
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,doctor_key text,active boolean default true);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,department text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,status text default 'completed');
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid unique);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,status text,snapshot jsonb,
    net_revenue numeric,agreement_id uuid,doctor_fee numeric,performed_by uuid);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,order_id uuid unique,visit_id uuid,amount numeric,created_at timestamptz default now());
  create table clinic_reception.doctor_agreements(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,service_code text,rate numeric,
    deduct_material_cost boolean default false,valid_from date default '2026-01-01',valid_to date default '2027-12-31',status text default 'active',finance_contract_id uuid);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,service_scope text,rate numeric,basis text default 'performed',
    base_scope text default 'service',deduction text default 'none',status text default 'active',valid_from date default '2026-01-01',valid_to date default '2027-12-31',fee_kind text default 'percent');
  create function clinic_finance.doctor_contract_for_service(p_doctor text,p_code text,p_name text,p_department text,p_on date) returns setof clinic_finance.doctor_contracts
   language sql stable as $$
   with live as (select * from clinic_finance.doctor_contracts c where c.doctor_key=p_doctor and c.status='active' and p_on between c.valid_from and c.valid_to),
   exact as (select * from live c where c.service_scope=p_code or (p_name is not null and c.service_scope=p_name)),
   dept as (select * from live c where nullif(btrim(p_department),'') is not null and c.service_scope='قسم:'||btrim(p_department))
   select * from exact union all select * from dept where not exists (select 1 from exact)$$;
  -- «مريض الدكتور نفسه»: the stub gives 80% when the ORDER's doctor is the owner flagged on the order snapshot
  create function clinic_reception.fee_rate(p_order uuid,p_contract uuid,p_rate numeric) returns numeric language sql stable as $$
   select case when o.snapshot->>'own_owner'=o.provider_id::text then 80 else p_rate end from clinic_reception.orders o where o.id=p_order$$;
  create function clinic_reception.platform_cut(p_order uuid,p_net numeric) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_reception.referral_cut(p_order uuid) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_reception.sync_doctor_contract(p_workspace uuid,p_order uuid,p_provider uuid) returns void language plpgsql as $$
   declare o clinic_reception.orders%rowtype;p clinic_reception.providers%rowtype;c clinic_finance.doctor_contracts%rowtype;begin
   select * into o from clinic_reception.orders where id=p_order;select * into p from clinic_reception.providers where id=p_provider;
   if exists(select 1 from clinic_reception.doctor_agreements a where a.provider_id=p.id and a.service_code=o.snapshot->>'code' and a.status='active') then return;end if;
   if p.doctor_key is null then insert into clinic_reception.doctor_agreements(workspace_id,provider_id,service_code,rate) values(p_workspace,p.id,o.snapshot->>'code',0);return;end if;
   select * into c from clinic_finance.doctor_contract_for_service(p.doctor_key,o.snapshot->>'code',null,null,current_date) limit 1;
   insert into clinic_reception.doctor_agreements(workspace_id,provider_id,service_code,rate,deduct_material_cost,finance_contract_id) values(p_workspace,p.id,o.snapshot->>'code',c.rate,c.deduction='cost',c.id);end$$;
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric not null default 0 check(amount>=0),
    payload jsonb,reason text,evidence text,status text not null default 'pending',created_by uuid,reviewed_by uuid,review_note text,created_at timestamptz default now(),
    constraint requests_kind_check check (kind in ('credit_note','refund','method_fix','service_void','doctor_payout')));
  create table clinic_reception.source_fixes(id uuid primary key default gen_random_uuid(),visit_id uuid,status text);
  create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid,description text,dimensions jsonb,unique(workspace_id,source,source_id));
  create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric,credit numeric);
  create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid language plpgsql as $$declare v uuid;begin
   insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values(p_workspace,p_source,p_id,p_description,p_dimensions) returning id into v;
   insert into clinic_reception.journal_lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);return v;end$$;
  create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(),status text);
  create table clinic_finance.desk_payout_rx(payout_id uuid,rx_invoice_id uuid,doctor_key text,fee numeric);
  create function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable as $$select p_kind in ('refund','service_void','method_fix','credit_note')$$;
  create function clinic_reception.review_operation(p_workspace uuid,p_payload jsonb,p_me uuid) returns jsonb language sql as $$select jsonb_build_object('base',true)$$;
  create function clinic_reception.request_decision_notify() returns trigger language plpgsql as $$declare x text := new.kind; label text; subj text; begin
   label := case
        when x = 'service_void' then 'إلغاء خدمة اتدخلت بالغلط'
        else 'طلب ' || coalesce(x, '') end;
   if nullif(new.amount::text, '') is not null and x not in ('service_void') then subj := '0'; end if;
   return new; end$$;`);
 const as=id=>db.exec(`select set_config('t.me','${id}',false)`);
 const M=fs.readFileSync('supabase/migrations/20261212300000_reception_visit_edit.sql','utf8');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const ins=async(t,o)=>(await one(`insert into ${t}(${Object.keys(o).join(',')}) values(${Object.keys(o).map((_,i)=>'$'+(i+1)).join(',')}) returning id`,Object.values(o).map(v=>v&&typeof v==='object'?JSON.stringify(v):v))).id;
 const P={taki:await ins('clinic_reception.providers',{workspace_id:WS,name:'تقي خميس',doctor_key:'taki'}),rashad:await ins('clinic_reception.providers',{workspace_id:WS,name:'محمد رشاد',doctor_key:'rashad'}),
  heba:await ins('clinic_reception.providers',{workspace_id:WS,name:'هبة علي',doctor_key:'heba'}),nokey:await ins('clinic_reception.providers',{workspace_id:WS,name:'كريم بدون عقد',doctor_key:'karim'}),
  unit:await ins('clinic_reception.providers',{workspace_id:WS,name:'الأشعة',doctor_key:null})};
 const S={k:await ins('clinic_reception.services',{workspace_id:WS,code:'K1',name:'كشف الأسنان',department:'الأسنان'}),x:await ins('clinic_reception.services',{workspace_id:WS,code:'X5',name:'أشعة أسنان',department:'الأشعة'})};
 const C={rashad:await ins('clinic_finance.doctor_contracts',{doctor_key:'rashad',service_scope:'X5',rate:30}),heba:await ins('clinic_finance.doctor_contracts',{doctor_key:'heba',service_scope:'X5',rate:50}),
  taki:await ins('clinic_finance.doctor_contracts',{doctor_key:'taki',service_scope:'X5',rate:40})};
 const AG={rashad:await ins('clinic_reception.doctor_agreements',{workspace_id:WS,provider_id:P.rashad,service_code:'X5',rate:30,finance_contract_id:C.rashad}),
  taki:await ins('clinic_reception.doctor_agreements',{workspace_id:WS,provider_id:P.taki,service_code:'K1',rate:40}),
  unit:await ins('clinic_reception.doctor_agreements',{workspace_id:WS,provider_id:P.unit,service_code:'X5',rate:0})};
 // a finished visit: كشف (تقي, fee 100) + أشعة (رشاد, 300 × 30% = 90)
 const visit=async(xProv,xAg,xFee,extra={})=>{const a=await ins('clinic_reception.appointments',{workspace_id:WS}),v=await ins('clinic_reception.visits',{appointment_id:a});
  const mk=async(svc,code,name,prov,ag,net,fee,more={})=>{const o=await ins('clinic_reception.orders',Object.assign({workspace_id:WS,visit_id:v,service_id:svc,provider_id:prov,status:'completed',snapshot:{code,name},net_revenue:net,agreement_id:ag,doctor_fee:fee},more));
   const i=await ins('clinic_reception.invoices',{workspace_id:WS,order_id:o,visit_id:v,amount:net});
   if(fee>0){const j=await ins('clinic_reception.journal',{workspace_id:WS,source:'doctor_fee',source_id:o,description:'استحقاق',dimensions:{provider_id:prov,invoice_id:i,order_id:o,visit_id:v}});
    await q("insert into clinic_reception.journal_lines values($1,'5111',$2,0),($1,'2120',0,$2)",[j,fee]);}return {o,i};};
  const k=await mk(S.k,'K1','كشف الأسنان',P.taki,AG.taki,250,100),x=await mk(S.x,'X5','أشعة أسنان',xProv,xAg,300,xFee,extra);return {a,v,k,x};};
 const req=(a,changes,reason='اللي عملت الأشعة د. هبة مش د. رشاد',tok)=>one('select public.clinic_reception_visit_edit_request($1,$2,$3::jsonb,$4,$5) r',[WS,a,JSON.stringify(changes),reason,tok||crypto.randomUUID()]).then(x=>x.r);
 const review=(id,approve,note='تمام')=>one('select clinic_reception.review_operation($1,$2::jsonb,public.my_admin_id()) r',[WS,JSON.stringify({id,approve,note})]).then(x=>x.r);
 const bal=async(acc,prov)=>+(await one("select coalesce(sum(l.debit-l.credit),0) b from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where l.account=$1 and ($2::text is null or j.dimensions->>'provider_id'=$2)",[acc,prov])).b;

 // 1) ONE request, names only
 const v1=await visit(P.rashad,AG.rashad,90);
 await as(A.rec);
 await assert.rejects(()=>req(v1.a,[{order_id:v1.x.o,provider_id:P.rashad}]),/نفس الدكتور/);
 await assert.rejects(()=>req(v1.a,[{order_id:v1.x.o,provider_id:P.nokey}]),/مالوش عقد واحد معتمد/);
 await assert.rejects(()=>req(v1.a,[{order_id:v1.x.o,provider_id:P.heba}],'قصير'),/اكتب السبب/);
 const tok=crypto.randomUUID();
 const r1=await req(v1.a,[{order_id:v1.x.o,provider_id:P.heba}],undefined,tok);
 assert.equal(r1.replayed,false);
 assert.equal((await req(v1.a,[{order_id:v1.x.o,provider_id:P.heba}],undefined,tok)).replayed,true,'same token = same request');
 await assert.rejects(()=>req(v1.a,[{order_id:v1.k.o,provider_id:P.heba}]),/مستني الموافقة/,'one pending edit per visit');
 const R1=await one('select * from clinic_reception.requests where id=$1',[r1.id]);
 assert.deepEqual([R1.kind,R1.status,+R1.amount,R1.payload.changes.length,R1.payload.changes[0].from_name,R1.payload.changes[0].to_name],['visit_edit','pending',0,1,'محمد رشاد','هبة علي']);
 assert.ok(!/moved|new_fee|paid|rate/.test(JSON.stringify(R1.payload)),'no doctor fee in the request the employee sees');
 assert.equal((await one('select provider_id from clinic_reception.orders where id=$1',[v1.x.o])).provider_id,P.rashad,'nothing changes before approval');
 // 2) the employee cannot see the fees or decide
 await assert.rejects(()=>one('select public.clinic_reception_visit_edit_preview($1,$2)',[WS,r1.id]),/للمدير المالي/);
 await assert.rejects(()=>review(r1.id,true),/للمدير المالي/);
 // 3) the reviewer: «قبل / بعد» with the fee move, then approve
 await as(A.fin);
 const pv=(await one('select public.clinic_reception_visit_edit_preview($1,$2) r',[WS,r1.id])).r;
 assert.deepEqual([pv.status,pv.lines[0].service,pv.lines[0].from_name,pv.lines[0].to_name,+pv.lines[0].moved,+pv.lines[0].new_fee,+pv.lines[0].paid],['pending','أشعة أسنان','محمد رشاد','هبة علي',90,150,0]);
 await assert.rejects(()=>review(r1.id,true,''),/سبب القرار/);
 const d1=await review(r1.id,true,'معتمد');assert.equal(d1.status,'approved');
 const o1=await one('select * from clinic_reception.orders where id=$1',[v1.x.o]);
 assert.equal(o1.provider_id,P.heba);assert.equal(+o1.doctor_fee,150);
 const nag=await one('select * from clinic_reception.doctor_agreements where id=$1',[o1.agreement_id]);assert.deepEqual([nag.provider_id,+nag.rate],[P.heba,50],'the new doctor\'s agreement, as «تنفيذ» makes it');
 assert.equal(await bal('2120',P.rashad),0,'رشاد: 90 taken back');assert.equal(await bal('2120',P.heba),-150,'هبة: owed 150');
 const ins1=await one("select j.dimensions d from clinic_reception.journal j where j.source='visit_edit_fee_in'");assert.deepEqual([ins1.d.provider_id,ins1.d.invoice_id,ins1.d.visit_id],[P.heba,v1.x.i,v1.v],'original dimensions, provider swapped');
 assert.equal((await one('select count(*)::int n from clinic_reception.visit_edit_lines where request_id=$1',[r1.id])).n,1);
 assert.equal((await one('select provider_id from clinic_reception.orders where id=$1',[v1.k.o])).provider_id,P.taki,'the كشف is not touched');
 assert.equal((await one('select status from clinic_reception.requests where id=$1',[r1.id])).status,'approved');
 await assert.rejects(()=>review(r1.id,true,'تاني'),/مراجعًا آخر/,'decided once');
 const pv2=(await one('select public.clinic_reception_visit_edit_preview($1,$2) r',[WS,r1.id])).r;assert.deepEqual([pv2.status,+pv2.lines[0].new_fee],['approved',150]);
 // 4) the part already in a payout → Dr 1194 on the old doctor
 const v2=await visit(P.rashad,AG.rashad,90);
 const po=await ins('clinic_finance.doctor_payouts',{status:'approved'});await q("insert into clinic_finance.desk_payout_rx values($1,$2,'rashad',90)",[po,v2.x.i]);
 await as(A.rec);const r2=await req(v2.a,[{order_id:v2.x.o,provider_id:P.heba}]);
 await as(A.rec);await assert.rejects(()=>review(r2.id,true),/للمدير المالي/);
 await as(A.fin);await review(r2.id,true,'معتمد');
 const paid=await one("select sum(l.debit) filter (where l.account='1194') d,sum(l.credit) filter (where l.account='5111') c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.source='visit_edit_fee_paid'");
 assert.deepEqual([+paid.d,+paid.c],[90,90],'already paid out → a debt on رشاد');
 assert.equal((await q("select 1 from clinic_reception.journal j join clinic_reception.visit_edit_lines l on l.id=j.source_id where j.source='visit_edit_fee_out' and l.request_id=$1",[r2.id])).rows.length,0,'nothing left owed to take back from 2120');
 // 5) a unit with 0% → the execution formula on the service value (300 × 50%)
 const v3=await visit(P.unit,AG.unit,0);
 await as(A.rec);const r3=await req(v3.a,[{order_id:v3.x.o,provider_id:P.heba}]);
 await as(A.fin);const d3=await review(r3.id,true,'معتمد');assert.deepEqual([+d3.lines[0].moved,+d3.lines[0].new_fee],[0,150]);
 // 6) «مريض الدكتور نفسه»: the rate is asked with the NEW doctor on the order; the request leaves the order as it was
 const v4=await visit(P.rashad,AG.rashad,90,{snapshot:{code:'X5',name:'أشعة أسنان',own_owner:P.taki}});
 await as(A.rec);const r4=await req(v4.a,[{order_id:v4.x.o,provider_id:P.taki}]);
 assert.equal((await one('select provider_id from clinic_reception.orders where id=$1',[v4.x.o])).provider_id,P.rashad,'the quote undid its trial change');
 await as(A.fin);assert.equal(+(await one('select public.clinic_reception_visit_edit_preview($1,$2) r',[WS,r4.id])).r.lines[0].new_fee,240,'90 × 80 ÷ 30');
 // reject changes nothing
 assert.equal((await review(r4.id,false,'مش صحيح')).status,'rejected');
 assert.equal((await one('select provider_id,doctor_fee from clinic_reception.orders where id=$1',[v4.x.o])).provider_id,P.rashad);
 // 7) guards: open service / «الزيارة اتسجلت غلط» pending / nurse-performed / another visit's service
 const v5=await visit(P.rashad,AG.rashad,90);await as(A.rec);
 await q("insert into clinic_reception.requests(workspace_id,kind,subject_id,payload,status) values($1,'service_void',$2,$3,'pending')",[WS,v5.x.i,JSON.stringify({visit_id:v5.v})]);
 await assert.rejects(()=>req(v5.a,[{order_id:v5.x.o,provider_id:P.heba}]),/الزيارة اتسجلت غلط/);
 const v6=await visit(P.rashad,AG.rashad,90,{performed_by:A.rec2});
 await assert.rejects(()=>req(v6.a,[{order_id:v6.x.o,provider_id:P.heba}]),/ممرض/);
 await assert.rejects(()=>req(v6.a,[{order_id:v1.x.o,provider_id:P.rashad}]),/مش في الزيارة دي/);
 const v7=await visit(P.rashad,AG.rashad,90);await q("update clinic_reception.orders set status='ordered' where id=$1",[v7.k.o]);
 await assert.rejects(()=>req(v7.a,[{order_id:v7.x.o,provider_id:P.heba}]),/لسه ما اتنفذتش/);
 // other kinds still go to the previous chain; the money list knows the new kind; the notice label
 assert.equal((await one("select clinic_reception.review_operation($1,'{\"id\":\"00000000-0000-0000-0000-000000000000\"}'::jsonb,null) r",[WS])).r.base,true);
 assert.equal((await one("select clinic_reception.money_request_kind('visit_edit') r")).r,true);
 const nd=(await one("select pg_get_functiondef('clinic_reception.request_decision_notify()'::regprocedure) d")).d;
 assert.ok(nd.includes("when x = 'visit_edit' then 'تعديل زيارة'")&&nd.includes("x not in ('service_void', 'visit_edit')"));
 // the live dry run carries the body; rollback keeps the history (requests exist) and restores the chain; re-apply
 const LIVEF=fs.readFileSync('tests/reception-visit-edit-live-rollback.sql','utf8');
 assert.ok(LIVEF.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()));assert.match(LIVEF.trim(),/rollback;$/);
 await db.exec(fs.readFileSync('supabase/rollbacks/20261212300000_reception_visit_edit.rollback.sql','utf8'));
 assert.equal((await one("select to_regprocedure('public.clinic_reception_visit_edit_request(uuid,uuid,jsonb,text,uuid)') r")).r,null);
 assert.equal((await one("select clinic_reception.money_request_kind('visit_edit') r")).r,false);
 assert.ok(!(await one("select pg_get_functiondef('clinic_reception.request_decision_notify()'::regprocedure) d")).d.includes('visit_edit'));
 assert.equal((await one("select count(*)::int n from clinic_reception.visit_edit_lines")).n,3,'history kept');
 await db.exec(M);
 assert.equal((await one("select pg_get_constraintdef(oid) d from pg_constraint where conname='requests_kind_check'")).d.split('visit_edit').length,2,'kind listed once');
 console.log('PASS visit edit: one request (names only), contract + guards, employee cannot decide or see fees, preview before/after, X-ray 90→150 via 2120/5111, paid part → 1194, unit 0% → execution formula, own-patient rate asked with the new doctor (order left as is), reject, notice label, rollback + re-apply.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
