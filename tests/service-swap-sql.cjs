// ci:fast
// 20261214140000 «تبديل الخدمة بعد التنفيذ» (item 3 part 2, option A). PGlite with stubs of the reception request / finance pieces, then
// the real 20261214130000 «اعتماد التشغيل» and this migration:
//  * request: executed service only; package / entity service, a pending request, the same service, a missing reason → refused;
//  * ops first (the swap is held for «اعتماد التشغيل»), then finance; finance cannot decide while ops is pending, never its own ops;
//  * approve = ONE service_void request in the requester's name, approved through the existing review chain (stub marks it like the real
//    one: request approved + the old order cancelled), the swap «voided»; reject = nothing cancelled;
//  * «نفّذ الخدمة الجديدة» re-opens the closed visit (appointment back to arrived); executing an order of the new service on that visit
//    marks the swap «done»; the list shows the trail; the rollback is refused once a swap exists, exact otherwise.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const OPS=fs.readFileSync('supabase/migrations/20261214130000_ops_approval_step.sql','utf8'),MIG=fs.readFileSync('supabase/migrations/20261214140000_service_swap.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261214140000_service_swap.rollback.sql','utf8');
{const L=fs.readFileSync('tests/service-swap-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const A={rec:'00000000-0000-0000-0000-0000000000a1',sh:'00000000-0000-0000-0000-0000000000b1',fin:'00000000-0000-0000-0000-0000000000f1',su:'00000000-0000-0000-0000-0000000000e1'};
 const WS='11111111-1111-1111-1111-111111111111';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  insert into public.admins values('${A.rec}','منى','reception',true),('${A.sh}','شروق','reception',true),('${A.fin}','المدير المالي','financial_manager',true),('${A.su}','سوبر','super_admin',true);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select public.has_role('financial_manager')$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${WS}','live');
  create table clinic_reception.members(workspace_id uuid,admin_id uuid,capabilities text[]);insert into clinic_reception.members select '${WS}',id,array['view','collect'] from public.admins;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language sql stable as $$select public.my_admin_id()$$;
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),name text,file_no text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,status text);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,status text,closed_at timestamptz,close_note text);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,price numeric,active boolean default true);
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,snapshot jsonb,entitlement_id uuid,created_at timestamptz default now());
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,order_id uuid,patient_id uuid,kind text default 'service',amount numeric,payer_amount numeric default 0,package_id uuid,created_at timestamptz default now());
  create table clinic_reception.claims(id uuid primary key default gen_random_uuid(),invoice_id uuid);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric,payload jsonb,reason text,evidence text,
    status text default 'pending',created_by uuid,created_at timestamptz default now(),reviewed_by uuid,review_note text,
    constraint requests_kind_check check(kind in ('service_void','refund','visit_edit')));
  create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
  create function clinic_reception.admin_name(a uuid) returns text language sql stable as $$select name from public.admins where id=a$$;
  -- the LIVE shape after 20261213100000 (approval cases appended after 'visit_edit')
  create function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path = pg_catalog as $$ select p_kind in ('refund', 'service_void', 'visit_edit', 'approval_conversion', 'approval_refund') $$;
  -- the existing review chain, reduced to what a service_void approval does (request approved + the old order cancelled)
  create function clinic_reception.review_operation(p_workspace uuid,p_payload jsonb,p_me uuid) returns jsonb language plpgsql as $f$declare r clinic_reception.requests%rowtype;begin
    select * into r from clinic_reception.requests where id=(p_payload->>'id')::uuid;
    if r.created_by=p_me then raise exception 'الطلب يحتاج مراجعًا آخر';end if;
    update clinic_reception.requests set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end,reviewed_by=p_me,review_note=p_payload->>'note' where id=r.id;
    if r.kind='service_void' and (p_payload->>'approve')::boolean then update clinic_reception.orders set status='cancelled' where id=(select order_id from clinic_reception.invoices where id=r.subject_id);end if;
    return jsonb_build_object('base',true);end$f$;
  create function public.is_super() returns boolean language sql stable as $$select public.has_role('super_admin')$$;
  create function clinic_reception.can_manage(p uuid) returns boolean language sql stable as $$select public.my_admin_id()='${A.sh}'::uuid$$;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$select jsonb_build_object('visible',true,'requests','[]'::jsonb)$$;`);
 await db.exec(OPS);
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const pt=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجربة','F-1') returning id")).id;
 const s1=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','حشو عصب',1000) returning id`)).id,s2=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','حشو عادي',400) returning id`)).id;
 const visit=async(pkg)=>{const ap=(await one(`insert into clinic_reception.appointments(workspace_id,status) values('${WS}','completed') returning id`)).id;
  const v=(await one(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,closed_at) values('${WS}',$1,$2,'completed',now()-interval '2 days') returning id`,[ap,pt])).id;
  const o=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,snapshot) values('${WS}',$1,$2,'completed','{"name":"حشو عصب"}') returning id`,[v,s1])).id;
  const i=(await one(`insert into clinic_reception.invoices(workspace_id,order_id,patient_id,amount,package_id) values('${WS}',$1,$2,1000,$3) returning id`,[o,pt,pkg||null])).id;return {ap,v,o,i};};
 const sw=(a,p)=>one('select public.clinic_reception_service_swap($1,$2,$3::jsonb) r',[WS,a,JSON.stringify(p||{})]).then(x=>x.r);
 const review=(id,approve,note='تمام')=>one('select clinic_reception.review_operation($1,$2::jsonb,public.my_admin_id()) r',[WS,JSON.stringify({id,approve,note})]).then(x=>x.r);
 const ops=(a,p)=>one('select public.clinic_reception_ops_approval($1,$2,$3::jsonb) r',[WS,a,JSON.stringify(p||{})]).then(x=>x.r);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // #1440 then #1441 in order on the live-shaped money_request_kind: the swap kind added, the approval-case kinds kept
 for(const k of ['service_swap','visit_edit','approval_conversion','approval_refund','refund'])assert.equal((await one('select clinic_reception.money_request_kind($1) r',[k])).r,true,k+' is a money kind');
 assert.equal((await one("select clinic_reception.money_request_kind('expense') r")).r,false);
 await as(A.su);await ops('grant',{admin_id:A.sh});
 const V=await visit();await as(A.rec);
 await assert.rejects(()=>sw('request',{order_id:V.o,service_id:s2,reason:'x'}),/اكتب السبب/);
 await assert.rejects(()=>sw('request',{order_id:V.o,service_id:s1,reason:'الدكتور عمل حشو عادي'}),/نفس الخدمة/);
 const P=await visit('00000000-0000-0000-0000-00000000aaaa');await assert.rejects(()=>sw('request',{order_id:P.o,service_id:s2,reason:'الدكتور عمل حشو عادي'}),/باكج/);
 {const os=await sw('orders',{visit_id:V.v});assert.equal(os.length,1);assert.equal(os[0].why_not,null,'swappable');const op=await sw('orders',{visit_id:P.v});assert.equal(op[0].why_not,'من باكج');}
 const r=await sw('request',{order_id:V.o,service_id:s2,reason:'الدكتور عمل حشو عادي مش عصب',token:'t1'});assert.equal(r.status,'pending');
 assert.equal((await sw('request',{order_id:V.o,service_id:s2,reason:'الدكتور عمل حشو عادي مش عصب',token:'t1'})).replayed,true,'same token replays');
 await assert.rejects(()=>sw('request',{order_id:V.o,service_id:s2,reason:'مرة تانية للخدمة نفسها'}),/طلب تاني|تبديل لسه/);
 assert.equal((await one('select ops_status from clinic_reception.requests where id=$1',[r.id])).ops_status,'pending','held for ops');
 await as(A.fin);await assert.rejects(()=>review(r.id,true),/مستني «اعتماد التشغيل»/);
 await as(A.sh);await ops('decide',{id:r.id,approve:true,note:'فعلاً حشو عادي'});await assert.rejects(()=>review(r.id,true),/المراجعة المالية لحد تاني|للمدير المالي/);
 await as(A.rec);await assert.rejects(()=>review(r.id,true),/للمدير المالي|مراجعًا آخر/);
 await as(A.fin);const ap=await review(r.id,true,'موافق');assert.equal(ap.status,'approved');
 const vr=await one('select * from clinic_reception.requests where id=$1',[ap.void_request]);
 assert.equal(vr.kind,'service_void');assert.equal(vr.created_by,A.rec,'filed in the requester name');assert.equal(vr.status,'approved','approved through the existing chain');assert.equal(vr.payload.from_swap,r.id);
 assert.equal((await one('select status from clinic_reception.orders where id=$1',[V.o])).status,'cancelled','old service cancelled');
 assert.equal((await one('select status from clinic_reception.service_swaps where request_id=$1',[r.id])).status,'voided');
 // Finance 4: an approved-but-not-executed swap shows on the reviewers' inbox (read-only, no amount); not to a plain reception user
 const inbox=async()=>(await one('select public.clinic_review_inbox() r')).r;
 {const I=await inbox();assert.equal(I.swaps_open.length,1);assert.equal(I.swaps_open[0].status,'voided');assert.equal(I.swaps_open[0].new_service,'حشو عادي');
  assert.equal('amount' in I.swaps_open[0],false,'no amount on the open-swap list');assert.deepEqual(I.requests,[],'requests untouched');assert.equal(I.visible,true);}
 await as(A.sh);assert.equal((await inbox()).swaps_open.length,1,'reception manager sees it');await as(A.rec);assert.equal((await inbox()).swaps_open.length,0,'plain reception does not');
 // Finance 4: no «pending money» total counts the swap — every report / balance that sums clinic_reception.requests.amount filters by an explicit kind list without service_swap
 {const fs2=require('fs'),path=require('path'),latest={};for(const f of fs2.readdirSync('supabase/migrations').filter(x=>x.endsWith('.sql')).sort()){const t=fs2.readFileSync(path.join('supabase/migrations',f),'utf8');
   for(const m of t.matchAll(/create (?:or replace )?function\s+([\w.]+)\s*\(([\s\S]*?)\$(\w*)\$([\s\S]*?)\$\3\$/gi))latest[m[1].toLowerCase()]=m[4];}
  let n=0;for(const [fn,b] of Object.entries(latest)){for(const m of b.matchAll(/sum\s*\(\s*(\w+)\.amount(?:(?!\bfrom\b)[^;])*?\bfrom\s+clinic_reception\.requests\s+(?:as\s+)?\1\b([^;]*)/gi)){n++;const tail=m[2].slice(0,800);
    assert.match(tail,new RegExp(m[1]+'\\.kind\\s*(=|in)'),fn+' sums requests.amount without a kind filter');assert.doesNotMatch(tail,/service_swap/,fn+' sums service_swap');}}
  assert.ok(n>=5,'found the request-amount sums ('+n+')');}
 // reopen + execute the new service
 await as(A.rec);let L=await sw('list');assert.equal(L[0].status,'voided');assert.equal(L[0].new_service,'حشو عادي');
 const ro=await sw('reopen',{id:r.id});assert.equal(ro.visit_id,V.v);
 await as(A.fin);assert.equal((await inbox()).swaps_open[0].status,'reopened','reopened still listed');await as(A.rec);
 assert.equal((await one('select status from clinic_reception.visits where id=$1',[V.v])).status,'open');assert.equal((await one('select status from clinic_reception.appointments where id=$1',[V.ap])).status,'arrived');
 const no=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,snapshot) values('${WS}',$1,$2,'ordered','{}') returning id`,[V.v,s2])).id;
 await q("update clinic_reception.orders set status='completed' where id=$1",[no]);
 const done=await one('select status,new_order_id from clinic_reception.service_swaps where request_id=$1',[r.id]);assert.equal(done.status,'done');assert.equal(done.new_order_id,no);
 await as(A.fin);assert.equal((await inbox()).swaps_open.length,0,'done swap leaves the inbox');await as(A.rec);
 await assert.rejects(()=>sw('reopen',{id:r.id}),/خلص/);
 // reject path
 const W=await visit();const r2=await sw('request',{order_id:W.o,service_id:s2,reason:'غلط في الاختيار'});await as(A.sh);await ops('decide',{id:r2.id,approve:true,note:'تمام كده'});
 await as(A.fin);assert.equal((await review(r2.id,false,'الخدمة صح')).status,'rejected');assert.equal((await one('select status from clinic_reception.orders where id=$1',[W.o])).status,'completed','nothing cancelled');
 // rollback refused once used; exact on a clean base
 await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');
 const before=(await one("select pg_get_functiondef('clinic_reception.money_request_kind(text)'::regprocedure) d")).d;
 await q('delete from clinic_reception.service_swaps');await q("update clinic_reception.requests set kind='refund' where kind='service_swap'");
 await db.exec(RB);
 assert.equal((await one("select to_regclass('clinic_reception.service_swaps') t")).t,null);
 assert.doesNotMatch((await one("select pg_get_functiondef('clinic_reception.money_request_kind(text)'::regprocedure) d")).d,/service_swap/,'money kind restored');
 assert.doesNotMatch((await one("select pg_get_constraintdef(oid) d from pg_constraint where conname='requests_kind_check'")).d,/service_swap/,'kind check restored');
 assert.doesNotMatch((await one("select pg_get_functiondef('clinic_reception.ops_needed(text,jsonb)'::regprocedure) d")).d,/service_swap/,'ops kinds restored');
 assert.equal((await one("select to_regprocedure('clinic_reception.review_operation_before_ops(uuid,jsonb,uuid)') r")).r!==null,true,'the ops wrapper is back on top');
 assert.equal((await one("select to_regprocedure('clinic_reception.review_inbox_before_swap()') r")).r,null,'inbox wrapper removed');assert.equal((await one('select public.clinic_review_inbox() r')).r.swaps_open,undefined,'inbox restored');
 void before;
 console.log('PASS «تبديل الخدمة» (option A): request guards (reason / same / package / pending), held for ops then finance (ops ≠ finance, requester ≠ finance), approve = ONE service_void in the requester name through the existing chain + old order cancelled, reopen the visit, executing the new service marks it done, reject cancels nothing, open swaps listed on the reviewers inbox until executed, no request-amount sum counts a swap, rollback refused once used');
})().catch(e=>{console.error(e);process.exit(1);});
