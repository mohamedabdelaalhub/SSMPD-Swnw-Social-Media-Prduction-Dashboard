// ci:fast
// 20261215900000 «🏠 مواصلات زيارة منزلية» — PGlite with stand-ins of the live shapes: the item list (the real text of
// 20261126010000), a reduced spend that does what the real one does for this purpose (own open shift, limits, no_receipt → evidence
// 'no-receipt', a clinic_finance.requests row, payload), report_service_profit returning rows. Then this file. The real spend / post /
// limits are proven by the live dry-run (tests/home-visit-transport-live-rollback.sql).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261215900000_home_visit_transport.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215900000_home_visit_transport.rollback.sql','utf8');
const ITEMS=fs.readFileSync('supabase/migrations/20261126010000_shift_expense_more_items.sql','utf8').match(/create or replace function clinic_finance\.shift_expense_items\(\)[\s\S]*?\n\$\$;/)[0];
{const L=fs.readFileSync('tests/home-visit-transport-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const A={rec:'00000000-0000-0000-0000-0000000000a1',other:'00000000-0000-0000-0000-0000000000a2',fin:'00000000-0000-0000-0000-0000000000f1',su:'00000000-0000-0000-0000-0000000000e1'};
const WS='11111111-1111-1111-1111-111111111111',WT='22222222-2222-2222-2222-222222222222',BR='33333333-3333-3333-3333-333333333333';
(async()=>{
 const db=new PGlite();const q=(s,p)=>db.query(s,p),one=async(s,p)=>(await db.query(s,p)).rows[0];
 await db.exec(`create role anon;create role authenticated;create schema clinic_finance;create schema clinic_reception;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function public.is_super() returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role='super_admin')$$;
  create function public.money_scope() returns text language sql stable as $$select case (select role from public.admins where id=public.my_admin_id()) when 'reception' then 'reception' when 'financial_manager' then 'all' when 'super_admin' then 'all' else 'none' end$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text,training boolean default false,branch_id uuid);
  create table clinic_reception.members(workspace_id uuid,admin_id uuid,capabilities text[]);
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql stable as $$begin
    if not exists(select 1 from clinic_reception.members where workspace_id=p_workspace and admin_id=public.my_admin_id()) and not public.is_super() then raise exception 'مش مسموح' using errcode='42501';end if;return public.my_admin_id();end$$;
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),name text,file_no text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,starts_at timestamptz default now(),nurse_admin_id uuid);
  create table clinic_reception.appointment_extras(appointment_id uuid primary key,home boolean default false);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,status text,opened_at timestamptz default now(),closed_at timestamptz);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text,is_home boolean default false,department text default 'تمريض');
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),visit_id uuid,service_id uuid,status text,snapshot jsonb default '{}',created_at timestamptz default now());
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),visit_id uuid,kind text default 'service',amount numeric);
  create table clinic_finance.requests(id uuid primary key default gen_random_uuid(),kind text,shift_id uuid,amount numeric,reason text,evidence text,payload jsonb,created_by uuid,
    token uuid,status text,post_review text,created_at timestamptz default now());
  create table clinic_finance.audit(actor uuid,action text,entity_id uuid,detail jsonb);
  ${ITEMS}
  -- reduced spend / list (live shapes; the receipt rule of 20261126010000: no_receipt → no photo, evidence 'no-receipt')
  create function public.clinic_finance_shift_expense(p_action text,p jsonb) returns jsonb language plpgsql security definer as $f$
   declare it jsonb; v uuid; amt numeric; why text; r clinic_finance.requests%rowtype; begin
    if p_action='status' then return jsonb_build_object('items',clinic_finance.shift_expense_items()); end if;
    if p_action='spend' then
      select * into r from clinic_finance.requests q where q.created_by=public.my_admin_id() and q.token=nullif(p->>'token','')::uuid;
      if found then return jsonb_build_object('id',r.id,'amount',r.amount,'duplicate',true); end if;
      select e into it from jsonb_array_elements(clinic_finance.shift_expense_items()) e where e->>'key'=p->>'item';
      if it is null then raise exception 'اختار البند'; end if;
      amt:=(p->>'amount')::numeric; why:=btrim(coalesce(p->>'reason',''));
      if amt>200 then raise exception 'المبلغ أكبر من حد المصروف الواحد' using hint='over_max'; end if;
      if coalesce((it->>'no_receipt')::boolean,false) then if coalesce(p->>'receipt_path','')<>'' then raise exception 'البند ده من غير إيصال — شيل الصورة'; end if;
        if length(why)<5 then raise exception 'اكتب سبب الإكرامية بالتفصيل (لمين وليه)'; end if;
      elsif coalesce(p->>'receipt_path','')='' then raise exception 'صوّر الإيصال وارفعه الأول'; end if;
      insert into clinic_finance.requests(kind,amount,reason,evidence,payload,created_by,token,status,post_review)
        values('expense',amt,left(it->>'label'||' — '||why,1000),case when (it->>'no_receipt')::boolean then 'no-receipt' else p->>'receipt_path' end,
          jsonb_build_object('source','shift_allowance','item',it->>'key','item_label',it->>'label','account',it->>'account'),public.my_admin_id(),
          coalesce(nullif(p->>'token','')::uuid,gen_random_uuid()),'approved','pending') returning id into v;
      return jsonb_build_object('id',v,'amount',amt);
    end if;
    if p_action='list' then return jsonb_build_object('expenses',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'amount',q.amount,'reason',q.reason) order by q.created_at desc)
      from clinic_finance.requests q where q.payload->>'source'='shift_allowance'),'[]')); end if;
    raise exception 'إجراء غير معروف'; end$f$;
  grant execute on function public.clinic_finance_shift_expense(text,jsonb) to public;
  create function public.report_service_profit(p_from date,p_to date,p_branch uuid default null) returns jsonb language sql stable as $f$
    select jsonb_build_object('rows',jsonb_build_array(jsonb_build_object('service','تركيب محلول','specialty','تمريض','net_margin',500),jsonb_build_object('service','كشف','specialty','تمريض','net_margin',300),jsonb_build_object('service','كشف','specialty','باطنة','net_margin',100)),
      'totals',jsonb_build_object('net_margin',800))$f$;`);
 await q(`insert into public.admins values('${A.rec}','مازن','reception',true),('${A.other}','غريب','reception',true),('${A.fin}','المدير المالي','financial_manager',true),('${A.su}','سوبر','super_admin',true),('00000000-0000-0000-0000-0000000000b1','سارة','nursing',true)`);
 await q(`insert into clinic_reception.workspaces values('${WS}','live',false,'${BR}'),('${WT}','trial',true,'${BR}')`);
 await q(`insert into clinic_reception.members values('${WS}','${A.rec}',array['view','collect']),('${WT}','${A.rec}',array['view','collect'])`);
 const sHome=(await one("insert into clinic_reception.services(name,is_home) values('تركيب محلول',true) returning id")).id,sK=(await one("insert into clinic_reception.services(name) values('كشف') returning id")).id;
 const pt=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجربة','F-1042') returning id")).id;
 const visit=async(o)=>{o=o||{};const ap=(await one(`insert into clinic_reception.appointments(workspace_id,nurse_admin_id) values($1,'00000000-0000-0000-0000-0000000000b1') returning id`,[o.ws||WS])).id;
  if(o.extra)await q('insert into clinic_reception.appointment_extras values($1,true)',[ap]);
  const v=(await one(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,closed_at) values($1,$2,$3,$4,$5) returning id`,[o.ws||WS,ap,pt,o.status||'open',o.closed||null])).id;
  for(const s of (o.svcs||[sHome]))await q("insert into clinic_reception.orders(visit_id,service_id,status,snapshot) values($1,$2,'completed','{}')",[v,s]);
  await q('insert into clinic_reception.invoices(visit_id,amount) values($1,200)',[v]);return {ap,v};};
 const before={f:(await one("select pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure) d")).d,r:(await one("select pg_get_functiondef('public.report_service_profit(date,date,uuid)'::regprocedure) d")).d,
   i:(await one("select pg_get_functiondef('clinic_finance.shift_expense_items()'::regprocedure) d")).d};
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 const as=id=>db.exec(`select set_config('t.me','${id||''}',false)`);
 const se=(a,p)=>one('select public.clinic_finance_shift_expense($1,$2::jsonb) r',[a,JSON.stringify(p||{})]).then(x=>x.r);
 // the item
 const items=(await se('status')).items;const it=items.find(x=>x.key==='home_transport');assert.ok(it&&it.no_receipt&&it.needs_visit);assert.equal(items[items.length-1].key,'other','before «بند تاني»');
 assert.ok(items.find(x=>x.key==='tips'&&x.no_receipt),'tips kept');assert.equal(items.length,13);
 const H=await visit(),X=await visit({svcs:[sK],extra:true}),N=await visit({svcs:[sK]}),C=await visit({status:'completed',closed:new Date(Date.now()-3600e3).toISOString()}),
   OLD=await visit({status:'completed',closed:new Date(Date.now()-20*3600e3).toISOString()}),T=await visit({ws:WT});
 // picker: open home visits (service flag or booking flag) + finished ≤ 12 h, of my live workspaces only
 await as(A.rec);let L=await se('home_visits');const ids=L.map(x=>x.visit_id);
 assert.ok(ids.includes(H.v)&&ids.includes(X.v)&&ids.includes(C.v),'home by service / by booking / finished 1 h ago');assert.ok(!ids.includes(N.v),'not a home visit');assert.ok(!ids.includes(OLD.v),'finished 20 h ago');assert.ok(!ids.includes(T.v),'training space');
 assert.equal(ids[ids.length-1],C.v,'finished ones last');{const h=L.find(x=>x.visit_id===H.v);assert.equal(h.patient,'مريض تجربة');assert.equal(h.file_no,'F-1042');assert.equal(h.nurse,'سارة');assert.match(h.services,/تركيب محلول/);}
 await as(A.other);assert.deepEqual(await se('home_visits'),[],'not a member → nothing');
 // spend guards
 await as(A.rec);
 await assert.rejects(()=>se('spend',{item:'home_transport',amount:60,reason:'توكتوك رايح وجاي'}),/اختار الزيارة المنزلية/);
 await assert.rejects(()=>se('spend',{item:'home_transport',amount:60,visit_id:N.v,reason:'توكتوك رايح وجاي'}),/اختار الزيارة المنزلية/,'not home');
 await assert.rejects(()=>se('spend',{item:'home_transport',amount:60,visit_id:T.v,reason:'توكتوك رايح وجاي'}),/اختار الزيارة المنزلية/,'training');
 await assert.rejects(()=>se('spend',{item:'home_transport',amount:60,visit_id:OLD.v,reason:'توكتوك رايح وجاي'}),/اختار الزيارة المنزلية/,'finished long ago');
 await assert.rejects(()=>se('spend',{item:'home_transport',amount:60,visit_id:H.v,reason:'تك'}),/المشوار/,'reason ≥ 5');
 await assert.rejects(()=>se('spend',{item:'home_transport',amount:900,visit_id:H.v,reason:'توكتوك رايح وجاي'}),/حد المصروف/,'the existing limits apply');
 await as(A.other);await assert.rejects(()=>se('spend',{item:'home_transport',amount:60,visit_id:H.v,reason:'توكتوك رايح وجاي'}),/اختار الزيارة المنزلية/,'not a member');
 // spend: no receipt, linked, reason names the visit, token replay
 await as(A.rec);
 const r=await se('spend',{item:'home_transport',amount:60,visit_id:H.v,reason:'توكتوك رايح وجاي للممرضة سارة',receipt_path:'x/y.jpg',token:'5aaaaaaa-0000-4000-8000-000000000001'});
 assert.equal(Number(r.amount),60);assert.equal(r.visit.visit_id,H.v);
 const row=await one('select * from clinic_finance.requests where id=$1',[r.id]);
 assert.equal(row.evidence,'no-receipt','a photo is dropped, never required');assert.equal(row.payload.visit_id,H.v);assert.equal(row.payload.appointment_id,H.ap);assert.equal(row.payload.workspace_id,WS);
 assert.match(row.reason,/^🏠 مواصلات زيارة منزلية — توكتوك رايح وجاي للممرضة سارة — زيارة مريض تجربة \(F-1042\)$/);
 assert.equal((await one("select count(*)::int n from clinic_finance.audit where action='home_transport'")).n,1);
 assert.equal((await se('spend',{item:'home_transport',amount:60,visit_id:H.v,reason:'توكتوك رايح وجاي للممرضة سارة',token:'5aaaaaaa-0000-4000-8000-000000000001'})).duplicate,true);
 assert.equal((await one("select count(*)::int n from clinic_finance.audit where action='home_transport'")).n,1,'replay writes nothing');
 const c2=await se('spend',{item:'home_transport',amount:40,visit_id:C.v,reason:'ميكروباص رجوع الممرضة'});assert.ok(c2.id,'finished 1 h ago is allowed');
 // other items unchanged
 await assert.rejects(()=>se('spend',{item:'delivery',amount:30,reason:'توصيل ورق'}),/صوّر الإيصال/);
 assert.ok((await se('spend',{item:'tips',amount:20,reason:'إكرامية للعامل'})).id);
 // finance list: the visit on the row
 await as(A.fin);const li=(await se('list')).expenses;const lr=li.find(x=>x.id===r.id);assert.deepEqual(lr.visit,{appointment_id:H.ap,patient:'مريض تجربة',file_no:'F-1042'});
 assert.equal(li.find(x=>x.reason.startsWith('إكراميات')).visit,undefined,'unlinked rows unchanged');
 // the card read: amount + visit total; hidden for no money scope
 await as(A.rec);let cd=(await one("select public.clinic_reception_home_transport($1,current_date-1,current_date+1) r",[WS])).r;
 const ci=cd.items.find(x=>x.appointment_id===H.ap);assert.equal(Number(ci.amount),60);assert.equal(Number(ci.visit_total),200);assert.equal(ci.by,'مازن');assert.equal(cd.money_hidden,false);
 await q(`insert into clinic_reception.members values('${WS}','00000000-0000-0000-0000-0000000000b1',array['view'])`);await as('00000000-0000-0000-0000-0000000000b1');
 cd=(await one("select public.clinic_reception_home_transport($1,current_date-1,current_date+1) r",[WS])).r;assert.equal(cd.money_hidden,true);assert.equal(cd.items[0].amount,null);
 await as(A.other);await assert.rejects(()=>one("select public.clinic_reception_home_transport($1,current_date,current_date) r",[WS]),/مش مسموح/);
 // service profit: the transport split over the visit's executed services
 await as(A.fin);{const Two=await visit({svcs:[sHome,sK]});await as(A.rec);await se('spend',{item:'home_transport',amount:100,visit_id:Two.v,reason:'توكتوك للزيارة المزدوجة'});await as(A.fin);}
 const rp=(await one("select public.report_service_profit(current_date-1,current_date+1,null) r")).r;
 const rH=rp.rows.find(x=>x.service==='تركيب محلول'),rK=rp.rows.find(x=>x.service==='كشف');
 assert.equal(Number(rH.transport),150,'60 + 40 + 100/2');assert.equal(Number(rK.transport),50);assert.equal(Number(rH.net_after_transport),350);
 assert.equal(Number(rp.rows.find(x=>x.specialty==='باطنة').transport),0,'same name, other department: keyed like the base rows');
 assert.equal(Number(rp.totals.transport),200);assert.equal(Number(rp.totals.transport_unallocated),0);assert.equal(Number(rp.totals.net_after_transport),600);
 // a visit with no executed service yet → «غير موزّعة», still in the total
 {const U=await visit({svcs:[],extra:true});await as(A.rec);await se('spend',{item:'home_transport',amount:30,visit_id:U.v,reason:'توكتوك قبل التنفيذ'});await as(A.fin);
  const ru=(await one("select public.report_service_profit(current_date-1,current_date+1,null) r")).r;assert.equal(Number(ru.totals.transport),230);assert.equal(Number(ru.totals.transport_unallocated),30);}
 // a third split: rounding once in the total
 {const R3=await visit({svcs:[sHome,sK,sK]});await as(A.rec);await se('spend',{item:'home_transport',amount:100,visit_id:R3.v,reason:'توكتوك تلات خدمات'});await as(A.fin);
  const r3=(await one("select public.report_service_profit(current_date-1,current_date+1,null) r")).r;assert.equal(Number(r3.totals.transport),330,'total = sum of the expenses, not of rounded shares');}
 await q("update clinic_finance.requests set post_review='rejected' where id=$1",[c2.id]);
 assert.equal(Number((await one("select public.report_service_profit(current_date-1,current_date+1,null) r")).r.totals.transport),290,'a rejected one is not counted');
 assert.equal(Number((await one(`select public.report_service_profit(current_date-1,current_date+1,'99999999-9999-9999-9999-999999999999') r`)).r.totals.transport),0,'other branch');
 {const Y=await visit();await as(A.rec);await se('spend',{item:'home_transport',amount:10,visit_id:Y.v,reason:'زيارة من 5 أيام'});
  await q("update clinic_reception.visits set opened_at=now()-interval '5 days' where id=$1",[Y.v]);await as(A.fin);
  assert.equal(Number((await one("select public.report_service_profit(current_date-1,current_date+1,null) r")).r.totals.transport),290,'by the visit day, not the expense day');}
 // rollback: refused once used; exact on a clean base
 await db.exec("select set_config('t.me','',false)");await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');
 await q("delete from clinic_finance.requests where payload->>'item'='home_transport'");await db.exec(RB);
 assert.equal((await one("select pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure) d")).d,before.f);
 assert.equal((await one("select pg_get_functiondef('public.report_service_profit(date,date,uuid)'::regprocedure) d")).d,before.r);
 assert.equal((await one("select pg_get_functiondef('clinic_finance.shift_expense_items()'::regprocedure) d")).d,before.i);
 assert.equal((await one("select to_regprocedure('public.clinic_reception_home_transport(uuid,date,date)') r")).r,null);
 console.log('PASS home-visit transport: item (no receipt, needs visit) before «بند تاني»; picker = open / finished ≤ 12 h home visits of my live workspaces; spend guards (no visit / not home / training / old / reason / limits / not member); linked + reason names the visit + photo dropped + token replay; other items unchanged; finance list carries the visit; card read with money scope; service profit split + rejected excluded + branch; rollback refused once used, exact otherwise');
})().catch(e=>{console.error(e);process.exit(1);});
