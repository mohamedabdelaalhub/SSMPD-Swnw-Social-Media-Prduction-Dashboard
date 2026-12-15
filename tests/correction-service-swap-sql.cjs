// ci:fast
// 20261215560000 «تبديل الخدمة» from the accountant's «بلاغات الغلطات» — PGlite with the qty_change test stubs (live shapes) + a stand-in of
// clinic_reception.correction_impact, then the REAL 20261214130000 «اعتماد التشغيل» + 20261214140000 «تبديل الخدمة» + 20261215540000 +
// 20261215550000 + this file. The swap filed is the #1441 request itself, so the whole existing chain applies.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const OPS=fs.readFileSync('supabase/migrations/20261214130000_ops_approval_step.sql','utf8'),SWAP=fs.readFileSync('supabase/migrations/20261214140000_service_swap.sql','utf8');
const MIG_LA=fs.readFileSync('supabase/migrations/20261215540000_correction_late_add.sql','utf8'),MIG_QTY=fs.readFileSync('supabase/migrations/20261215550000_correction_qty_change.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261215560000_correction_service_swap.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215560000_correction_service_swap.rollback.sql','utf8');
{const L=fs.readFileSync('tests/correction-service-swap-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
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
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,status text,starts_at timestamptz default now());
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,status text,closed_at timestamptz,close_note text);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,price numeric,active boolean default true,department text default 'd',placeholder boolean default false);
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,department text default 'd',active boolean default true);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,snapshot jsonb,entitlement_id uuid,quantity numeric(14,3) default 1,created_at timestamptz default now());
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,order_id uuid,patient_id uuid,kind text default 'service',amount numeric,payer_amount numeric default 0,package_id uuid,created_at timestamptz default now());
  create table clinic_reception.claims(id uuid primary key default gen_random_uuid(),invoice_id uuid);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric,payload jsonb,reason text,evidence text,
    status text default 'pending',created_by uuid,created_at timestamptz default now(),reviewed_by uuid,review_note text,
    constraint requests_kind_check check(kind in ('service_void','refund','credit_note','visit_edit')));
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
 await db.exec(`create function clinic_reception.today() returns date language sql stable as $$select current_date$$;
  create function clinic_finance.is_owner_override() returns boolean language sql stable as $$select public.has_role('super_admin')$$;
  create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,kind text,description text,
    reported_by uuid,status text default 'open',correction_kind text constraint error_reports_correction_kind_check check (correction_kind in ('service_void','credit_note','receipt_amount_fix','method_fix','source_fix')),
    correction_id uuid,settle text,reason text,impact jsonb,needs_owner boolean default false,handled_by uuid,handled_at timestamptz,history jsonb default '[]',
    decided_by uuid,decided_at timestamptz,decision_note text);
  create function public.clinic_finance_corrections(p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql as $f$
   declare e clinic_reception.error_reports%rowtype; i clinic_reception.invoices%rowtype; v numeric; rid uuid; begin
    if p_action='context' then return jsonb_build_object('invoices','[]'::jsonb,'base',true); end if;
    if p_action='decide' then return clinic_reception.review_operation((select workspace_id from clinic_reception.error_reports where id=(p_payload->>'id')::uuid),
       jsonb_build_object('id',(select correction_id from clinic_reception.error_reports where id=(p_payload->>'id')::uuid),'approve',p_payload->>'approve','note',p_payload->>'note'),public.my_admin_id()); end if;
    if p_payload->>'correction'='credit_note' and p_action in ('impact','prepare') then
      select * into i from clinic_reception.invoices where id=(p_payload->>'subject_id')::uuid; v:=(p_payload->>'amount')::numeric;
      if v<=0 or v>i.amount-i.payer_amount then raise exception 'التخفيض لازم يكون أكبر من صفر ومش أكبر من % ج', i.amount-i.payer_amount; end if;
      if p_action='impact' then return jsonb_build_object('kind','credit_note','credit',v,'lines',jsonb_build_array(jsonb_build_object('key','invoice','before',i.amount,'after',i.amount-v))); end if;
      select * into e from clinic_reception.error_reports where id=(p_payload->>'id')::uuid;
      insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,created_by) values(e.workspace_id,'credit_note',i.id,v,jsonb_build_object('report_id',e.id),p_payload->>'reason',public.my_admin_id()) returning id into rid;
      update clinic_reception.error_reports set status='sent',correction_kind='credit_note',correction_id=rid,reason=p_payload->>'reason' where id=e.id;
      return jsonb_build_object('id',e.id,'status','sent','correction_id',rid);
    end if;
    return jsonb_build_object('base',true,'action',p_action);end$f$;`);

 await db.exec(SWAP);
 await db.exec(MIG_LA);await db.exec(MIG_QTY);
 await db.exec(`alter table clinic_reception.invoices add column visit_id uuid, add column description text; alter table clinic_reception.orders add column provider_id uuid;`);

 await db.exec(`create function clinic_reception.correction_impact(p_workspace uuid,p_kind text,p_subject uuid,p jsonb) returns jsonb language sql stable as $$
   select jsonb_build_object('kind',p_kind,'credit',(select amount from clinic_reception.invoices where id=p_subject),'lines',jsonb_build_array(
     jsonb_build_object('key','invoice','label','فاتورة المريض','before',(select amount from clinic_reception.invoices where id=p_subject),'after',0),
     jsonb_build_object('key','credit','label','رصيد المريض','change',(select amount from clinic_reception.invoices where id=p_subject))))$$;`);
 const defs=async()=>({c:(await one("select pg_get_functiondef('public.clinic_finance_corrections(text,jsonb,uuid)'::regprocedure) d")).d,
   k:(await one("select pg_get_constraintdef(oid) d from pg_constraint where conname='error_reports_correction_kind_check'")).d});
 const before=await defs();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const pt=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجربة','F-1') returning id")).id;
 const s1=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','حشو عصب',1000) returning id`)).id;
 const s2=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','حشو عادي',400) returning id`)).id;
 const pr=(await one(`insert into clinic_reception.providers(workspace_id,name) values('${WS}','د. تجربة') returning id`)).id;
 const visit=async(o)=>{o=o||{};const ap=(await one(`insert into clinic_reception.appointments(workspace_id,status,starts_at) values('${WS}','completed',now()-($1||' days')::interval) returning id`,[o.days||1])).id;
  const v=(await one(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,closed_at) values('${WS}',$1,$2,$3,now()) returning id`,[ap,pt,o.status||'completed'])).id;
  const od=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,status,snapshot,entitlement_id) values('${WS}',$1,$2,$3,'completed','{"name":"حشو عصب"}',$4) returning id`,[v,s1,pr,o.ent||null])).id;
  const inv=(await one(`insert into clinic_reception.invoices(workspace_id,order_id,patient_id,visit_id,description,amount) values('${WS}',$1,$2,$3,'حشو عصب',1000) returning id`,[od,pt,v])).id;
  const rep=(await one(`insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by) values('${WS}',$1,$2,'service','اتسجل حشو عصب والدكتور عمل عادي',$3) returning id`,[ap,v,A.rec])).id;
  return {ap,v,od,inv,rep};};
 const corr=(a,p,t)=>one('select public.clinic_finance_corrections($1,$2::jsonb,$3) r',[a,JSON.stringify(p||{}),t||null]).then(x=>x.r);
 const V=await visit();
 await as(A.fin);
 // impact: swap line + the old line's service_void impact + new list price + how; credit 0 (no «رصيد / يترجع» choice)
 const im=await corr('impact',{id:V.rep,correction:'service_swap',subject_id:V.inv,service_id:s2});
 assert.equal(Number(im.credit),0);assert.deepEqual(im.lines.map(l=>l.key),['swap','invoice','credit','new','how']);assert.match(im.lines[4].note,/أرخص.*أغلى/,'both directions explained');assert.match(im.lines[0].note,/حشو عصب ← حشو عادي/);assert.equal(Number(im.lines[3].change),400);
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'service_swap',subject_id:V.inv,service_id:s1}),/نفس الخدمة/);
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'service_swap',subject_id:V.inv}),/اختار الخدمة الصح/);
 {const O=await visit({status:'open'});await assert.rejects(()=>corr('impact',{id:O.rep,correction:'service_swap',subject_id:O.inv,service_id:s2}),/لسه مفتوحة/);}
 // rights / reason
 {await as(A.rec);await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'service_swap',subject_id:V.inv,service_id:s2,reason:'الدكتور عمل حشو عادي'}),/صلاحية إضافة/);await as(A.fin);}
 await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'service_swap',subject_id:V.inv,service_id:s2,reason:'x'}),/سبب/);
 // a package line → the #1441 guard
 {const P=await visit({ent:'00000000-0000-0000-0000-00000000aaaa'});await assert.rejects(()=>corr('prepare',{id:P.rep,correction:'service_swap',subject_id:P.inv,service_id:s2,reason:'الدكتور عمل حشو عادي'}),/باكج/);}
 // prepare files ONE #1441 swap request (held for ops when the workspace has approvers)
 await as(A.su);await q(`insert into clinic_reception.ops_approvers(workspace_id,admin_id) values('${WS}','${A.sh}')`).catch(async()=>{await one('select public.clinic_reception_ops_approval($1,$2,$3::jsonb) r',[WS,'grant',JSON.stringify({admin_id:A.sh})]);});
 await as(A.fin);
 const pp=await corr('prepare',{id:V.rep,correction:'service_swap',subject_id:V.inv,service_id:s2,provider_id:pr,reason:'الدكتور عمل حشو عادي'},'7aaaaaaa-0000-4000-8000-000000000001');
 assert.equal(pp.status,'sent');assert.equal(pp.ops_pending,true);
 const rq=await one('select * from clinic_reception.requests where id=$1',[pp.correction_id]);
 assert.equal(rq.kind,'service_swap');assert.equal(rq.status,'pending');assert.equal(rq.payload.report_id,V.rep);assert.equal(rq.payload.new_service_id,s2);assert.match(rq.reason,/^من بلاغ الغلطات: /);
 assert.equal((await one('select status from clinic_reception.service_swaps where request_id=$1',[pp.correction_id])).status,'pending');
 {const er=await one('select * from clinic_reception.error_reports where id=$1',[V.rep]);assert.deepEqual(er.impact.lines.map(l=>l.key),im.lines.map(l=>l.key),'the report keeps the same lines as the preview');assert.equal(er.needs_owner,false);assert.equal(er.status,'sent');assert.equal(er.correction_kind,'service_swap');assert.equal(er.correction_id,pp.correction_id);}
 await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'service_swap',subject_id:V.inv,service_id:s2,reason:'مرة تانية'}),/اتبعت أو اتقفل/);
 // the reception sees the accountant-filed swap in «طلباتي» (workspace-wide, not created_by = me)
 {await as(A.rec);const L=(await one('select public.clinic_reception_service_swap($1,$2,$3::jsonb) r',[WS,'list','{}'])).r;assert.ok(L.some(x=>x.id===pp.correction_id),'listed for a plain reception user');await as(A.fin);}
 // > 30 days (Cairo date) → the owner
 {const O=await visit({days:40});const po=await corr('prepare',{id:O.rep,correction:'service_swap',subject_id:O.inv,service_id:s2,reason:'الدكتور عمل حشو عادي'});assert.equal(po.needs_owner,true);
  await q("update clinic_reception.requests set status='cancelled' where id=$1",[po.correction_id]);await q("update clinic_reception.service_swaps set status='cancelled' where request_id=$1",[po.correction_id]).catch(()=>{});}
 // the chain: ops first, then a financial reviewer ≠ the accountant who filed it → the old line voided in the swap
 await q("insert into public.admins values('00000000-0000-0000-0000-0000000000f2','مالي 2','financial_manager',true)");await as('00000000-0000-0000-0000-0000000000f2');
 await assert.rejects(()=>corr('decide',{id:V.rep,approve:'true',note:'تمام'}),/اعتماد التشغيل/);
 await as(A.sh);await one('select public.clinic_reception_ops_approval($1,$2,$3::jsonb) r',[WS,'decide',JSON.stringify({id:pp.correction_id,approve:true,note:'فعلاً عادي'})]);
 await as(A.fin);await assert.rejects(()=>corr('decide',{id:V.rep,approve:'true',note:'تمام'}),/مراجعًا آخر|للمدير المالي|لحد تاني/,'the accountant who filed it cannot approve');
 await as('00000000-0000-0000-0000-0000000000f2');const d=await corr('decide',{id:V.rep,approve:'true',note:'تمام'});assert.equal(d.status,'approved');
 assert.equal((await one('select status from clinic_reception.service_swaps where request_id=$1',[pp.correction_id])).status,'voided');
 assert.equal((await one('select status from clinic_reception.orders where id=$1',[V.od])).status,'cancelled','old line cancelled through the existing service_void');
 // other corrections still pass through; the qty / late_add wrappers still answer
 assert.equal((await corr('impact',{id:V.rep,correction:'method_fix'})).base,true);
 assert.ok(Array.isArray((await corr('context',{id:V.rep})).qty_lines));
 // rollback refused once used; exact otherwise
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');
 await q("update clinic_reception.error_reports set correction_kind=null where correction_kind='service_swap'");
 await db.exec(RB);const after=await defs();assert.equal(after.c,before.c,'corrections restored');assert.equal(after.k,before.k,'check restored');
 console.log('PASS correction service_swap: impact = swap + old service_void lines + new list price (no money-back choice); same / missing / open visit / package / rights / reason refused; prepare files ONE #1441 swap (ops pending, report sent, report_id); ops then a different FM → old line voided; pass-through kept; rollback refused once used, exact otherwise');
})().catch(e=>{console.error(e);process.exit(1);});
