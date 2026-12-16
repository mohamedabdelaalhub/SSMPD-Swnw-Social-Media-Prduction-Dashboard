// ci:fast
// 20261215540000 «خدمة اتاخدت ونُسيت» (late_add) in the accountant's corrections window — PGlite with the stubs of the swap test (same live
// shapes), the real 20261214130000 «اعتماد التشغيل», the real 20261214140000 «تبديل الخدمة», a stand-in of the corrections base, then this file.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const OPS=fs.readFileSync('supabase/migrations/20261214130000_ops_approval_step.sql','utf8'),SWAP=fs.readFileSync('supabase/migrations/20261214140000_service_swap.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261215540000_correction_late_add.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215540000_correction_late_add.rollback.sql','utf8');
{const L=fs.readFileSync('tests/correction-late-add-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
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
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,snapshot jsonb,entitlement_id uuid,quantity numeric default 1,created_at timestamptz default now());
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
 await db.exec(`create function clinic_reception.today() returns date language sql stable as $$select current_date$$;
  create function clinic_finance.is_owner_override() returns boolean language sql stable as $$select public.has_role('super_admin')$$;
  create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,kind text,description text,
    reported_by uuid,status text default 'open',correction_kind text constraint error_reports_correction_kind_check check (correction_kind in ('service_void','credit_note','receipt_amount_fix','method_fix','source_fix')),
    correction_id uuid,settle text,reason text,impact jsonb,needs_owner boolean default false,handled_by uuid,handled_at timestamptz,history jsonb default '[]',
    decided_by uuid,decided_at timestamptz,decision_note text);
  create function public.clinic_finance_corrections(p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql as $f$begin
    if p_action='context' then return jsonb_build_object('invoices','[]'::jsonb,'base',true); end if;
    if p_action='decide' then return clinic_reception.review_operation((select workspace_id from clinic_reception.error_reports where id=(p_payload->>'id')::uuid),
       jsonb_build_object('id',(select correction_id from clinic_reception.error_reports where id=(p_payload->>'id')::uuid),'approve',p_payload->>'approve','note',p_payload->>'note'),public.my_admin_id()); end if;
    return jsonb_build_object('base',true,'action',p_action);end$f$;`);

 await db.exec(SWAP);
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const pt=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجربة','F-1') returning id")).id;
 const s1=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','كشف',300) returning id`)).id,s2=(await one(`insert into clinic_reception.services(workspace_id,name,price) values('${WS}','تركيب محلول',150) returning id`)).id;
 const s3=(await one(`insert into clinic_reception.services(workspace_id,name,price,active) values('${WS}','قديمة',99,false) returning id`)).id;
 const pr=(await one(`insert into clinic_reception.providers(workspace_id,name) values('${WS}','د. تجربة') returning id`)).id;
 const visit=async(daysAgo=1,status='completed')=>{const ap=(await one(`insert into clinic_reception.appointments(workspace_id,status,starts_at) values('${WS}','completed',now()-($1||' days')::interval) returning id`,[daysAgo])).id;
  const v=(await one(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,closed_at) values('${WS}',$1,$2,$3,now()-interval '1 day') returning id`,[ap,pt,status])).id;
  await q(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,snapshot) values('${WS}',$1,$2,'completed','{"name":"كشف"}')`,[v,s1]);
  const rep=(await one(`insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by) values('${WS}',$1,$2,'service','المريض عمل محلول واتنسى',$3) returning id`,[ap,v,A.rec])).id;
  return {ap,v,rep};};
 const corr=(a,p,tok)=>one('select public.clinic_finance_corrections($1,$2::jsonb,$3) r',[a,JSON.stringify(p||{}),tok||null]).then(x=>x.r);
 const la=(a,p)=>one('select public.clinic_reception_late_add($1,$2,$3::jsonb) r',[WS,a,JSON.stringify(p||{})]).then(x=>x.r);
 const defs=async()=>{const o={};for(const s of ['clinic_reception.money_request_kind(text)','clinic_reception.review_operation(uuid,jsonb,uuid)','public.clinic_review_inbox()','public.clinic_finance_corrections(text,jsonb,uuid)'])o[s]=(await one('select pg_get_functiondef($1::regprocedure) d',[s])).d;
  o.k=(await one("select pg_get_constraintdef(oid) d from pg_constraint where conname='requests_kind_check'")).d;o.e=(await one("select pg_get_constraintdef(oid) d from pg_constraint where conname='error_reports_correction_kind_check'")).d;return o;};
 const before=await defs();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 for(const k of ['late_add','service_swap','visit_edit','refund'])assert.equal((await one('select clinic_reception.money_request_kind($1) r',[k])).r,true,k);
 const V=await visit();
 // context carries the catalog
 await as(A.fin);const ctx=await corr('context',{id:V.rep});assert.equal(ctx.base,true);assert.deepEqual(ctx.late_add_catalog.services.map(s=>s.name).sort(),['تركيب محلول','كشف'],'active services only');
 assert.equal(ctx.late_add_catalog.providers.length,1);assert.equal(ctx.late_add_visit_open,false);assert.deepEqual(ctx.late_add_on_visit,[s1]);
 // other kinds still go to the previous function
 assert.equal((await corr('impact',{id:V.rep,correction:'credit_note'})).base,true);
 // impact
 const imp=await corr('impact',{id:V.rep,correction:'late_add',subject_id:s2,qty:2});assert.equal(imp.total,300);assert.equal(imp.credit,0);assert.match(imp.lines[0].label,/تركيب محلول × 2/);
 await assert.rejects(()=>corr('impact',{id:V.rep,correction:'late_add',subject_id:s3}),/اختار الخدمة/);
 // prepare guards
 await as(A.rec);await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'late_add',subject_id:s2,provider_id:pr,reason:'اتنسى المحلول'}),/صلاحية إضافة/);
 await as(A.fin);await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'late_add',subject_id:s2,provider_id:pr,reason:'x'}),/سبب/);
 await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'late_add',subject_id:s2,reason:'اتنسى المحلول'}),/الطبيب/);
 await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'late_add',subject_id:s1,provider_id:pr,reason:'الكشف اتعمل مرتين'}),/اتعملت مرة تانية/,'duplicate needs the tick');
 const pp=await corr('prepare',{id:V.rep,correction:'late_add',subject_id:s2,provider_id:pr,qty:1,reason:'اتنسى المحلول'},'5aaaaaaa-0000-4000-8000-000000000001');
 assert.equal(pp.status,'sent');const rid=pp.correction_id;
 const rq=await one('select * from clinic_reception.requests where id=$1',[rid]);assert.equal(rq.kind,'late_add');assert.equal(Number(rq.amount),150);assert.equal(rq.subject_id,V.v);assert.equal(rq.created_by,A.fin);
 assert.equal((await one('select status,correction_kind from clinic_reception.error_reports where id=$1',[V.rep])).correction_kind,'late_add');
 await assert.rejects(()=>corr('prepare',{id:V.rep,correction:'late_add',subject_id:s2,provider_id:pr,reason:'اتنسى المحلول'}),/اتبعت أو اتقفل/);
 // a second late add of the same service on the visit (other path) refused while pending
 await assert.rejects(()=>la('request',{visit_id:V.v,service_id:s2,provider_id:pr,reason:'مرة تانية نفس الخدمة'}),/لسه ما خلصش/);
 // package visit / training space refused (Finance 5 review)
 {const P=await visit();await q('update clinic_reception.orders set entitlement_id=gen_random_uuid() where visit_id=$1',[P.v]);
  await assert.rejects(()=>la('request',{visit_id:P.v,service_id:s2,provider_id:pr,reason:'زيارة باقة'}),/زيارة باقة/);
  const T=await visit();await q(`update clinic_reception.workspaces set mode='training' where id='${WS}'`);
  await assert.rejects(()=>la('request',{visit_id:T.v,service_id:s2,provider_id:pr,reason:'مساحة التجربة'}),/مساحة التجربة/);
  await q(`update clinic_reception.workspaces set mode='live' where id='${WS}'`);}
 // open visit refused
 const O=await visit(1,'open');await assert.rejects(()=>la('request',{visit_id:O.v,service_id:s2,provider_id:pr,reason:'زيارة مفتوحة'}),/لسه مفتوحة/);
 // decision: maker ≠ checker, reviewer only, note
 await assert.rejects(()=>corr('decide',{id:V.rep,approve:'true',note:'موافق'}),/مراجعًا آخر/,'the maker cannot approve');
 await as(A.rec);await assert.rejects(()=>corr('decide',{id:V.rep,approve:'true',note:'موافق'}),/للمدير المالي/);
 // FM #2 approves (another financial manager)
 await q("insert into public.admins values('00000000-0000-0000-0000-0000000000f2','مالي 2','financial_manager',true)");await as('00000000-0000-0000-0000-0000000000f2');
 const dec=await corr('decide',{id:V.rep,approve:'true',note:'تمام'});assert.equal(dec.status,'approved');
 assert.equal((await one('select status from clinic_reception.late_adds where request_id=$1',[rid])).status,'approved');
 assert.equal((await one('select count(*)::int n from clinic_reception.orders where visit_id=$1',[V.v])).n,1,'approval posts / adds nothing');
 // inbox: open until executed; plain reception does not see it
 const inbox=async()=>(await one('select public.clinic_review_inbox() r')).r;
 {const I=await inbox();assert.equal(I.late_adds_open.length,1);assert.equal(I.late_adds_open[0].service,'تركيب محلول');}
 await as(A.rec);assert.equal((await inbox()).late_adds_open.length,0,'plain reception does not');
 // Finance: no «pending money» total counts a late_add — every sum of clinic_reception.requests.amount (latest definition, this file included) filters by an explicit kind list without late_add
 {const path=require('path'),latest={};for(const f of fs.readdirSync('supabase/migrations').filter(x=>x.endsWith('.sql')).sort()){const t=fs.readFileSync(path.join('supabase/migrations',f),'utf8');
   for(const m of t.matchAll(/create (?:or replace )?function\s+([\w.]+)\s*\(([\s\S]*?)\$(\w*)\$([\s\S]*?)\$\3\$/gi))latest[m[1].toLowerCase()]=m[4];}
  let n=0;for(const [fn,b] of Object.entries(latest)){for(const m of b.matchAll(/sum\s*\(\s*(\w+)\.amount(?:(?!\bfrom\b)[^;])*?\bfrom\s+clinic_reception\.requests\s+(?:as\s+)?\1\b([^;]*)/gi)){n++;const tail=m[2].slice(0,800);
    assert.match(tail,new RegExp(m[1]+'\\.kind\\s*(=|in)'),fn+' sums requests.amount without a kind filter');assert.doesNotMatch(tail,/late_add/,fn+' sums late_add');}}
  assert.ok(n>=5,'found the request-amount sums ('+n+')');}
 // reception: list → reopen → add + execute → done
 let L=await la('list');assert.equal(L[0].status,'approved');assert.equal(L[0].service,'تركيب محلول');
 const ro=await la('reopen',{id:rid});assert.equal(ro.service_id,s2);assert.equal(ro.provider_id,pr);
 assert.equal((await one('select status from clinic_reception.visits where id=$1',[V.v])).status,'open');assert.equal((await one('select status from clinic_reception.appointments where id=$1',[V.ap])).status,'arrived');
 const no=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,snapshot) values('${WS}',$1,$2,'ordered','{}') returning id`,[V.v,s2])).id;
 await q("update clinic_reception.orders set status='completed' where id=$1",[no]);
 const done=await one('select status,new_order_id from clinic_reception.late_adds where request_id=$1',[rid]);assert.equal(done.status,'done');assert.equal(done.new_order_id,no);
 await as(A.fin);assert.equal((await inbox()).late_adds_open.length,0,'done leaves the inbox');
 await as(A.rec);await assert.rejects(()=>la('reopen',{id:rid}),/خلص/);
 // qty 2: done only after BOTH executions
 {await as(A.fin);const Q=await visit();const pq=await corr('prepare',{id:Q.rep,correction:'late_add',subject_id:s2,provider_id:pr,qty:2,reason:'جلستين اتنسوا'});
  await as('00000000-0000-0000-0000-0000000000f2');await corr('decide',{id:Q.rep,approve:'true',note:'تمام'});await as(A.rec);await la('reopen',{id:pq.correction_id});
  for(let i=0;i<2;i++){const o=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,snapshot) values('${WS}',$1,$2,'ordered','{}') returning id`,[Q.v,s2])).id;
   await q("update clinic_reception.orders set status='completed' where id=$1",[o]);
   assert.equal((await one('select status from clinic_reception.late_adds where request_id=$1',[pq.correction_id])).status,i?'done':'reopened',i?'done after 2':'not done after 1 of 2');}}
 // ONE order with quantity 2 marks a qty-2 request done (Finance 5)
 {await as(A.fin);const Q=await visit();const pq=await corr('prepare',{id:Q.rep,correction:'late_add',subject_id:s2,provider_id:pr,qty:2,reason:'جلستين في سطر واحد'});
  await as('00000000-0000-0000-0000-0000000000f2');await corr('decide',{id:Q.rep,approve:'true',note:'تمام'});await as(A.rec);await la('reopen',{id:pq.correction_id});
  const o=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,snapshot,quantity) values('${WS}',$1,$2,'ordered','{}',2) returning id`,[Q.v,s2])).id;
  await q("update clinic_reception.orders set status='completed' where id=$1",[o]);
  assert.equal((await one('select status from clinic_reception.late_adds where request_id=$1',[pq.correction_id])).status,'done','quantity 2 in one order');}
 // older than 30 days → owner only; reject path
 await as(A.fin);const OLD=await visit(40);const p2=await corr('prepare',{id:OLD.rep,correction:'late_add',subject_id:s2,provider_id:pr,reason:'اتنسى من شهر ونص'});assert.equal(p2.needs_owner,true);
 await as('00000000-0000-0000-0000-0000000000f2');await assert.rejects(()=>corr('decide',{id:OLD.rep,approve:'true',note:'تمام'}),/للمالك بس/);
 assert.equal((await corr('decide',{id:OLD.rep,approve:'false',note:'مش مظبوط'})).status,'rejected');
 assert.equal((await one('select status from clinic_reception.late_adds where request_id=$1',[p2.correction_id])).status,'rejected');
 // rollback: refused once used; exact on a clean base
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');
 await q('delete from clinic_reception.late_adds');await q("delete from clinic_reception.requests where kind='late_add'");await q("update clinic_reception.error_reports set correction_kind=null");
 await db.exec(RB);const after=await defs();for(const k of Object.keys(before))assert.equal(after[k],before[k],k+' restored');
 assert.equal((await one("select to_regprocedure('public.clinic_reception_late_add(uuid,text,jsonb)') r")).r,null);
 console.log('PASS late_add: context catalog; impact; prepare guards (rights / reason / doctor / duplicate tick / pending / open visit); maker ≠ checker, reviewer only; approve posts nothing; inbox until executed; no request-amount sum counts it; reopen + execute = done (qty = sum of order quantity); package / training refused; > 30 days owner only; reject; rollback refused once used, exact otherwise');
})().catch(e=>{console.error(e);process.exit(1);});
