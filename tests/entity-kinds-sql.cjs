// ci:fast
// 20261222100000 «أنواع الجهات» (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»). PGlite on the real reception functions + the real discount
// chain. As a RECEPTION user: direct discount, discount card, cash with the entity's discount (AMIS 50 % / 30 %), approval letter (360 = 180 + 180),
// coupon (100 = 10 + 90), one-time numbers, expiry, inactive contract, doctor fee on the net incl. the claim, management RPCs, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const mig=n=>fs.readFileSync('supabase/migrations/'+n+'.sql','utf8');
const MIG=mig('20261222100000_entity_kinds'),RB=fs.readFileSync('supabase/rollbacks/20261222100000_entity_kinds.rollback.sql','utf8');
assert.match(MIG,/set local lock_timeout = '5s'/);assert.match(MIG.trim(),/perform public\.ro_wall_attach\(\); end if; end \$\$;$/);
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
try{
 const w=await rpc('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const addD=n=>new Date(Date.parse(today)+n*86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 const owner=async(sql,a)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(cur);return r;};
 let cur=1;const be=async n=>{cur=n;await as(n);};
 const provider=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).providers[0].id;
 await db.exec('reset role');
 const dept='الجلدية والتجميل';
 await db.exec(`alter table admins add column if not exists name text;update clinic_reception.providers set department='${dept}' where id='${provider}';`);
 await be(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 const mkSvc=async(code,name,price)=>(await cmd('service',{code,name,department:dept,price,minutes:15,bom:[]})).id;
 const CONS=await mkSvc('KSF','كشف تجريبي',500),SESS=await mkSvc('SES','جلسة تجريبية',800),CONS2=await mkSvc('KS2','كشف متابعة تجريبي',100),OFF=await mkSvc('OFR','جلسة عرض',600);const LAB=(await cmd('service',{code:'LAB',name:'تحليل تجريبي',department:'التحاليل',price:300,minutes:15,bom:[]})).id;
 for(const c of ['KSF','SES','KS2']){await be(1);const ag=(await cmd('agreement',{provider_id:provider,service_code:c,rate:20,deduct_material_cost:false,from:addD(-1),to:'2030-01-01',reference:'AG-'+c})).id;await be(2);await cmd('agreement_review',{id:ag,approve:true});}
 await be(1);await cmd('availability',{provider_id:provider,starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});
 // live-shaped prerequisites
 await db.exec('reset role');
 await db.exec(`
  create table public.contracting_entities(id uuid primary key default gen_random_uuid(),name text not null,entity_type text not null default 'other',category text not null,created_by uuid,
    constraint contracting_entities_entity_type_check check (entity_type in ('school','nursery','center','clinic','other')));
  create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(),entity_id uuid not null references public.contracting_entities(id),status text not null,start_date date,end_date date,discount_percent numeric,cashback_percent numeric,booking_billing_kind text);
  create table public.contracting_entity_activities(id uuid primary key default gen_random_uuid(),entity_id uuid,activity_type text,summary text,created_by uuid);
  create function public.can_manage_contracting_entities() returns boolean language sql stable as $$select has_role('contract_manager') or has_role('general_manager') or has_role('super_admin')$$;
  create function public.contracting_entity_in_scope(p uuid) returns boolean language sql stable as $$select true$$;
  create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true);
  create table public.pricing_supplies(id uuid primary key default gen_random_uuid(),name text,package_price numeric,units_per_package numeric,active boolean default true);
  alter table clinic_reception.services add column if not exists pricing_evidence jsonb, add column if not exists pricing_service_id uuid, add column if not exists is_home boolean not null default false;
  create schema clinic_prices;
  create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text not null,list_kind text,version int not null default 1,contract_id uuid,mode text,fallback text,discount_percent numeric,discount_amount numeric,valid_from date,valid_to date,status text not null);
  create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null,service_id uuid not null,fixed_price numeric,discount_percent numeric,discount_amount numeric);
  create table public.contract_patient_links(id uuid primary key default gen_random_uuid(),contract_id uuid not null,patient_id uuid not null,member_reference text,insurance_plan_id uuid,linked_from date not null,linked_until date,linked_by uuid);
  create unique index one_link on public.contract_patient_links(patient_id) where linked_until is null;
  create schema storage;create table storage.objects(bucket_id text,name text);
  alter table public.patients add column if not exists phone text;create schema if not exists clinic_people;create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null,full_name text not null,phone text not null default '',status text not null default 'active',end_date date);
  create function public.default_branch_id() returns uuid language sql stable as $$select '00000000-0000-4000-8000-000000000002'::uuid$$;
  create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),order_id uuid,status text);
  create function public.clinic_reception_invoice_print(p_workspace uuid,p_visit uuid) returns jsonb language sql stable security definer as $$select '{}'::jsonb$$;`);
 for(const m of ['20261123070000_booking_payer_kind','20261123130000_visit_discount_all_services','20261123200000_offer_no_other_discount','20261126170000_staff_discount','20261126190000_vezeeta_sms_proof','20261127210000_consult_no_approval','20261203100000_vezeeta_sms_only'])
  try{await db.exec(mig(m));}catch(e){throw new Error(m+': '+e.message);}
 await db.exec(`alter table clinic_reception.appointments add column payer_pending boolean not null default false;
  create function clinic_reception.approval_case_drop(p_appointment uuid,p_order uuid,p_me uuid,p_why text) returns int language sql as $$select 0$$;
  insert into clinic_prices.lists(id,name,list_kind,status,valid_from,valid_to) values('a1502b18-c42d-4659-a75f-62c68f041b3e','عرض خصومات رأس السنة','offer','active','2026-12-19','2027-01-15');
  insert into public.pricing_services(id,name) values('00000000-0000-4000-8000-0000000000bb','تحليل');insert into clinic_prices.items(list_id,service_id) values('a1502b18-c42d-4659-a75f-62c68f041b3e','00000000-0000-4000-8000-0000000000bb');`);
 await db.query("update clinic_reception.services set pricing_service_id='00000000-0000-4000-8000-0000000000bb' where id=$1",[LAB]);
 for(const m of ['20261219500000_new_year_derm_discount','20261220130000_desk_offers'])try{await db.exec(mig(m));}catch(e){throw new Error(m+': '+e.message);}
 await db.query(`update clinic_reception.services set pricing_evidence='{"source":"offer","price":600}' where id=$1`,[OFF]);
 const sig=async()=>(await db.query(`select (select string_agg(n.nspname||'.'||p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),',' order by n.nspname,p.proname,p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','public') and p.prokind='f') f,
  (select string_agg(conrelid::regclass||':'||conname||':'||pg_get_constraintdef(oid),',' order by conrelid::regclass::text,conname) from pg_constraint where conrelid in ('clinic_reception.appointments'::regclass,'public.contracting_entities'::regclass)) c,
  (select string_agg(attrelid::regclass||'.'||attname,',' order by attrelid::regclass::text,attnum) from pg_attribute where attrelid in ('clinic_reception.appointments'::regclass,'public.contracting_entities'::regclass) and attnum>0 and not attisdropped) k`)).rows[0];
 const before=await sig();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // rollback with no data: byte-identical functions, checks and columns; then apply again
 await db.exec(RB);assert.deepEqual(await sig(),before,'exact rollback');await db.exec(MIG);

 // ---------- entities (fake)
 const one=async(sql,a)=>(await db.query(sql,a)).rows[0];
 const ent=async(name,type,kind,cat='cash',mode=null)=>(await one('insert into public.contracting_entities(name,entity_type,category,entity_kind,reception_default_mode) values($1,$2,$3,$4,$5) returning id',[name,type,cat,kind,mode])).id;
 const con=async(e,st='active',extra=null)=>(await one("insert into public.contracting_entity_contracts(entity_id,status,start_date,end_date) values($1,$2,$3,$4) returning id",[e,st,addD(-5),extra])).id;
 const term=(e,scope,pct,st='active',ex=[],to=null)=>db.query("insert into clinic_reception.entity_discount_terms(entity_id,scope,percent,valid_from,valid_to,status,excluded_service_codes) values($1,$2,$3,$4,$5,$6,$7)",[e,scope,pct,addD(-5),to,st,ex]);
 const UNI=await ent('نقابة تجربة','union','direct_discount','unions'),CLUB=await ent('نادي تجربة','club','direct_discount'),CARD=await ent('كارت تجربة','other','discount_card','insurance'),
  AMIS=await ent('نقابة لائحة تجربة','union','contracted','unions','entity_cash'),NEG=await ent('شركة تفاوض تجربة','other','contracted','insurance'),INS=await ent('شركة تأمين تجربة','other','contracted','insurance'),
  PART=await ent('مركز شريك تجربة','center','cashback_partner'),SHUT=await ent('جهة مقفولة تجربة','other','closed'),PEND=await ent('خصم مستني تجربة','other','direct_discount');
 await term(UNI,'all',30);await term(CLUB,'all',30,'active',['SES']);await term(CARD,'all',20);await term(AMIS,'consultation',50);await term(AMIS,'other',30);await term(PART,'all',30);await term(PEND,'all',40,'pending');await term(SHUT,'all',30);
 await con(NEG,'negotiating');const cA=await con(AMIS),cI=await con(INS),cP=await con(PART);

 let n=0;const pat=async()=>{n++;await db.exec('reset role');const a=(await one('insert into public.patients(id) values(gen_random_uuid()) returning id')).id;
  const p=(await one("insert into clinic_reception.patients(workspace_id,patient_id,file_no,name,phone,created_by) values($1,$2,$3,$4,$5,$6) returning id",[w,a,'EK'+n,'مريض تجربة '+n,'0100000095'+String(n).padStart(2,'0'),id(1)])).id;await as(cur);return p;};
 let slot=0;const next=()=>{slot+=15;return today+'T'+String(Math.floor(slot/60)).padStart(2,'0')+':'+String(slot%60).padStart(2,'0')+':00Z';};
 const book=async(p,svc,extra={})=>(await cmd('book',{patient_id:p,provider_id:provider,service_id:svc,starts_at:next(),same_day_ok:true,...extra})).id;
 const ap=async i=>(await owner('select * from clinic_reception.appointments where id=$1',[i]))[0];
 const ords=i=>owner('select o.* from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id where v.appointment_id=$1 order by o.created_at',[i]);
 const claims=o=>owner('select c.amount,i.amount total,i.id from clinic_reception.invoices i left join clinic_reception.claims c on c.invoice_id=i.id where i.order_id=$1',[o]);
 await be(3);   // ===== the RECEPTION user from here
 const opt=(svc)=>rpc('clinic_reception_entity_options',{p_workspace:w,p_service:svc,p_day:today});
 let o1=await opt(CONS);assert.equal(o1.ready,true);const by=(o,e)=>o.entities.find(x=>x.id===e);
 assert.equal(+by(o1,UNI).percent,30);assert.equal(+by(o1,AMIS).percent,50);assert.equal(by(o1,AMIS).default_mode,'entity_cash');assert.equal(by(o1,PEND).percent,null,'waiting approval → no percent');
 assert.equal(by(o1,SHUT),undefined,'closed entities never reach reception');assert.equal(by(o1,NEG).contract_id,null);assert.equal(by(o1,INS).contract_id,cI);
 o1=await opt(SESS);assert.equal(+by(o1,AMIS).percent,30);assert.equal(by(o1,CLUB).reason,'excluded');
 const D={payer_kind:'union',payer_mode:'direct',payer_entity_id:UNI,payer_member_no:'ع-11',payer_member_until:addD(30)};
 const L0={payer_kind:'contract',payer_mode:'letter',payer_entity_id:INS,payer_doc_no:'X-1',payer_total:'360',payer_claim:'180'};
 // ---------- refusals
 {const p=await pat();
  await assert.rejects(()=>book(p,CONS,{...D,payer_member_no:''}),/رقم الكارنيه/);await assert.rejects(()=>book(p,CONS,{...L0,payer_valid_until:''}),/سارية لحد إمتى/);
  await assert.rejects(()=>book(p,CONS,{...D,payer_member_until:addD(-1)}),/منتهي/);await assert.rejects(()=>book(p,CONS,{...D,payer_entity_id:PEND}),/مش متفعّل/);
  await assert.rejects(()=>book(p,CONS,{...D,payer_entity_id:SHUT}),/مش متاحة/);await assert.rejects(()=>book(p,SESS,{...D,payer_entity_id:CLUB}),/مستثناة/);
  await assert.rejects(()=>book(p,CONS,{...D,payer_kind:'contract'}),/مش راكبة/);await assert.rejects(()=>book(p,CONS,{...D,payer_mode:'card'}),/مش متاحة/);
  await assert.rejects(()=>book(p,OFF,D),/عرض/,'no entity discount on an offer price');
  assert.equal((await owner('select count(*)::int n from clinic_reception.appointments where patient_id=$1',[p]))[0].n,0,'refused → nothing saved');}
 // ---------- direct discount: 500 − 30 % = 350, a service added later takes it too, no claim, doctor on the net
 {const p=await pat(),b=await book(p,CONS,{...D,payer_discount:'90',discount_percent:'90'});let a=await ap(b);
  assert.deepEqual([a.payer_kind,a.payer_mode,a.discount_kind,+a.discount_percent,a.payer_entity_name],['union','direct','entity',30,'نقابة تجربة'],'the percent is the entity\'s, never the client\'s');
  await cmd('arrive',{id:b});let o=(await ords(b))[0];assert.equal(+o.discount,30);assert.match(o.discount_label,/خصم مباشر — نقابة تجربة 30٪/);
  const v=o.visit_id;await cmd('order_add',{visit_id:v,provider_id:provider,service_id:SESS,quantity:1});
  const o2=(await ords(b))[1];assert.equal(+o2.discount,30);
  await cmd('execute',{id:o.id});const c=(await claims(o.id))[0];assert.equal(+c.total,350);assert.equal(c.amount,null,'no claim');
  assert.equal((await owner('select count(*)::int n from public.contract_patient_links where patient_id=(select patient_id from clinic_reception.patients where id=$1)',[p]))[0].n,0);}
 // ---------- card
 {const p=await pat(),b=await book(p,SESS,{payer_kind:'union',payer_mode:'card',payer_entity_id:CARD,payer_member_no:'SV-1'});await cmd('arrive',{id:b});assert.equal(+(await ords(b))[0].discount,20);}
 // ---------- partner → linked for its cash-back
 {const p=await pat();await book(p,SESS,{...D,payer_entity_id:PART});assert.equal((await owner('select contract_id from public.contract_patient_links where patient_id=(select patient_id from clinic_reception.patients where id=$1)',[p]))[0].contract_id,cP);}
 // ---------- (أ) AMIS: 500 → 250, the added session 800 → 560; then another discount after arrival is refused
 {const p=await pat(),b=await book(p,CONS,{payer_kind:'union',payer_mode:'entity_cash',payer_entity_id:AMIS,payer_member_no:'T-9'});let a=await ap(b);assert.equal(+a.discount_percent,50);
  await cmd('arrive',{id:b});let os=await ords(b);assert.equal(+os[0].discount,50);
  await cmd('order_add',{visit_id:os[0].visit_id,provider_id:provider,service_id:SESS,quantity:1});os=await ords(b);
  const s=os.find(x=>x.service_id===SESS);assert.equal(+s.discount,30,'per-service percent, not a copy of 50 %');
  await cmd('execute',{id:os[0].id});await cmd('execute',{id:s.id});
  assert.equal(+(await claims(os[0].id))[0].total,250);const c=(await claims(s.id))[0];assert.equal(+c.total,560);assert.equal(c.amount,null);}
 // ---------- (ب) letter 360 = 180 + 180 on the 500 consultation, one visit only
 const L={payer_kind:'contract',payer_mode:'letter',payer_entity_id:INS,payer_doc_no:'AB 12-3',payer_valid_until:addD(5),payer_total:'360',payer_claim:'180'};
 {const p=await pat();
  await assert.rejects(()=>book(p,CONS,{...L,payer_doc_no:''}),/رقم الموافقة/);await assert.rejects(()=>book(p,CONS,{...L,payer_claim:'400'}),/أكبر من إجمالي/);
  await assert.rejects(()=>book(p,CONS,{...L,payer_valid_until:addD(-1)}),/تاريخها عدّى/);await assert.rejects(()=>book(p,CONS,{...L,payer_entity_id:NEG}),/عقد .* مش متفعّل/);
  const b=await book(p,CONS,L);let a=await ap(b);assert.deepEqual([a.payer_kind,a.payer_mode,a.payer_auth_ref,+a.payer_price],['contract','letter','AB 12-3',360]);
  const p2=await pat();await assert.rejects(()=>book(p2,CONS,{...L,payer_doc_no:'ab123'}),/اتستخدم قبل كده/,'same number, other visit');
  await cmd('set_payer',{id:b,...L,payer_claim:'200'});assert.equal(+(await ap(b)).payer_coverage_percent,55.56,'same visit may correct its own letter');
  await cmd('set_payer',{id:b,...L});
  await cmd('arrive',{id:b});const o=(await ords(b))[0];assert.equal(+o.price,360);assert.equal(+o.discount,0);
  await cmd('execute',{id:o.id});const c=(await claims(o.id))[0];assert.equal(+c.total,360);assert.equal(+c.amount,180);
  const due=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:addD(1)})).invoices.find(i=>i.order_id===o.id);assert.equal(+due.due,180,'the patient pays the rest');
  assert.equal(+(await ords(b))[0].doctor_fee,72,'doctor share: 20 % of 360, the claimed part included');
  // odd split: the claim stays exact to the piastre
  const p3=await pat(),b3=await book(p3,SESS,{...L,payer_doc_no:'Z-77',payer_total:'700',payer_claim:'233.33'});await cmd('arrive',{id:b3});const o3=(await ords(b3))[0];await cmd('execute',{id:o3.id});assert.equal(+(await claims(o3.id))[0].amount,233.33);
  // cancelled booking → its number is free again
  const p4=await pat(),b4=await book(p4,CONS,{...L,payer_doc_no:'Q-5'});await cmd('cancel',{id:b4,reason:'تجربة'});await book(p4,CONS,{...L,payer_doc_no:'Q-5'});}
 // ---------- (ج) coupon 100 = 10 + 90, consultation only
 {const C={payer_kind:'contract',payer_mode:'coupon',payer_entity_id:INS,payer_doc_no:'CP-1',payer_claim:'10'};const p=await pat();
  await assert.rejects(()=>book(p,SESS,C),/للكشف بس/);await assert.rejects(()=>book(p,CONS2,{...C,payer_claim:'150'}),/أكبر من سعر الكشف/);
  const b=await book(p,CONS2,C);await cmd('arrive',{id:b});const o=(await ords(b))[0];await cmd('execute',{id:o.id});const c=(await claims(o.id))[0];assert.equal(+c.total,100);assert.equal(+c.amount,10);}
 // ---------- booked: letter → direct → cash leaves nothing behind
 {const p=await pat(),b=await book(p,CONS,{...L,payer_doc_no:'S-1'});await cmd('set_payer',{id:b,...D});let a=await ap(b);assert.deepEqual([a.payer_mode,a.payer_contract_id,+a.discount_percent],['direct',null,30]);
  assert.equal((await owner('select count(*)::int n from clinic_reception.entity_letters where appointment_id=$1 and dropped_at is null',[b]))[0].n,0);
  await cmd('set_payer',{id:b,payer_kind:'cash'});a=await ap(b);assert.deepEqual([a.payer_kind,a.payer_mode,a.payer_entity_id,a.discount_kind],['cash',null,null,null]);
  await cmd('arrive',{id:b});assert.equal(+(await ords(b))[0].discount,0);}
 // ---------- after arrival (order_payer): cash visit → direct; another → letter; replay answers the same; then no second discount
 {const p=await pat(),b=await book(p,CONS);await cmd('arrive',{id:b});let o=(await ords(b))[0];const t=randomUUID(),pl={order_id:o.id,...D};
  const r=await cmd('order_payer',pl,t);assert.equal(+r.patient_share,350);assert.deepEqual(await cmd('order_payer',pl,t),r);o=(await ords(b))[0];assert.equal(+o.discount,30);assert.equal((await ap(b)).payer_mode,'direct');
  await assert.rejects(()=>cmd('order_payer',{order_id:o.id,...L,payer_doc_no:'N-1'}),/عليها خصم/);await assert.rejects(()=>cmd('order_payer',{order_id:o.id,...D,payer_entity_id:CLUB}),/خصم/);
  const p2=await pat(),b2=await book(p2,SESS);await cmd('arrive',{id:b2});o=(await ords(b2))[0];const r2=await cmd('order_payer',{order_id:o.id,...L,payer_doc_no:'N-2'});assert.equal(+r2.patient_share,180);assert.equal(+(await ords(b2))[0].price,360);
  await assert.rejects(()=>cmd('order_payer',{order_id:o.id,...D}),/مطالبة/);
  const p3=await pat(),b3=await book(p3,CONS);await cmd('arrive',{id:b3});o=(await ords(b3))[0];await cmd('order_payer',{order_id:o.id,payer_kind:'union',payer_mode:'entity_cash',payer_entity_id:AMIS,payer_member_no:'T-1'});assert.equal(+(await ords(b3))[0].discount,50);}
 // ---------- the older calls behave as before while entities have kinds
 {await db.exec('reset role');await db.query("insert into storage.objects values('booking-discount-cards',$1)",['u/'+w+'/c.jpg']);await as(cur);
  const p=await pat(),b=await book(p,CONS,{payer_kind:'union',payer_union:'',payer_union_other:'نادي قديم تجربة',payer_card_no:'C-1',payer_card_expiry:'2030-01-01',payer_card_path:'u/'+w+'/c.jpg'});const a=await ap(b);assert.deepEqual([a.discount_kind,a.payer_mode],['syndicate',null]);}
 // ---------- management
 const kinds=async()=>(await db.query('select public.contracting_entity_kinds() v')).rows[0].v,kc=async(a,p)=>(await db.query('select public.contracting_entity_kinds_command($1,$2) v',[a,p])).rows[0].v;
 await assert.rejects(()=>kinds(),/لإدارة التعاقدات/);await assert.rejects(()=>kc('save_discount',{}),/لإدارة التعاقدات/);
 await db.exec('reset role');for(const [i,r] of [[4,'contract_manager'],[5,'financial_manager'],[6,'general_manager']])await db.query('insert into admins(id,role,active) values($1,$2,true)',[id(i),r]);
 await be(4);const N={name:'نقابة جديدة تجربة',type:'union',percent:'30',from:today,to:addD(365),excluded:['SES']};
 await assert.rejects(()=>kc('save_discount',{...N,percent:'60'}),/أقصى نسبة/);
 let r=await kc('save_discount',N);assert.equal(r.status,'pending');await assert.rejects(()=>kc('save_discount',N),/متسجلة قبل كده/);
 const tid=async(e)=>(await kinds()).entities.find(x=>x.id===e).terms.find(t=>t.status==='pending');
 let t=await tid(r.entity_id);assert.equal(t.can_decide,false);await assert.rejects(()=>kc('approve',{term_id:t.id}),/الاعتماد للمدير المالي/);
 const r4=await kc('save_discount',{...N,name:'شامل تجربة',type:'center',percent:'40'}),t4=await tid(r4.entity_id);
 await be(5);assert.equal((await tid(r.entity_id)).can_decide,true);await kc('approve',{term_id:t.id});
 await assert.rejects(()=>kc('approve',{term_id:t4.id}),/للمدير العام/);await assert.rejects(()=>kc('save_discount',{...N,name:'س تجربة'}),/لإدارة التعاقدات/);
 await be(6);await kc('approve',{term_id:t4.id});
 await kc('close',{id:r.entity_id});await kc('reopen',{id:r.entity_id});r=await kc('save_discount',{id:r.entity_id,percent:'20',from:today});assert.equal(r.status,'active');
 await be(3);o1=await opt(CONS);assert.equal(+by(o1,r4.entity_id).percent,40);assert.equal(+by(o1,r.entity_id).percent,20);
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/مينفعش رجوع/);await db.exec('rollback');
 console.log('PASS entity kinds: direct / card / entity cash (50/30) / letter 360=180+180 / coupon 100=10+90, one-time numbers, expiry, refusals, after arrival, management + approvals, exact rollback');
}catch(e){console.error('FAIL',e.message,e.where||'',(e.internalQuery||'').slice(0,1500),e.position||'',e.stack);process.exit(1);}
process.exit(0);})();
