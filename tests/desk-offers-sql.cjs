// ci:fast
// 20261220130000 «العروض» (owner 2026-12-20, mockup docs/ui-references/mockups/2026-12-20-offers-tab/). PGlite on the real reception functions,
// the real discount chain and the real New-Year migration (20261219500000), then this migration. Checks: the New-Year chip becomes a fixed 50 %
// offer (a booking made with the chip before keeps its percent); the New-Year price list becomes an offer (dental 25 %, others 50 %, the list's
// services minus the chip's departments); the percent is the offer's (the client's is ignored); scope by department / doctor / service code,
// excluded codes and the exclusion patterns; patients all / N visits / visited a department; the visit day; ended offers; contract payer /
// package / exceptional refused; an OFFER-priced line swaps to the base price (never both); «نفس خصم الزيارة» never copies it; the picker
// (offers_for), the list (offers_list) and manage (create / end: super admin yes, reception no); the exact rollback. Fake names / numbers only.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const NY=fs.readFileSync('supabase/migrations/20261219500000_new_year_derm_discount.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261220130000_desk_offers.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261220130000_desk_offers.rollback.sql','utf8');
const LIVE=fs.existsSync('tests/desk-offers-live-rollback.sql')?fs.readFileSync('tests/desk-offers-live-rollback.sql','utf8'):null;
if(LIVE){assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\nset local lock_timeout = \'5s\';\n')[1].split('\nnotify pgrst')[0],'live dry-run body == migration body');
 assert.match(LIVE.trim(),/rollback;$/);assert.doesNotMatch(LIVE,/cron\.job/i);assert.doesNotMatch(LIVE,/masa/i);}
assert.match(MIG,/set local lock_timeout = '5s'/);assert.match(MIG.trim(),/perform public\.ro_wall_attach\(\); end if; end \$\$;$/);
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
try{
 const w=await rpc('clinic_reception_bootstrap'),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const addD=(d,n)=>new Date(Date.parse(d)+n*86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 const owner=async(sql,a)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(3);return r;};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=s.providers[0].id;
 await db.exec('reset role');
 await db.exec(`alter table admins add column if not exists name text;update admins set name='موظفة استقبال' where role='reception';update admins set name='سوبر أدمن' where role='super_admin';
  update clinic_reception.providers set department='الجلدية والتجميل' where id='${provider}';
  insert into clinic_reception.settings(id) values(true) on conflict do nothing;update clinic_reception.settings set live_enabled=true,cutover_at=now() where id;update clinic_reception.workspaces set mode='live' where id='${w}';`);
 await as(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 const mkSvc=async(code,name,dept,price)=>(await cmd('service',{code,name,department:dept,price,minutes:15,bom:[]})).id;
 const PEEL=await mkSvc('PEEL','جلسة تقشير كيميائي','الجلدية والتجميل',1200),BODY=await mkSvc('BODY','جلسة نحت','نحت وتنسيق القوام',2000),
   ER=await mkSvc('ERD','كشف طوارئ جلدية','الجلدية والتجميل',500),SURG=await mkSvc('SURG','جراحة إزالة شامة','جلديه وتجميل',3000),
   CHEMO=await mkSvc('CHM','جلسة علاج كيماوي موضعي','الجلدية والتجميل',900),REP=await mkSvc('REP','تقرير طبي جلدية','الجلدية والتجميل',200),
   ENT=await mkSvc('ENT','كشف أنف وأذن','أنف وأذن',350),CAND=await mkSvc('CAND','ليزر كانديلا — الإبط','الجلدية والتجميل',1000),CAND2=await mkSvc('CAND2','ليزر كانديلا — الذراع','الجلدية والتجميل',1000);
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'PEEL',rate:20,deduct_material_cost:false,from:addD(today,-1),to:'2030-01-01',reference:'AG-NY'})).id;
 await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});
 // one provider per other department (a clone of the first, department changed)
 const provs={'الجلدية والتجميل':provider};
 for(const dp of ['نحت وتنسيق القوام','أنف وأذن','جلديه وتجميل']){await db.exec('reset role');
  provs[dp]=(await db.query("insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers,to_jsonb(p)||jsonb_build_object('id',gen_random_uuid(),'department',$2::text,'name',p.name||' '||$2::text))).* from clinic_reception.providers p where p.id=$1 returning id",[provider,dp])).rows[0].id;
  await as(1);await cmd('availability',{provider_id:provs[dp],starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});}
 // live-shaped prerequisites the chain lacks (each only if absent)
 await db.exec('reset role');
 await db.exec(fs.readFileSync('supabase/migrations/20261123130000_visit_discount_all_services.sql','utf8'));
 await db.exec("alter table clinic_reception.services add column if not exists pricing_evidence jsonb, add column if not exists pricing_service_id uuid, add column if not exists is_home boolean not null default false");
 await db.exec(fs.readFileSync('supabase/migrations/20261123200000_offer_no_other_discount.sql','utf8'));
 await db.exec("alter table public.patients add column if not exists phone text; create schema if not exists clinic_people; create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null,full_name text not null,phone text not null default '',status text not null default 'active',end_date date);");
 await db.exec(fs.readFileSync('supabase/migrations/20261126170000_staff_discount.sql','utf8'));
 await db.exec(fs.readFileSync('supabase/migrations/20261126190000_vezeeta_sms_proof.sql','utf8'));
 await db.exec(fs.readFileSync('supabase/migrations/20261203100000_vezeeta_sms_only.sql','utf8'));
 await db.exec(`create table if not exists public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true);
  create table if not exists public.pricing_supplies(id uuid primary key default gen_random_uuid(),name text,package_price numeric,units_per_package numeric,active boolean default true);
  create function public.default_branch_id() returns uuid language sql stable as $$select '00000000-0000-4000-8000-000000000002'::uuid$$;
  alter table clinic_reception.appointments add column if not exists payer_kind text;
  create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),order_id uuid,status text);
  create function public.clinic_reception_invoice_print(p_workspace uuid,p_visit uuid) returns jsonb language sql stable security definer as $$select jsonb_build_object('visit',p_visit,'lines','[]'::jsonb)$$;
  grant execute on function public.clinic_reception_invoice_print(uuid,uuid) to authenticated;`);
 // the Candela offer services: priced by an offer list (1000), base 1500 from the pricing row
 const ps=(await db.query("insert into public.pricing_services(name,category,base_price) values('ليزر كانديلا','ليزر',1500) returning id")).rows[0].id;
 await db.query(`update clinic_reception.services set pricing_evidence='{"source":"offer","price":1000,"reason":"عرض: نبضات ديسمبر","list_id":"00000000-0000-4000-8000-0000000000aa"}',pricing_service_id=$1 where id in ($2,$3)`,[ps,CAND,CAND2]); // more departments for the list offer (dental 25 %, lab 50 %) + one provider each
 await as(1);
 const DENT=await mkSvc('DENT','حشو عصب','الاسنان',1000),LAB=await mkSvc('LAB','صورة دم كاملة','التحاليل',300),LAB2=await mkSvc('LAB2','وظائف كبد','التحاليل',400);
 for(const dp of ['الاسنان','التحاليل']){await db.exec('reset role');
  provs[dp]=(await db.query("insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers,to_jsonb(p)||jsonb_build_object('id',gen_random_uuid(),'department',$2::text,'name',p.name||' '||$2::text))).* from clinic_reception.providers p where p.id=$1 returning id",[provider,dp])).rows[0].id;
  await as(1);await cmd('availability',{provider_id:provs[dp],starts_at:today+'T00:00:00Z',ends_at:today+'T23:30:00Z'});}
 await db.exec('reset role');
 // the New-Year price list a1502b18 (stand-in tables when absent): ENT, DENT, LAB, BODY (BODY is in the chip's departments → left out)
 await db.exec(`create schema if not exists clinic_prices;
  create table if not exists clinic_prices.lists(id uuid primary key,name text,list_kind text,status text,valid_from date,valid_to date);
  create table if not exists clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid,service_id uuid);
  insert into clinic_prices.lists values('a1502b18-c42d-4659-a75f-62c68f041b3e','عرض خصومات رأس السنة','offer','active','2026-12-19','2027-01-15');`);
 for(const [svc,nm,base] of [[ENT,'كشف أنف وأذن',350],[DENT,'حشو عصب',1000],[LAB,'صورة دم كاملة',300],[BODY,'جلسة نحت',2000]]){
  const pid=(await db.query("insert into public.pricing_services(name,category,base_price) values($1,'x',$2) returning id",[nm,base])).rows[0].id;
  await db.query("update clinic_reception.services set pricing_service_id=$1 where id=$2",[pid,svc]);
  await db.query("insert into clinic_prices.items(list_id,service_id) values('a1502b18-c42d-4659-a75f-62c68f041b3e',$1)",[pid]);}
 // live 2026-12-20: 12 chip-department codes also had an INACTIVE duplicate in another department on the list → never in scope
 {const pid=(await db.query("insert into public.pricing_services(name,category,base_price) values('جلسة نحت (قديمة)','x',2000) returning id")).rows[0].id;
  await db.query("insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(s) || jsonb_build_object('id', gen_random_uuid(), 'department', 'التغذية والتخسيس', 'active', false, 'version', coalesce(s.version, 1) + 1, 'pricing_service_id', $1::uuid))).* from clinic_reception.services s where s.id=$2",[pid,BODY]);
  await db.query("insert into clinic_prices.items(list_id,service_id) values('a1502b18-c42d-4659-a75f-62c68f041b3e',$1)",[pid]);}
 // the New-Year migration (live: applied 2026-12-20)
 await db.exec(NY);
 const win=async(code,from,to)=>{await db.exec('reset role');await db.query("update clinic_reception.desk_discount_campaigns set valid_from=$2,valid_to=$3 where code=$1",[code,from,to]);await as(3);};
 await win('new_year_2027',addD(today,-3),addD(today,20));await db.exec('reset role');
 await db.exec("update clinic_prices.lists set valid_from='"+addD(today,-3)+"',valid_to='"+addD(today,20)+"'");
 await as(3);
 const mk=async n=>(await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,$2,$3,$4,$5) returning id",[w,'OF'+n,'مريض تجربة '+n,'0100000091'+String(n).padStart(2,'0'),id(1)]))[0].id;
 const P=[];for(let i=1;i<=16;i++)P.push(await mk(i));
 let slot=30;const next=()=>{slot+=15;return today+'T'+String(Math.floor(slot/60)).padStart(2,'0')+':'+String(slot%60).padStart(2,'0')+':00Z';};
 const DEPT={[BODY]:'نحت وتنسيق القوام',[ENT]:'أنف وأذن',[SURG]:'جلديه وتجميل',[DENT]:'الاسنان',[LAB]:'التحاليل',[LAB2]:'التحاليل'};
 const book=(p,svc,extra={})=>cmd('book',{patient_id:p,provider_id:provs[DEPT[svc]||'الجلدية والتجميل'],service_id:svc,starts_at:next(),same_day_ok:true,...extra});
 const ordOf=async ap=>(await owner("select o.* from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id where v.appointment_id=$1 order by o.created_at",[ap]));
 const apOf=async ap=>(await owner("select discount_kind,discount_percent,discount_campaign,discount_label,discount_reason from clinic_reception.appointments where id=$1",[ap]))[0];
 // a booking made with the chip BEFORE the migration (40 %)
 const bPre=(await book(P[0],PEEL,{discount_kind:'new_year',discount_percent:'40'})).id;
 await db.exec('reset role');
 const sig=async()=>(await db.query(`select (select string_agg(p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),',' order by p.proname,p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','public') and (p.proname like '%discount%' or p.proname like 'new_year%' or p.proname like 'desk_%' or p.proname like 'clinic_reception_offers%')) f,
   (select string_agg(conrelid::regclass||':'||conname||':'||md5(pg_get_constraintdef(oid)),',' order by conrelid::regclass::text,conname) from pg_constraint where conrelid in ('clinic_reception.appointments'::regclass,'clinic_reception.desk_discount_campaigns'::regclass) and conname<>'appointments_package_id_fkey') c,
   (select string_agg(attname,',' order by attnum) from pg_attribute where attrelid='clinic_reception.desk_discount_campaigns'::regclass and attnum>0 and not attisdropped) cols,
   (select md5(string_agg(to_jsonb(x)::text,'|' order by code)) from clinic_reception.desk_discount_campaigns x) rows_`)).rows[0];
 const before=await sig();
 // ---------- the LIVE dry-run file itself (on this live-shaped schema; nothing kept) ----------
 if(LIVE){await db.exec(`alter table admins add column if not exists user_id uuid, add column if not exists email text, add column if not exists name text, alter column id set default gen_random_uuid(), add column if not exists created_at timestamptz not null default now();update admins set user_id=gen_random_uuid() where user_id is null;
   create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
   create or replace function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from admins where id=my_admin_id() and role=r)$$;`);
  await db.query("select set_config('test.admin','',false)");
  const res=await db.exec(LIVE);const tbl=res.filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop();
  assert.ok(tbl,'the live file prints its checks');const rows=tbl.rows;
  const bad=rows.filter(r=>r.ok!==true);if(bad.length)console.log(rows);assert.deepEqual(bad,[],'every live dry-run check true');
  assert.ok(rows.length>=15,'live checks printed');
  assert.deepEqual(await sig(),before,'the live file rolls back (nothing kept)');
  await db.query("select set_config('test.admin',$1,false)",[id(1)]);}
 // ---------- the migration ----------
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 let camp=Object.fromEntries((await db.query("select * from clinic_reception.desk_discount_campaigns")).rows.map(r=>[r.code,r]));
 assert.equal(camp.new_year_2027.discount_kind,'offer');assert.equal(+camp.new_year_2027.offer_percent,50);
 assert.deepEqual(camp.new_year_2027.department_names,['الجلدية والتجميل','جلديه وتجميل','نحت وتنسيق القوام']);
 const L=camp.new_year_2027_list;assert.ok(L,'the list became an offer');assert.equal(+L.offer_percent,50);assert.equal(+L.dept_percents['الاسنان'],25);
 assert.deepEqual([...L.scope_service_codes].sort(),['DENT','ENT','LAB'],'the ACTIVE list services by code, minus the chip departments (BODY, also its inactive duplicate in another department)');
 assert.deepEqual(L.excluded_specialty_patterns,camp.new_year_2027.excluded_specialty_patterns);assert.equal(L.may_replace_offer,true);
 assert.equal((await db.query("select status from clinic_prices.lists where id='a1502b18-c42d-4659-a75f-62c68f041b3e'")).rows[0].status,'active','the list itself is not touched');
 assert.equal((await db.query("select relrowsecurity r from pg_class where oid='clinic_reception.offer_saved_defs'::regclass")).rows[0].r,true);
 // the chip booking made before keeps 40 and is now an offer booking
 await as(3);let a=await apOf(bPre);assert.equal(a.discount_kind,'offer');assert.equal(+a.discount_percent,40);assert.equal(a.discount_campaign,'new_year_2027');
 await cmd('arrive',{id:bPre});let o=(await ordOf(bPre))[0];assert.equal(+o.discount,40,'the chip booking keeps its percent');assert.equal(o.discount_campaign,'new_year_2027');
 // the old kind is gone (no 'new_year' campaign any more)
 await assert.rejects(()=>book(P[1],PEEL,{discount_kind:'new_year',discount_percent:'30'}),/خصم رأس السنة للجلدية والتجميل فقط/);
 // ---------- booking with an offer: the offer's percent (the client's ignored), label, arrival, approved ----------
 const off=(code,extra={})=>({discount_kind:'offer',discount_campaign:code,...extra});
 const b1=(await book(P[1],PEEL,off('new_year_2027',{discount_percent:'10'}))).id;
 a=await apOf(b1);assert.equal(a.discount_kind,'offer');assert.equal(+a.discount_percent,50);assert.equal(a.discount_label,'عرض رأس السنة — الجلدية والتجميل 50٪');
 await cmd('arrive',{id:b1});o=(await ordOf(b1))[0];assert.equal(+o.discount,50);assert.equal(o.discount_label,'عرض رأس السنة — الجلدية والتجميل 50٪');
 let dr=(await owner("select status,reason,percent from clinic_reception.discount_requests where order_id=$1",[o.id]))[0];assert.equal(dr.status,'approved');assert.equal(dr.reason,'خصم الحجز: عرض رأس السنة — الجلدية والتجميل 50٪');
 await assert.rejects(()=>cmd('order_discount',{order_id:o.id,discount_kind:'special',discount_percent:'10',discount_reason:'تجربة'}),/عليه خصم عرض|عليها خصم بالفعل|عليه خصم/);
 // list offer: ENT 50, DENT 25, LAB 50; chip refused on ENT (scope); list refused on PEEL (scope); excluded refused
 const b2=(await book(P[2],ENT,off('new_year_2027_list'))).id;assert.equal(+(await apOf(b2)).discount_percent,50);
 const b3=(await book(P[3],DENT,off('new_year_2027_list'))).id;a=await apOf(b3);assert.equal(+a.discount_percent,25);assert.equal(a.discount_label,'عرض رأس السنة 25٪');
 await cmd('arrive',{id:b3});assert.equal(+(await ordOf(b3))[0].discount,25);
 await assert.rejects(()=>book(P[4],ENT,off('new_year_2027')),/العرض ده مش على الخدمة دي/);
 await assert.rejects(()=>book(P[4],PEEL,off('new_year_2027_list')),/العرض ده مش على الخدمة دي/);
 await assert.rejects(()=>book(P[4],ER,off('new_year_2027')),/الخدمة دي مستثناة من العرض/);
 await assert.rejects(()=>book(P[4],PEEL,off('nope')),/العرض ده مش موجود/);
 await assert.rejects(()=>book(P[4],PEEL,{discount_kind:'offer'}),/اختار العرض/);
 // payer / package / exceptional
 const b5=(await book(P[5],PEEL)).id;await owner("update clinic_reception.appointments set payer_kind='contract' where id=$1",[b5]);
 await assert.rejects(()=>cmd('booking_discount',{id:b5,...off('new_year_2027')}),/العروض للكاش بس/);
 await owner("update clinic_reception.appointments set payer_kind='cash' where id=$1",[b5]);await cmd('booking_discount',{id:b5,...off('new_year_2027')});
 await assert.rejects(()=>owner("update clinic_reception.appointments set payer_kind='union' where id=$1",[b5]),/العروض للكاش بس/);
 await owner("alter table clinic_reception.appointments drop constraint if exists appointments_package_id_fkey");
 await assert.rejects(()=>owner("update clinic_reception.appointments set package_id=gen_random_uuid() where id=$1",[b5]),/مينفعش عليه عرض/);
 const b6=(await book(P[6],PEEL)).id;await cmd('arrive',{id:b6});const o6=(await ordOf(b6))[0];
 await owner("insert into clinic_reception.line_reliefs(order_id,status) values($1,'approved')",[o6.id]);
 await assert.rejects(()=>cmd('order_discount',{order_id:o6.id,...off('new_year_2027')}),/خصم استثنائي/);
 await owner("delete from clinic_reception.line_reliefs where order_id=$1",[o6.id]);
 // the visit side («خصم على الزيارة») with an offer
 const r6=await cmd('order_discount',{order_id:o6.id,...off('new_year_2027',{discount_percent:'5'})});assert.equal(r6.status,'approved');assert.equal(+r6.percent,50);assert.equal(+r6.net,600);
 assert.equal(+(await ordOf(b6))[0].discount,50);
 // «نفس خصم الزيارة» / a later service never copy an offer
 const v6=(await owner("select id from clinic_reception.visits where appointment_id=$1",[b6]))[0].id;
 await owner("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,status,created_by) values($1,$2,$3,$4,350,'{\"code\":\"ENT\",\"name\":\"كشف أنف وأذن\"}','ordered',$5)",[w,v6,ENT,provider,id(3)]);
 await cmd('visit_same_discount',{visit_id:v6}).catch(()=>{});
 assert.equal(+(await owner("select discount from clinic_reception.orders where visit_id=$1 and service_id=$2",[v6,ENT]))[0].discount,0,'an offer is never copied');
 // an OFFER-priced line (Candela 1000, base 1500): the chip offer swaps to base − 50 % (never both); nothing chosen → offer price
 const b7=(await book(P[7],CAND,off('new_year_2027'))).id;await cmd('arrive',{id:b7});o=(await ordOf(b7))[0];
 assert.equal(+o.price,1500);assert.equal(+o.discount,50);assert.equal(o.snapshot.pricing_evidence.source,'base');
 const b8=(await book(P[8],CAND)).id;await cmd('arrive',{id:b8});o=(await ordOf(b8))[0];assert.equal(+o.price,1000);assert.equal(+o.discount,0);
 // ---------- the picker ----------
 const forr=(svc,prov,pat)=>rpc('clinic_reception_offers_for',{p_workspace:w,p_service:svc,p_provider:prov,p_patient:pat,p_day:today});
 let f=await forr(PEEL,provider,P[9]);assert.deepEqual(f.offers.map(x=>x.code),['new_year_2027']);assert.equal(+f.offers[0].net,600);assert.equal(f.visits,0);
 f=await forr(DENT,provs['الاسنان'],P[9]);assert.deepEqual(f.offers.map(x=>[x.code,+x.percent,+x.net]),[['new_year_2027_list',25,750]]);
 f=await forr(CAND,provider,P[9]);assert.equal(f.offer_price,true);assert.equal(+f.base_price,1500);assert.equal(+f.offers[0].net,750);assert.equal(f.offers[0].replaces_offer_price,true);
 f=await forr(ER,provider,P[9]);assert.deepEqual(f.offers,[]);
 // ---------- manage: reception refused; super admin creates / ends ----------
 const mg=(a,p)=>db.query("select public.clinic_reception_offers_manage($1,$2) r",[a,p]).then(r=>r.rows[0].r);
 await assert.rejects(()=>mg('create',{label:'عرض تجربة',percent:20,valid_from:today,valid_to:addD(today,5),departments:['التحاليل']}),/للسوبر أدمن والمدير العام والمدير المالي بس/);
 await assert.rejects(()=>db.query("select public.clinic_reception_offers_list() r"),/لموظفين الاستقبال والإدارة/);
 let lst=(await db.query("select public.clinic_reception_offers_list($1) r",[w])).rows[0].r;assert.equal(lst.can_manage,false);assert.ok(lst.offers.length===2);
 await as(1);
 for(const [p,re] of [[{label:'ع',percent:20,valid_from:today,valid_to:today,departments:['التحاليل']},/اسم العرض/],
   [{label:'عرض تجربة',percent:0,valid_from:today,valid_to:today,departments:['التحاليل']},/نسبة الخصم/],[{label:'عرض تجربة',percent:101,valid_from:today,valid_to:today,departments:['التحاليل']},/نسبة الخصم/],
   [{label:'عرض تجربة',percent:20,valid_from:today,valid_to:addD(today,-1),departments:['التحاليل']},/راجع الفترة/],[{label:'عرض تجربة',percent:20,valid_from:addD(today,-9),valid_to:addD(today,-1),departments:['التحاليل']},/الفترة خلصت/],
   [{label:'عرض تجربة',percent:20,valid_from:today,valid_to:today},/اختار الخدمات/],[{label:'عرض تجربة',percent:20,valid_from:today,valid_to:today,departments:['قسم مش موجود']},/قسم مش موجود/],
   [{label:'عرض تجربة',percent:20,valid_from:today,valid_to:today,service_codes:['NOPE']},/خدمة مش موجودة/],[{label:'عرض تجربة',percent:20,valid_from:today,valid_to:today,departments:['التحاليل'],segment:'min_visits'},/عدد الزيارات/],
   [{label:'عرض تجربة',percent:20,valid_from:today,valid_to:today,departments:['التحاليل'],dept_percents:{'التحاليل':150}},/نسبة القسم/]])
  await assert.rejects(()=>mg('create',p),re,JSON.stringify(p));
 const o1=await mg('create',{label:'عرض عملاء الزيارات',description:'خصم للمرضى اللي زاروا مرتين',percent:20,valid_from:today,valid_to:addD(today,10),departments:['التحاليل'],excluded_codes:['LAB2'],segment:'min_visits',segment_min_visits:2});
 assert.equal(o1.status,'active');assert.equal(+o1.percent,20);assert.equal(o1.created_by,'سوبر أدمن');assert.deepEqual(o1.excluded.map(x=>x.code),['LAB2']);
 const o2=await mg('create',{label:'اليوم العالمي للسكر',percent:30,valid_from:today,valid_to:addD(today,3),providers:[provs['أنف وأذن']],service_codes:['DENT'],segment:'visited_department',segment_department:'التحاليل'});
 const o3=await mg('create',{label:'عرض قادم',percent:15,valid_from:addD(today,5),valid_to:addD(today,9),departments:['الاسنان']});assert.equal(o3.status,'upcoming');
 await as(3);
 // min visits: 0 visits → not in the picker, booking refused; 2 earlier visits → 20 %; the excluded code refused
 assert.deepEqual((await forr(LAB,provs['التحاليل'],P[10])).offers.map(x=>x.code),['new_year_2027_list']);
 await assert.rejects(()=>book(P[10],LAB,off(o1.code)),/المريض مش من المرضى اللي عليهم العرض/);
 const past=async(p,svc,days)=>{const b=(await book(p,svc)).id;await cmd('arrive',{id:b});await owner("update clinic_reception.visits set opened_at=opened_at-($2||' days')::interval where appointment_id=$1",[b,String(days)]);return b;};
 await past(P[11],LAB,30);await past(P[11],ENT,10);
 f=await forr(LAB,provs['التحاليل'],P[11]);assert.equal(f.visits,2);assert.deepEqual(f.offers.map(x=>x.code).sort(),['new_year_2027_list',o1.code].sort());
 const b9=(await book(P[11],LAB,off(o1.code))).id;assert.equal(+(await apOf(b9)).discount_percent,20);
 await assert.rejects(()=>book(P[11],LAB2,off(o1.code)),/مستثناة/);
 // visited a department + a doctor's services (the line's provider) + a service code
 await assert.rejects(()=>book(P[12],ENT,off(o2.code)),/المريض مش من المرضى/);
 await past(P[12],LAB,5);
 const b10=(await book(P[12],ENT,off(o2.code))).id;assert.equal(+(await apOf(b10)).discount_percent,30,'a doctor\'s services');
 const b11=(await book(P[12],DENT,off(o2.code))).id;assert.equal(+(await apOf(b11)).discount_percent,30,'a service code');
 await assert.rejects(()=>book(P[12],PEEL,off(o2.code)),/مش على الخدمة دي/);
 // upcoming: not in the picker, refused for today
 await assert.rejects(()=>book(P[13],DENT,off(o3.code)),/مش شغال في يوم الزيارة/);
 // the visit day decides at arrival: a booking made in the window, the offer ended → arrival refused until removed
 const b12=(await book(P[14],LAB,off('new_year_2027_list'))).id;
 await as(1);const e=await mg('end',{code:'new_year_2027_list'});assert.equal(e.status,'ended');await assert.rejects(()=>mg('end',{code:'new_year_2027_list'}),/منتهي بالفعل/);
 await as(3);await assert.rejects(()=>cmd('arrive',{id:b12}),/العرض ده اتقفل — شيل العرض من الحجز/);
 await cmd('booking_discount',{id:b12,discount_kind:''});await cmd('arrive',{id:b12});assert.equal(+(await ordOf(b12))[0].discount,0);
 assert.ok(!(await forr(DENT,provs['الاسنان'],P[9])).offers.some(x=>x.code==='new_year_2027_list'),'ended → out of the picker');
 // the list: uses, statuses, can_manage; manager without a workspace
 await as(1);lst=(await db.query("select public.clinic_reception_offers_list() r")).rows[0].r;assert.equal(lst.can_manage,true);
 const byc=Object.fromEntries(lst.offers.map(x=>[x.code,x]));assert.equal(byc.new_year_2027.uses,4);assert.equal(byc.new_year_2027_list.status,'ended');assert.equal(byc[o3.code].status,'upcoming');
 assert.deepEqual(byc[o2.code].providers.map(x=>x.id),[provs['أنف وأذن']]);assert.deepEqual(byc[o2.code].services.map(x=>x.code),['DENT']);
 // the usage report and the invoice line work for an offer code (unchanged functions)
 const rep=(await db.query("select public.clinic_reception_report_campaign_discounts('new_year_2027') r")).rows[0].r;assert.equal(rep.count,4);
 // audit
 const au=await owner("select detail from clinic_reception.audit where action='desk_offer' order by id");assert.ok(au.length>=8);assert.ok(au.every(x=>+x.detail.percent>0&&x.detail.campaign));
 // switching an offer booking to «خاص» clears the campaign
 await as(3);await cmd('booking_discount',{id:b10,discount_kind:'special',discount_percent:'20',discount_reason:'تجربة'});
 a=await apOf(b10);assert.equal(a.discount_kind,'special');assert.equal(a.discount_campaign,null);
 // grants: the three public RPCs only; every helper private
 await db.exec('reset role');
 for(const f of ['clinic_reception_offers_list(uuid)','clinic_reception_offers_for(uuid,uuid,uuid,uuid,date)','clinic_reception_offers_manage(text,jsonb)']){
  assert.equal((await db.query("select has_function_privilege('authenticated','public."+f+"','execute') x")).rows[0].x,true,f);
  assert.equal((await db.query("select has_function_privilege('anon','public."+f+"','execute') x")).rows[0].x,false,f+' anon');}
 for(const f of (await db.query("select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='clinic_reception' and p.proname like 'desk_offer%'")).rows.map(r=>r.f))
  assert.equal((await db.query("select has_function_privilege('authenticated',$1,'execute') x",[f])).rows[0].x,false,f+' private');
 // ---------- 20261222130000: a service listed by code is not dropped by the name patterns — through the real booking and arrival ----------
 {await as(1);const XS=await mkSvc('XSURG','خلع جراحي ضرس عقل','الاسنان',2000);DEPT[XS]='الاسنان';const ox=await mg('create',{label:'عرض الخلع',percent:25,valid_from:today,valid_to:addD(today,3),service_codes:['XSURG']});
  await as(3);await assert.rejects(()=>book(P[9],XS,off(ox.code)),/الخدمة دي مستثناة من العرض/);
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261222130000_desk_offer_listed_codes.sql','utf8'));await as(3);
  assert.deepEqual((await forr(XS,provs['الاسنان'],P[9])).offers.map(x=>[x.code,+x.percent,+x.net]),[[ox.code,25,1500]],'in the picker');
  const bx=(await book(P[9],XS,off(ox.code))).id;await cmd('arrive',{id:bx});const lx=(await ordOf(bx))[0];assert.equal(+lx.price,2000);assert.equal(+lx.discount,25);assert.equal(lx.discount_campaign,ox.code);
  await assert.rejects(()=>book(P[9],ER,off('new_year_2027')),/الخدمة دي مستثناة من العرض/);
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261222130000_desk_offer_listed_codes.rollback.sql','utf8'));}
 // ---------- the exact rollback ----------
 const b13=(await (async()=>{await as(3);await past(P[15],LAB,3);await as(3);return book(P[15],DENT,off(o2.code));})()).id;await db.exec('reset role');
 await db.exec(RB);
 const after=await sig();
 assert.equal(after.f,before.f,'functions + grants restored');assert.equal(after.c,before.c,'constraints restored');assert.equal(after.cols,before.cols,'columns restored');
 assert.equal((await db.query("select count(*)::int n from clinic_reception.desk_discount_campaigns")).rows[0].n,1);
 assert.equal((await db.query("select discount_kind k,label_ar l from clinic_reception.desk_discount_campaigns")).rows[0].k,'new_year');
 assert.equal(after.rows_,before.rows_,'the chip row exactly as before');
 a=(await db.query("select discount_kind,discount_percent,discount_reason,discount_campaign from clinic_reception.appointments where id=$1",[b13])).rows[0];
 assert.equal(a.discount_kind,'special');assert.equal(+a.discount_percent,30);assert.equal(a.discount_reason,'اليوم العالمي للسكر 30٪');assert.equal(a.discount_campaign,null);
 assert.equal((await db.query("select count(*)::int n from clinic_reception.appointments where discount_kind='offer'")).rows[0].n,0);
 assert.equal((await db.query("select to_regclass('clinic_reception.offer_saved_defs') x")).rows[0].x,null);
 // after the rollback the chip works again as before (kind new_year)
 await as(3);const b14=(await book(P[13],PEEL,{discount_kind:'new_year',discount_percent:'30'})).id;assert.equal((await apOf(b14)).discount_kind,'new_year');
 console.log('PASS desk offers SQL: the chip → fixed 50 % offer (earlier booking keeps 40), the New-Year list → offer (dental 25 / others 50, by code, minus the chip departments, list untouched), offer percent only, scope dept / doctor / code − excluded − patterns, patients all / N visits / visited dept, visit day + ended at arrival, contract / package / exceptional refused, offer-priced swap, never copied, picker / list / manage (super admin yes, reception no), grants, exact rollback'+(LIVE?', live dry-run file all true and rolled back':''));
}catch(e){console.error(e.message,e.where||"",String(e.stack).split("\n").filter(l=>l.includes("desk-offers")).join(" | "));process.exitCode=1;}finally{await db.close();}})();
