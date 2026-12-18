// ci:fast
// 20261216310000 — cosmetic sessions from the owner's sheet (2026-12-16): PGlite with the touched tables at their real columns.
// Checks: 3 new services (1500 / 1000 / 1500, 45 min, dept / category of 0001276, no supplies, next free codes) with items on the ACTIVE
// center list only; the 6-visit cleaning package (6 × 0001276, fixed 4000, 90 days, first 25%, months = 3 when the column exists);
// idempotent; guards (0001276 not at 800, a same-name service, two active center lists); exact rollback, refused once sold; live body
// == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG=fs.readFileSync('supabase/migrations/20261216310000_cosmetic_sessions.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216310000_cosmetic_sessions.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/cosmetic-sessions-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE));
const SCHEMA=`create schema clinic_prices; create schema clinic_reception;
create table public.admins(id uuid primary key default gen_random_uuid(),name text,role text,active boolean default true,created_at timestamptz default now());
create function public.my_admin_id() returns uuid language sql stable as $$select null::uuid$$;
create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true,
  booking_enabled boolean default false,canonical_unit text default '',created_by uuid,booking_code text,booking_department text,booking_minutes int,booking_requires_device boolean default false);
create table public.pricing_packages(id uuid primary key default gen_random_uuid(),name text,services_included jsonb,profit_margin_percent numeric,active boolean,created_by uuid,booking_enabled boolean,booking_visits int,
  booking_validity_days int,booking_terms text,booking_fixed_price numeric,booking_min_first_percent numeric);
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text,list_kind text default 'center',contract_id uuid,status text,deleted_at timestamptz);
create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid references clinic_prices.lists(id),service_id uuid references public.pricing_services(id),fixed_price numeric,notes text default '',unique(list_id,service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key,actor_id uuid not null,action text,list_id uuid not null,details jsonb);
create table clinic_reception.services(id uuid primary key default gen_random_uuid(),pricing_service_id uuid);
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),service_id uuid);
create table clinic_reception.package_templates(id uuid primary key default gen_random_uuid(),pricing_package_id uuid);
create table clinic_reception.template_lines(template_id uuid);
create table clinic_reception.packages(id uuid primary key default gen_random_uuid(),template_id uuid);
create table clinic_reception.catalog_issues(source_id uuid);`;
const q=async(db,s)=>(await db.query(s)).rows;
async function fresh(extra=''){const db=new PGlite();await db.exec(SCHEMA+`insert into public.admins(name,role) values('المالك','super_admin');
 insert into clinic_prices.lists(name,status) values('سونو','active'),('مسودة','draft');
 insert into public.pricing_services(name,category,base_price,booking_code,booking_department,booking_minutes,booking_enabled) values('جلسة تنظيف بشرة علاجية (شامل المستلزمات)','الجلدية والتجميل',800,'0001276','الجلدية والتجميل',20,true),('آخر','x',1,'0001433','x',10,true);`+extra);return db;}
(async()=>{
  let db=await fresh();await db.exec(MIG);
  const s=await q(db,`select name,base_price::float p,booking_code c,booking_minutes m,booking_department d,category,jsonb_array_length(supplies_used) su from public.pricing_services where created_by is not null order by booking_code`);
  assert.deepEqual(s.map(x=>[x.p,x.c,x.m,x.d,x.category,x.su]),[[1500,'0001434',45,'الجلدية والتجميل','الجلدية والتجميل',0],[1000,'0001435',45,'الجلدية والتجميل','الجلدية والتجميل',0],[1500,'0001436',45,'الجلدية والتجميل','الجلدية والتجميل',0]]);
  assert.deepEqual((await q(db,`select l.status,i.fixed_price::float p from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id order by p`)).map(x=>[x.status,x.p]),[['active',1000],['active',1500],['active',1500]]);
  const p=(await q(db,`select * from public.pricing_packages`))[0];
  assert.deepEqual([Number(p.booking_fixed_price),p.booking_visits,p.booking_validity_days,Number(p.booking_min_first_percent),p.services_included.length],[4000,6,90,25,6]);
  assert.deepEqual(p.services_included.map(l=>l.visit_no),[1,2,3,4,5,6]);
  await db.exec(MIG);assert.equal((await q(db,`select count(*)::int n from public.pricing_packages`))[0].n,1,'idempotent');
  const pk=p.id;await db.exec(`insert into clinic_reception.package_templates(pricing_package_id) values('${pk}');insert into clinic_reception.packages(template_id) select id from clinic_reception.package_templates`);
  await assert.rejects(db.exec(RB),/الرجوع يدوي/);await db.exec('rollback; delete from clinic_reception.packages;');
  await db.exec(RB);
  assert.deepEqual(await q(db,`select (select count(*)::int from public.pricing_services) s,(select count(*)::int from public.pricing_packages) p,(select count(*)::int from clinic_prices.items) i,(select count(*)::int from clinic_prices.audit) a,(select count(*)::int from clinic_reception.package_templates) t`),[{s:2,p:0,i:0,a:0,t:0}],'exact rollback');
  // months column present → 3 months
  db=await fresh(`alter table public.pricing_packages add column booking_validity_months int;`);await db.exec(MIG);
  assert.equal((await q(db,`select booking_validity_months m from public.pricing_packages`))[0].m,3,'months when #1510 is in');
  // guards
  db=await fresh(`update public.pricing_services set base_price=750 where booking_code='0001276';`);await assert.rejects(db.exec(MIG),/مش بسعر 800/);
  db=await fresh(`insert into public.pricing_services(name,booking_code) values('derma booster hair فراغات صغيرة','X');`);await assert.rejects(db.exec(MIG),/بنفس الاسم/);
  db=await fresh(`update clinic_prices.lists set status='active';`);await assert.rejects(db.exec(MIG),/نشطة واحدة/);
  console.log('cosmetic-sessions-sql: PASS');
})().catch(e=>{console.error(e);process.exit(1);});
