// ci:fast
// 20261215550000 «تعديل عدد الجلسات» (qty_change) — PGlite with the late_add test stubs (live shapes) + a base corrections stand-in whose
// credit_note impact / prepare do what the real one does for this purpose (the real chain is proven by the live dry-run), then the REAL
// 20261214130000 + 20261214140000 + 20261215540000 + this file. Fewer sessions → credit_note; more → late_add of the difference.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const OPS=fs.readFileSync('supabase/migrations/20261214130000_ops_approval_step.sql','utf8'),SWAP=fs.readFileSync('supabase/migrations/20261214140000_service_swap.sql','utf8');
const MIG_LA=fs.readFileSync('supabase/migrations/20261215540000_correction_late_add.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261215550000_correction_qty_change.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215550000_correction_qty_change.rollback.sql','utf8');
{const L=fs.readFileSync('tests/correction-qty-change-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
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
 await db.exec(MIG_LA);
 await db.exec(`alter table clinic_reception.invoices add column visit_id uuid, add column description text; alter table clinic_reception.orders add column provider_id uuid;`);
 const defs=async()=>({c:(await one("select pg_get_functiondef('public.clinic_finance_corrections(text,jsonb,uuid)'::regprocedure) d")).d});
 const before=await defs();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const pt=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجربة','F-1') returning id")).id;
 const s1=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','جلسة علاج طبيعي',200) returning id`)).id;
 const pr=(await one(`insert into clinic_reception.providers(workspace_id,name) values('${WS}','د. تجربة') returning id`)).id;
 const visit=async(qty,amount,ent)=>{const ap=(await one(`insert into clinic_reception.appointments(workspace_id,status,starts_at) values('${WS}','completed',now()-interval '1 day') returning id`)).id;
  const v=(await one(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,closed_at) values('${WS}',$1,$2,'completed',now()) returning id`,[ap,pt])).id;
  const o=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,status,snapshot,quantity,entitlement_id) values('${WS}',$1,$2,$3,'completed','{}',$4,$5) returning id`,[v,s1,pr,qty,ent||null])).id;
  const inv=(await one(`insert into clinic_reception.invoices(workspace_id,order_id,patient_id,visit_id,description,amount) values('${WS}',$1,$2,$3,'جلسة علاج طبيعي',$4) returning id`,[o,pt,v,amount])).id;
  const rep=(await one(`insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by) values('${WS}',$1,$2,'service','عدد الجلسات غلط',$3) returning id`,[ap,v,A.rec])).id;
  return {ap,v,o,inv,rep};};
 const corr=(a,p)=>one('select public.clinic_finance_corrections($1,$2::jsonb,$3) r',[a,JSON.stringify(p||{}),null]).then(x=>x.r);
 await as(A.fin);
 // fewer sessions: 3 sessions billed 600 → 2 = credit_note of 200
 const V=await visit(3,600);
 const ctx=await corr('context',{id:V.rep});assert.equal(ctx.qty_lines.length,1);assert.equal(Number(ctx.qty_lines[0].quantity),3);assert.equal(Number(ctx.qty_lines[0].unit),200);assert.equal(ctx.late_add_catalog.services.length,1,'late_add context kept');
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'qty_change',subject_id:V.inv,qty_to:'3'}),/زي المسجّل/);
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'qty_change',subject_id:V.inv,qty_to:'0'}),/إلغاء الخدمة/);
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'qty_change',subject_id:V.inv,qty_to:'1.5'}),/اكتب العدد/);
 let im=await corr('impact',{id:V.rep,correction:'qty_change',subject_id:V.inv,qty_to:'2'});
 assert.equal(im.via,'credit_note');assert.equal(Number(im.credit),200);assert.equal(im.lines[0].key,'qty');assert.match(im.lines[0].note,/3 ← 2/);assert.equal(im.lines[1].key,'invoice');
 const p1=await corr('prepare',{id:V.rep,correction:'qty_change',subject_id:V.inv,qty_to:'2',reason:'المريض عمل جلستين بس'});
 const r1=await one('select * from clinic_reception.requests where id=$1',[p1.correction_id]);
 assert.equal(r1.kind,'credit_note');assert.equal(Number(r1.amount),200);assert.deepEqual(r1.payload.qty_change,{invoice:V.inv,from:3,to:2});assert.match(r1.reason,/^عدد الجلسات 3 ← 2: المريض عمل جلستين بس/);
 assert.equal((await one('select correction_kind from clinic_reception.error_reports where id=$1',[V.rep])).correction_kind,'credit_note');
 assert.equal(Number((await one('select clinic_reception.qty_effective($1) n',[V.inv])).n),2,'the corrected count counts while pending');
 assert.equal((await one('select count(*)::int n from clinic_reception.audit where action=$1',['correction_qty_change'])).n,1);
 // a second filing on the same line while the first is pending is refused (no double credit)
 await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'qty_change',subject_id:V.inv,qty_to:'1',reason:'مرة تانية'}),/لسه ما خلصش/);
 // rejected → back to 3
 await q("update clinic_reception.requests set status='rejected' where id=$1",[p1.correction_id]);assert.equal(Number((await one('select clinic_reception.qty_effective($1) n',[V.inv])).n),3);
 // more sessions: 2 → 4 = late_add of 2, same service + doctor, «again»
 const M=await visit(2,400);
 im=await corr('impact',{id:M.rep,correction:'qty_change',subject_id:M.inv,qty_to:'4'});assert.equal(im.via,'late_add');assert.equal(Number(im.credit),0);assert.match(im.lines[1].label,/× 2/);
 const p2=await corr('prepare',{id:M.rep,correction:'qty_change',subject_id:M.inv,qty_to:'4',reason:'اتعملت 4 جلسات'});
 const la=await one('select * from clinic_reception.late_adds where request_id=$1',[p2.correction_id]);assert.equal(la.qty,2);assert.equal(la.service_id,s1);assert.equal(la.provider_id,pr);
 const r2=await one('select * from clinic_reception.requests where id=$1',[p2.correction_id]);assert.equal(r2.kind,'late_add');assert.equal(r2.payload.again,true);assert.deepEqual(r2.payload.qty_change,{invoice:M.inv,from:2,to:4});
 assert.equal(Number((await one('select clinic_reception.qty_effective($1) n',[M.inv])).n),2,'more sessions are new orders, the line stays');
 // rounding once: 100 for 3 sessions, 3 → 1 = 66.67
 {const R=await visit(3,100);const x=await corr('impact',{id:R.rep,correction:'qty_change',subject_id:R.inv,qty_to:'1'});assert.equal(Number(x.credit),66.67);
  assert.ok(x.lines.some(l=>l.key==='stock'),'supplies note on fewer');}
 // an earlier approved price credit: 600 for 3, 150 credited → remaining 450 → 3 → 2 = 150
 {const R=await visit(3,600);await q(`insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,status) values('${WS}','credit_note',$1,150,'{}','approved')`,[R.inv]);
  assert.equal(Number((await corr('impact',{id:R.rep,correction:'qty_change',subject_id:R.inv,qty_to:'2'})).credit),150);
  assert.equal(Number((await corr('context',{id:R.rep})).qty_lines[0].unit),150,'unit shown = remaining / count');}
 // insurer line refused + not offered; fractional count refused
 {const R=await visit(3,600);await q('update clinic_reception.invoices set payer_amount=300 where id=$1',[R.inv]);
  await assert.rejects(()=>corr('impact',{id:R.rep,correction:'qty_change',subject_id:R.inv,qty_to:'2'}),/عليها شركة/);assert.equal((await corr('context',{id:R.rep})).qty_lines.length,0);}
 {const R=await visit(2.5,500);await assert.rejects(()=>corr('impact',{id:R.rep,correction:'qty_change',subject_id:R.inv,qty_to:'2'}),/مش رقم صحيح/);}
 // package session refused; not executed refused; another visit's invoice refused
 const P=await visit(3,0,'00000000-0000-0000-0000-00000000aaaa');
 await assert.rejects(()=>corr('impact',{id:P.rep,correction:'qty_change',subject_id:P.inv,qty_to:'2'}),/جلسة باقة/);
 assert.equal((await corr('context',{id:P.rep})).qty_lines.length,0,'package lines not offered');
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'qty_change',subject_id:M.inv,qty_to:'1'}),/اختار الخدمة من الزيارة/);
 // the plain reception cannot prepare
 {const R=await visit(3,600);await as(A.rec);await assert.rejects(()=>corr('prepare',{id:R.rep,correction:'qty_change',subject_id:R.inv,qty_to:'2',reason:'المريض عمل جلستين'}),/صلاحية إضافة/);}
 // other corrections pass through unchanged
 await as(A.fin);assert.equal((await corr('impact',{id:V.rep,correction:'method_fix'})).base,true);
 // rollback exact (allowed after use)
 await db.exec('reset role');await db.exec(RB);assert.equal((await defs()).c,before.c,'restored');assert.equal((await one("select to_regprocedure('clinic_reception.qty_effective(uuid)') r")).r,null);assert.equal((await one("select to_regprocedure('clinic_reception.qty_remaining(uuid)') r")).r,null);
 console.log('PASS qty_change: context lines (effective count, unit); fewer = credit_note of unit × diff with the marker + reason prefix (pending counts, rejected does not); more = late_add of the diff (same service / doctor, again); same / 0 / fraction / package / other visit / insurer / fractional count / stacking refused; rounded once on what remains; supplies note; reception cannot; other kinds pass through; rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
