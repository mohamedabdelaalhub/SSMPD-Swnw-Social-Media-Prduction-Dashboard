// ci:fast
// 20270103440000 (DRAFT) cosmetic sessions: the file refuses without the answers; with trial answers: three services on every center list in force from the start day,
// the package from that day, once only; guards (start day, same name, a package that is not cheaper, no list); exact rollback, refused once booked or sold;
// the live dry-run carries the same body (only the line of the answers differs). PGlite with the touched tables at their real columns.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const N='20270103440000_cosmetic_sessions',MIG=fs.readFileSync(`supabase/migrations/${N}.sql`,'utf8'),RB=fs.readFileSync(`supabase/rollbacks/${N}.rollback.sql`,'utf8'),LIVE=fs.readFileSync('tests/cosmetic-sessions-live-rollback.sql','utf8');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0],LINE=/  answers constant jsonb := .*\n/;
assert(LIVE.includes(part(MIG,'body')+'\n$file$;'),'the live file tries the file as it is');assert.equal(part(LIVE,'body with trial answers').replace(LINE,''),part(MIG,'body').replace(LINE,''),'and the same body with trial answers');
assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
const SCHEMA=`create schema clinic_prices; create schema clinic_reception;
create table public.admins(id uuid primary key default gen_random_uuid(),name text,role text,active boolean default true,created_at timestamptz default now());
create function public.my_admin_id() returns uuid language sql stable as $$select null::uuid$$;
create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true,
  booking_enabled boolean default false,canonical_unit text default '',created_by uuid,booking_code text,booking_department text,booking_minutes int,booking_requires_device boolean default false);
create table public.pricing_packages(id uuid primary key default gen_random_uuid(),name text,services_included jsonb,profit_margin_percent numeric,active boolean,created_by uuid,booking_enabled boolean,booking_visits int,
  booking_validity_days int,booking_terms text,booking_fixed_price numeric,booking_min_first_percent numeric,booking_sell_from date);
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text,list_kind text default 'center',contract_id uuid,status text,deleted_at timestamptz,valid_from date default '2026-12-01',valid_to date default '2030-01-01');
create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid references clinic_prices.lists(id),service_id uuid references public.pricing_services(id),fixed_price numeric,notes text default '',unique(list_id,service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key,actor_id uuid not null,action text,list_id uuid not null,details jsonb);
create table clinic_reception.services(id uuid primary key default gen_random_uuid(),pricing_service_id uuid);
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),service_id uuid);
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),service_id uuid);
create table clinic_reception.package_templates(id uuid primary key default gen_random_uuid(),pricing_package_id uuid);
create table clinic_reception.template_lines(template_id uuid);
create table clinic_reception.packages(id uuid primary key default gen_random_uuid(),template_id uuid);
create table clinic_reception.catalog_issues(source_id uuid);`;
const q=async(db,s)=>(await db.query(s)).rows,day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const filled=(x={})=>MIG.replace(LINE,"  answers constant jsonb := '"+JSON.stringify({start_day:day,carboxy:11,hair_small:12,hair_large:13,package_price:50,first_percent:25,validity_days:120,minutes:45,...x})+"';\n");
async function fresh(extra=''){const db=new PGlite();await db.exec(SCHEMA+`insert into public.admins(name,role) values('مدير تجربة','super_admin');
 insert into clinic_prices.lists(name,status,valid_from,valid_to) values('سارية','active','2026-12-01','2099-01-01'),('جاية','active','2099-01-02','2100-01-01'),('خلصت','active','2020-01-01','2020-02-01'),('مسودة','draft','2026-12-01','2099-01-01');
 insert into public.pricing_services(name,category,base_price,booking_code,booking_department,booking_minutes,booking_enabled) values('تنظيف تجربة','تجميل',10,'0001276','تجميل',20,true),('آخر','x',1,'0001433','x',10,true);`+extra);return db;}
(async()=>{
  let db=await fresh();await assert.rejects(db.exec(MIG),/مسودة: مستني رد المدير المالي والمدير الطبي على: carboxy، first_percent/);await db.exec('rollback');
  await assert.rejects(db.exec(filled({minutes:null})),/على: minutes$/);await db.exec('rollback');assert.equal((await q(db,'select count(*)::int n from public.pricing_services'))[0].n,2,'nothing half done');
  await db.exec(filled());
  assert.deepEqual((await q(db,"select base_price::float p,booking_code c,booking_minutes m,booking_department d,category k,jsonb_array_length(supplies_used) s from public.pricing_services where created_by is not null order by booking_code")).map(x=>[x.p,x.c,x.m,x.d,x.k,x.s]),[[11,'0001434',45,'تجميل','تجميل',0],[12,'0001435',45,'تجميل','تجميل',0],[13,'0001436',45,'تجميل','تجميل',0]]);
  assert.deepEqual((await q(db,'select l.name,count(*)::int n from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id group by 1 order by 1')),[{name:'جاية',n:3},{name:'سارية',n:3}],'the running list and the coming one, not the finished one or a draft');
  const p=(await q(db,'select *,booking_sell_from::text sf from public.pricing_packages'))[0];assert.deepEqual([+p.booking_fixed_price,p.booking_visits,p.booking_validity_days,+p.booking_min_first_percent,p.sf,p.services_included.map(l=>l.visit_no)],[50,6,120,25,day,[1,2,3,4,5,6]]);
  await db.exec(filled());assert.equal((await q(db,'select count(*)::int n from public.pricing_packages'))[0].n,1,'once only');
  await db.exec(`insert into clinic_reception.package_templates(pricing_package_id) values('${p.id}');insert into clinic_reception.packages(template_id) select id from clinic_reception.package_templates`);
  await assert.rejects(db.exec(RB),/الرجوع يدوي/);await db.exec('rollback;delete from clinic_reception.packages;');await db.exec(RB);
  assert.deepEqual(await q(db,'select (select count(*)::int from public.pricing_services) s,(select count(*)::int from public.pricing_packages) p,(select count(*)::int from clinic_prices.items) i,(select count(*)::int from clinic_prices.audit) a'),[{s:2,p:0,i:0,a:0}],'exact rollback');
  for(const [extra,x,re] of [['',{start_day:'2099-01-01'},/يبدأ يوم/],['',{package_price:60},/مش أوفر/],["insert into public.pricing_services(name,booking_code) values('derma booster hair فراغات صغيرة','X');",{},/بنفس الاسم/],["update clinic_prices.lists set status='retired';",{},/مفيش قائمة/],["update public.pricing_services set active=false where booking_code='0001276';",{},/0001276/]]){db=await fresh(extra);await assert.rejects(db.exec(filled(x)),re);}
  console.log('PASS cosmetic sessions (draft): refuses without the answers, three services, package, once only, guards, exact rollback, live file');
})().catch(e=>{console.error(e);process.exit(1);});
