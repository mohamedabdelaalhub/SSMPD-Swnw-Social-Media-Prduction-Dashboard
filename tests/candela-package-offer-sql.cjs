// ci:fast
// 20261220140000 «وايت فرايداي — كانديلا» package-price offer (owner 2026-12-20: option 1 «سعر باقة», 2026-12-20 → 2027-01-15, the 3 areas whose
// White Friday price is above today's list price left out). PGlite on the real reception functions (the real package_sell in
// service_operation), the New-Year migration and «العروض» (20261220130000), then this migration. Checks: 12 offer lines, list prices
// untouched; the picker (package_offers_for) by template; a sale with the offer → contract price, allocations and installments at the offer
// price, recorded + audited; without it → the list price; refused with orthodontic terms / another package / an unknown or ended offer /
// outside the period / when the offer is not below today's price; «العروض» lists it, reception cannot stop it, a manager can; the % form
// still works through the wrapper; the live dry-run file; the exact rollback. Fake names / numbers only.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const NY=fs.readFileSync('supabase/migrations/20261219500000_new_year_derm_discount.sql','utf8');
const DESK=fs.readFileSync('supabase/migrations/20261220130000_desk_offers.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261220140000_candela_package_offer.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261220140000_candela_package_offer.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/candela-package-offer-live-rollback.sql','utf8');
assert.equal(LIVE.split('-- >>> desk offers body >>>\n')[1].split('\n-- <<< desk offers body <<<')[0],DESK.split("\nbegin;\nset local lock_timeout = '5s';\n")[1].split('\ncommit;')[0],'the live file carries the current «العروض» body');
const body=t=>t.split('\nbegin;\nset local lock_timeout = \'5s\';\n')[1].split('\ncommit;')[0];
assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],body(MIG),'live dry-run body == migration body');
assert.equal(LIVE.split('-- >>> desk offers body >>>\n')[1].split('\n-- <<< desk offers body <<<')[0],body(DESK),'live dry-run prerequisite == the desk offers body');
assert.equal(LIVE.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live rollback block == rollback file');
assert.match(LIVE.trim(),/rollback;$/);assert.doesNotMatch(LIVE,/cron\.job/i);assert.doesNotMatch(LIVE,/masa/i);
assert.match(MIG,/set local lock_timeout = '5s'/);assert.match(MIG.trim(),/perform public\.ro_wall_attach\(\); end if; end \$\$;\ncommit;$/);
const AREAS=[['البطن',1180,1200],['البطن والضهر',2150,2100],['البكيني',480,500],['البكيني ولاين البكيني وتحت الإبط',750,900],['الجسم كامل بالبطن والضهر',6350,6500],
 ['الجسم كامل بدون البطن والضهر',4850,5000],['الرجلين بالكامل',2250,2100],['المؤخرة',1080,1100],['الموستاج',120,150],['الوجه',380,385],['الوجه والرقبة',620,600],
 ['اليدين بالكامل',1270,1300],['تحت الإبط',380,385],['نصف الرجلين',1270,1300],['نصف اليدين',980,1000]];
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
 // the New-Year migration (live: applied 2026-12-20)
 await db.exec(NY);
 const win=async(code,from,to)=>{await db.exec('reset role');await db.query("update clinic_reception.desk_discount_campaigns set valid_from=$2,valid_to=$3 where code=$1",[code,from,to]);await as(3);};
 await win('new_year_2027',addD(today,-3),addD(today,20));await db.exec('reset role');
 await db.exec("update clinic_prices.lists set valid_from='"+addD(today,-3)+"',valid_to='"+addD(today,20)+"'");
 await db.exec('reset role');
 // the Candela fixture: 15 pricing packages at today's list prices + their reception templates (3 visits of CAND), one other package
 await db.exec(`create table if not exists public.pricing_packages(id uuid primary key default gen_random_uuid(),name text,services_included jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true);
  alter table public.pricing_packages add column if not exists booking_fixed_price numeric(14,2);
  alter table clinic_reception.package_templates add column if not exists pricing_package_id uuid, add column if not exists variable_visits boolean not null default false, add column if not exists custom_patient_id uuid;`);
 const T={};let i=0;
 for(const [area,,list] of AREAS){i++;const pid=(await db.query("insert into public.pricing_packages(name,booking_fixed_price) values($1,$2) returning id",['ليزر كانديلا 3 جلسات — '+area,list])).rows[0].id;
  await as(1);T[area]=(await cmd('template',{code:'CAN'+i,name:'ليزر كانديلا 3 جلسات — '+area,price:list,visits:3,validity_days:180,terms:'3 جلسات',lines:[1,2,3].map(visit_no=>({visit_no,service_id:CAND,quantity:1}))})).id;
  await db.exec('reset role');await db.query("update clinic_reception.package_templates set pricing_package_id=$1 where id=$2",[pid,T[area]]);}
 await db.query("insert into public.pricing_packages(name,booking_fixed_price) values('ليزر كانديلا 3 جلسات — منطقة قديمة',999)").catch(()=>{});
 await db.exec("update public.pricing_packages set active=false where name like '%منطقة قديمة%'");
 await as(1);const OTHER=(await cmd('template',{code:'PEELX3',name:'باكج تقشير 3 جلسات',price:3000,visits:3,validity_days:90,terms:'3 جلسات',lines:[1,2,3].map(visit_no=>({visit_no,service_id:PEEL,quantity:1}))})).id;
 const mk=async n=>(await owner("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,$2,$3,$4,$5) returning id",[w,'CP'+n,'مريضة تجربة '+n,'0100000081'+String(n).padStart(2,'0'),id(1)]))[0].id;
 await as(3);const P=[];for(let k=1;k<=4;k++)P.push(await mk(k));
 await db.exec('reset role');
 const sig=async()=>(await db.query(`select (select string_agg(n.nspname||'.'||p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),',' order by n.nspname,p.proname,p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','public') and (p.proname in ('service_operation','offers_list_before_packages','offers_manage_before_packages') or p.proname like 'desk_%' or p.proname like 'clinic_reception_offers%' or p.proname like 'clinic_reception_package_offers%')) f,
   (select string_agg(conname||':'||md5(pg_get_constraintdef(oid)),',' order by conname) from pg_constraint where conrelid='clinic_reception.desk_discount_campaigns'::regclass) c,
   (select string_agg(tgname,',' order by tgname) from pg_trigger where tgrelid='clinic_reception.packages'::regclass and not tgisinternal) t,
   (select md5(string_agg(to_jsonb(x)::text,'|' order by code)) from clinic_reception.desk_discount_campaigns x) rows_,
   (select md5(string_agg(to_jsonb(x)::text,'|' order by id)) from public.pricing_packages x) pp,
   (select md5(string_agg(id::text||price,'|' order by id)) from clinic_reception.package_templates x) tp`)).rows[0];
 // ---------- the LIVE dry-run file: first while «العروض» is NOT applied (its body runs inside the file's transaction), then after it ----------
 await db.exec(`alter table admins add column if not exists user_id uuid, add column if not exists email text, add column if not exists name text, alter column id set default gen_random_uuid(), add column if not exists created_at timestamptz not null default now();update admins set user_id=gen_random_uuid() where user_id is null;
   create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
   create or replace function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from admins where id=my_admin_id() and role=r)$$;`);
 await db.query("select set_config('test.admin','',false)");
 const runLive=async(label,before)=>{const res=await db.exec(LIVE);const tbl=res.filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop();
  assert.ok(tbl,label+': the live file prints its checks');const rows=tbl.rows;const bad=rows.filter(r=>r.ok!==true);if(bad.length)console.log(rows);
  assert.deepEqual(bad,[],label+': every live dry-run check true');assert.ok(rows.length>=14,label+': live checks printed');
  assert.ok(rows.some(r=>r.chk.startsWith('00p')&&r.chk.includes(label==='before'?'applied in this transaction':'already live')),label+': prerequisite path');
  assert.deepEqual(await sig(),before,label+': the live file rolls back (nothing kept)');};
 const pre=await db.query("select to_regclass('clinic_reception.offer_saved_defs') x");assert.equal(pre.rows[0].x,null);
 const before0=(await db.query("select (select string_agg(n.nspname||'.'||p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),',' order by n.nspname,p.proname,p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','public')) f, (select md5(string_agg(to_jsonb(x)::text,'|' order by code)) from clinic_reception.desk_discount_campaigns x) r")).rows[0];
 await runLive('before',await sig());
 assert.deepEqual((await db.query("select (select string_agg(n.nspname||'.'||p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),',' order by n.nspname,p.proname,p.oid) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_reception','public')) f, (select md5(string_agg(to_jsonb(x)::text,'|' order by code)) from clinic_reception.desk_discount_campaigns x) r")).rows[0],before0,'before: nothing kept (desk offers included)');
 await db.exec(DESK);
 const before=await sig();
 await runLive('after',before);
 await db.query("select set_config('test.admin',$1,false)",[id(1)]);
 // ---------- the migration ----------
 await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const CODE='candela_white_friday_2026';
 // the live period starts 2026-12-20: put it around the test day (the period itself is checked from the file)
 assert.deepEqual((await db.query("select valid_from::text f,valid_to::text t,discount_kind k,branch_id::text b from clinic_reception.desk_discount_campaigns where code=$1",[CODE])).rows[0],
  {f:'2026-12-20',t:'2027-01-15',k:'package_price',b:'00000000-0000-4000-8000-000000000002'});
 await db.query("update clinic_reception.desk_discount_campaigns set valid_from=$2,valid_to=$3 where code=$1",[CODE,addD(today,-1),addD(today,10)]);
 const lines=(await db.query("select p.name,l.offer_price::numeric op,l.list_price::numeric lp from clinic_reception.desk_offer_packages l join public.pricing_packages p on p.id=l.pricing_package_id where l.campaign_code=$1",[CODE])).rows;
 assert.equal(lines.length,12,'12 areas');
 for(const [area,wf,list] of AREAS){const l=lines.find(x=>x.name.endsWith('— '+area));
  if(wf>=list)assert.equal(l,undefined,area+' (White Friday above the list) is left out');else{assert.ok(l,area);assert.equal(+l.op,wf);assert.equal(+l.lp,list);}}
 assert.equal((await db.query("select md5(string_agg(to_jsonb(x)::text,'|' order by id)) m from public.pricing_packages x")).rows[0].m,before.pp,'list prices untouched');
 // ---------- the picker ----------
 await as(3);
 let f=await rpc('clinic_reception_package_offers_for',{p_workspace:w,p_template:T['البطن'],p_patient:P[0]});
 assert.equal(+f.price,1200);assert.equal(f.offers.length,1);assert.equal(f.offers[0].code,CODE);assert.equal(+f.offers[0].offer_price,1180);assert.equal(+f.offers[0].saving,20);
 assert.equal(f.offers[0].label,'وايت فرايداي — كانديلا 3 جلسات');
 assert.equal((await rpc('clinic_reception_package_offers_for',{p_workspace:w,p_template:T['البطن والضهر']})).offers.length,0,'⚠ area: no offer');
 assert.equal((await rpc('clinic_reception_package_offers_for',{p_workspace:w,p_template:OTHER})).offers.length,0,'another package: no offer');
 // ---------- sales ----------
 const pkgOf=async id_=>(await owner("select k.contract_price::numeric cp,(select sum(allocated_value) from clinic_reception.entitlements e where e.package_id=k.id)::numeric alloc,(select coalesce(sum(amount),0) from clinic_reception.installments x where x.package_id=k.id)::numeric inst,(select offer_price::numeric from clinic_reception.desk_offer_package_sales s where s.package_id=k.id) sold from clinic_reception.packages k where k.id=$1",[id_]))[0];
 const sell=p=>cmd('package_sell',p);
 const k1=(await sell({patient_id:P[0],template_id:T['البطن'],offer:CODE})).id;
 let k=await pkgOf(k1);assert.equal(+k.cp,1180);assert.equal(+k.alloc,1180,'allocations follow the offer price');assert.equal(+k.sold,1180,'sale recorded');
 assert.equal((await owner("select count(*)::int n from clinic_reception.audit where action='desk_offer' and entity_id=$1 and detail->>'kind'='package_price'",[k1]))[0].n,1,'audited');
 const k2=(await sell({patient_id:P[1],template_id:T['البطن'],offer:''})).id;k=await pkgOf(k2);assert.equal(+k.cp,1200,'no offer → list price');assert.equal(k.sold,null);
 await assert.rejects(()=>sell({patient_id:P[2],template_id:T['الوجه'],offer:CODE,installments:[{due_on:addD(today,30),amount:385}]}),/إجمالي الأقساط/);
 const k3=(await sell({patient_id:P[2],template_id:T['الوجه'],offer:CODE,installments:[{due_on:addD(today,30),amount:180},{due_on:addD(today,60),amount:200}]})).id;
 k=await pkgOf(k3);assert.equal(+k.cp,380);assert.equal(+k.inst,380,'installments at the offer price');
 await assert.rejects(()=>sell({patient_id:P[3],template_id:T['الوجه'],offer:CODE,orthodontic_terms:{schedule:'visit'}}),/من غير جدول تقويم/);
 await assert.rejects(()=>sell({patient_id:P[3],template_id:OTHER,offer:CODE}),/مش على الباكج ده/);
 await assert.rejects(()=>sell({patient_id:P[3],template_id:T['البطن والضهر'],offer:CODE}),/مش على الباكج ده/);
 await assert.rejects(()=>sell({patient_id:P[3],template_id:T['البطن'],offer:'nope'}),/مش موجود/);
 // not below today's price → no offer, refused
 await owner("update clinic_reception.package_templates set price=480 where id=$1",[T['البكيني']]);
 assert.equal((await rpc('clinic_reception_package_offers_for',{p_workspace:w,p_template:T['البكيني']})).offers.length,0);
 await assert.rejects(()=>sell({patient_id:P[3],template_id:T['البكيني'],offer:CODE}),/مش أعلى من سعر العرض/);
 await owner("update clinic_reception.package_templates set price=500 where id=$1",[T['البكيني']]);
 // outside the period
 await db.exec('reset role');await db.query("update clinic_reception.desk_discount_campaigns set valid_from=$2,valid_to=$3 where code=$1",[CODE,addD(today,1),addD(today,10)]);await as(3);
 assert.equal((await rpc('clinic_reception_package_offers_for',{p_workspace:w,p_template:T['البطن']})).offers.length,0);
 await assert.rejects(()=>sell({patient_id:P[3],template_id:T['البطن'],offer:CODE}),/مش شغال النهارده/);
 await db.exec('reset role');await db.query("update clinic_reception.desk_discount_campaigns set valid_from=$2,valid_to=$3 where code=$1",[CODE,addD(today,-1),addD(today,10)]);await as(3);
 // ---------- «العروض» ----------
 let L=await rpc('clinic_reception_offers_list',{p_workspace:w});let o=L.offers.find(x=>x.code===CODE);
 assert.equal(L.can_manage,false);assert.ok(o);assert.equal(o.kind,'package_price');assert.equal(o.status,'active');assert.equal(o.package_count,12);assert.equal(o.uses,2);
 assert.equal(+o.packages.find(x=>x.name.endsWith('— البطن')).offer_price,1180);assert.ok(L.offers.some(x=>x.code==='new_year_2027'),'the % offers still listed');
 await assert.rejects(()=>rpc('clinic_reception_offers_manage',{p_action:'end',p:{code:CODE}}),/للسوبر أدمن/);
 await as(1);L=await rpc('clinic_reception_offers_list',{});assert.equal(L.can_manage,true);assert.ok(L.offers.some(x=>x.code===CODE));
 // the % form still works through the wrapper
 const made=await rpc('clinic_reception_offers_manage',{p_action:'create',p:{label:'عرض تجربة',percent:10,valid_from:today,valid_to:addD(today,5),departments:['الجلدية والتجميل']}});
 assert.equal(+made.percent,10);
 o=await rpc('clinic_reception_offers_manage',{p_action:'end',p:{code:CODE}});assert.equal(o.status,'ended');
 await assert.rejects(()=>rpc('clinic_reception_offers_manage',{p_action:'end',p:{code:CODE}}),/منتهي بالفعل/);
 await as(3);assert.equal((await rpc('clinic_reception_package_offers_for',{p_workspace:w,p_template:T['البطن']})).offers.length,0);
 await assert.rejects(()=>sell({patient_id:P[3],template_id:T['البطن'],offer:CODE}),/اتقفل/);
 // ---------- grants ----------
 await db.exec('reset role');
 const acl=async sig_=>(await db.query("select proacl::text a from pg_proc where oid=$1::regprocedure",[sig_])).rows[0].a;
 for(const s_ of ['clinic_reception.desk_package_offer_check(text,uuid,uuid,date)','clinic_reception.desk_package_offer_price(uuid,uuid,jsonb)','clinic_reception.offers_list_before_packages(uuid)','clinic_reception.offers_manage_before_packages(text,jsonb)'])
  assert.doesNotMatch(await acl(s_)||'',/authenticated=|anon=|[{,]=X/,s_+' private');
 for(const s_ of ['public.clinic_reception_package_offers_for(uuid,uuid,uuid)','public.clinic_reception_offers_list(uuid)','public.clinic_reception_offers_manage(text,jsonb)'])
  assert.match(await acl(s_),/authenticated=X/,s_+' for authenticated');
 // ---------- the exact rollback ----------
 await db.exec("delete from clinic_reception.desk_discount_campaigns where code=$$"+made.code+"$$");
 await db.query("update clinic_reception.desk_discount_campaigns set valid_from='2026-12-20',valid_to='2027-01-15',ended_at=null,ended_by=null where code=$1",[CODE]);
 await db.exec(RB);
 const after=await sig();
 assert.equal(after.f,before.f,'functions + grants restored (service_operation, «العروض» list / manage)');assert.equal(after.c,before.c,'constraints restored');
 assert.equal(after.t,before.t,'packages triggers restored');assert.equal(after.rows_,before.rows_,'campaign rows as before');assert.equal(after.pp,before.pp);
 assert.equal((await db.query("select to_regclass('clinic_reception.desk_offer_packages') x")).rows[0].x,null);
 const cpOf=async id_=>+(await owner("select contract_price from clinic_reception.packages where id=$1",[id_]))[0].contract_price;
 assert.equal(await cpOf(k1),1180,'a package sold at the offer keeps its contract price');
 await as(3);const k4=(await sell({patient_id:P[3],template_id:T['البطن']})).id;assert.equal(await cpOf(k4),1200,'after the rollback a sale is at the list price');
 console.log('PASS Candela package offer SQL: 12 areas (3 above the list left out), list prices untouched, picker by template, sale at the offer price (contract / allocations / installments) recorded + audited, no offer → list price, refused with orthodontic terms / another package / unknown / not below / outside the period / ended, «العروض» lists it + manager stops it (reception cannot), % form through the wrapper, grants, live dry-run file, exact rollback');
}catch(e){console.error(e.message,e.where||"",String(e.stack).split("\n").filter(l=>l.includes("candela")).join(" | "));process.exitCode=1;}finally{await db.close();}})();
