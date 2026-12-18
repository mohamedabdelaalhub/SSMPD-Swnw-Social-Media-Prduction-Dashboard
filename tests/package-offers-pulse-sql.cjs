// ci:fast
// 20261216210000 — package seasonal offers + Candela pulse offers (owner 2026-12-16). PGlite with the touched tables at their real columns
// and the three patched functions at their live shape (sync_catalog reduced to its package-price line, which carries the anchor).
// Checks: the 4 pulse packages → normal 800/2250/3500/6500 with 8 whole-month offer windows at 450/1350/2200/4300, months 3/3/3/4,
// first payment 100%; the per-pulse offer lists (0.50, 8 months); the 15 area packages → the sheet; a template inserted in an offer
// month takes the offer price, outside it the fixed price; a fixed-price change keeps the offer on active templates; sync_catalog's
// fingerprint includes today's offer (patched once); a package sold gets expires_on = today + N months; overlapping package offers are
// refused; a package not found exactly once stops everything; the exact rollback; live body == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG=fs.readFileSync('supabase/migrations/20261216210000_package_offers_pulse.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216210000_package_offers_pulse.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/package-offers-pulse-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE),'live dry-run ends in rollback');
const AREAS=[['البطن',1180,1200],['البطن والضهر',2150,2100],['البكيني',480,500],['البكيني ولاين البكيني وتحت الإبط',750,900],['الجسم كامل بالبطن والضهر',6350,6500],['الجسم كامل بدون البطن والضهر',4850,5000],['الرجلين بالكامل',2250,2100],['المؤخرة',1080,1100],['الموستاج',120,150],['الوجه',380,385],['الوجه والرقبة',620,600],['اليدين بالكامل',1270,1300],['تحت الإبط',380,385],['نصف الرجلين',1270,1300],['نصف اليدين',980,1000]];
const SCHEMA=`create role authenticated; create role anon; create schema clinic_prices; create schema clinic_reception;
create table public.admins(id uuid primary key default gen_random_uuid(),name text,role text,active boolean default true,created_at timestamptz default now());
create function public.my_admin_id() returns uuid language sql stable as $$select null::uuid$$;
create function clinic_reception.today() returns date language sql stable as $$select coalesce(nullif(current_setting('t.today',true),'')::date,(now() at time zone 'Africa/Cairo')::date)$$;
create sequence clinic_reception.catalog_input_epoch;
create function clinic_reception.catalog_input_changed() returns trigger language plpgsql as $$begin perform nextval('clinic_reception.catalog_input_epoch'); return null; end $$;
create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text,booking_code text,base_price numeric,active boolean default true);
create table public.pricing_packages(id uuid primary key default gen_random_uuid(),name text,services_included jsonb,profit_margin_percent numeric default 0,active boolean default true,booking_enabled boolean default true,
  booking_visits int,booking_validity_days int,booking_terms text default 'شروط',booking_fixed_price numeric(14,2),booking_min_first_percent numeric(5,2));
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text not null,version int not null,contract_id uuid,mode text not null,fallback text not null,valid_from date not null,valid_to date not null,
  notes text not null default '',status text not null default 'draft',created_by uuid not null,reviewed_by uuid,review_note text,list_kind text not null default 'center',issue_year int,application_year int,deleted_at timestamptz,unique(name,version));
create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null references clinic_prices.lists(id),service_id uuid not null references public.pricing_services(id),fixed_price numeric,notes text not null default '',unique(list_id,service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key,actor_id uuid not null,action text not null,list_id uuid not null,details jsonb not null);
create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);
create table clinic_reception.package_templates(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,version int,price numeric,visits int,validity_days int,terms text,pricing_package_id uuid,source_fingerprint text,active boolean default true);
create table clinic_reception.packages(id uuid primary key default gen_random_uuid(),workspace_id uuid,template_id uuid,name text,contract_price numeric,visits int,expires_on date not null,terms text);
create function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language sql stable as $$
  select coalesce((select jsonb_build_object('price',i.fixed_price,'source','offer') from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id
    where l.list_kind='offer' and l.status='active' and i.service_id=p_service and p_date between l.valid_from and l.valid_to),jsonb_build_object('price',p_base,'source','base'))$$;
create function clinic_reception.package_template_fixed_price() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare fp numeric;
begin
  if new.pricing_package_id is not null then
    select booking_fixed_price into fp from public.pricing_packages where id = new.pricing_package_id;
    if fp is not null then new.price := fp; end if;
  end if;
  return new;
end $$;
create trigger trg_package_template_fixed_price before insert on clinic_reception.package_templates for each row execute function clinic_reception.package_template_fixed_price();
create function public.pricing_package_fixed_price_sync() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
  if new.booking_fixed_price is not null and new.booking_fixed_price is distinct from old.booking_fixed_price then
    update clinic_reception.package_templates set price = new.booking_fixed_price where pricing_package_id = new.id and active;
  end if;
  if new.booking_fixed_price is null and old.booking_fixed_price is not null then
    update clinic_reception.package_templates set source_fingerprint = null where pricing_package_id = new.id and active;
  end if;
  return new;
end $$;
create trigger trg_pricing_package_fixed_price_sync after update of booking_fixed_price on public.pricing_packages for each row execute function public.pricing_package_fixed_price_sync();
create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql security definer set search_path=pg_catalog,public as $function$
declare x record;price numeric;finger text;version_no int;
begin
 for x in select * from public.pricing_packages where active and booking_enabled order by id loop
  price:=coalesce(x.booking_fixed_price,1);
  price:=round(price*(1+x.profit_margin_percent/100),2);finger:=md5(jsonb_build_array(x.name,price,x.booking_visits)::text);
  if exists(select 1 from clinic_reception.package_templates where workspace_id=p_workspace and pricing_package_id=x.id and source_fingerprint=finger and active) then continue;end if;
  update clinic_reception.package_templates set active=false where workspace_id=p_workspace and pricing_package_id=x.id;
  select coalesce(max(version),0)+1 into version_no from clinic_reception.package_templates where workspace_id=p_workspace and pricing_package_id=x.id;
  insert into clinic_reception.package_templates(workspace_id,code,name,version,price,visits,validity_days,terms,pricing_package_id,source_fingerprint) values(p_workspace,'PKG-'||x.id,x.name,version_no,price,x.booking_visits,x.booking_validity_days,x.booking_terms,x.id,finger);
 end loop;
end $function$;`;
const q=async(db,s)=>(await db.query(s)).rows;
async function fresh(){const db=new PGlite();await db.exec(SCHEMA);
  await db.exec(`insert into public.admins(name,role) values('المالك','super_admin');insert into clinic_reception.workspaces(mode) values('live');
  insert into public.pricing_services(id,name,booking_code,base_price) values('00000000-0000-0000-0000-0000000000c8','سعر النبضة الواحدة كانديلا','0001228',1),('00000000-0000-0000-0000-0000000000c7','نبضة دايود','0001227',0.5);
  insert into clinic_prices.lists(name,version,mode,fallback,valid_from,valid_to,status,created_by,list_kind) select 'وايت فرايداي',1,'fixed','base','2026-11-24','2026-11-30','active',id,'offer' from public.admins;`);
  for(const [n,p] of [[1000,450],[3000,1350],[5000,2200],[10000,4300]])await db.exec(`insert into public.pricing_packages(name,services_included,booking_visits,booking_validity_days,booking_fixed_price,booking_min_first_percent) values('باكج ليزر كانديلا — ${n} نبضة','[{"service_id":"00000000-0000-0000-0000-0000000000c8","quantity":${n},"visit_no":1}]',1,90,${p},50)`);
  for(const [a,o] of AREAS)await db.exec(`insert into public.pricing_packages(name,services_included,booking_visits,booking_validity_days,booking_fixed_price) values('عروض المناطق لليزر — كانديلا 3 جلسات — ${a}','[]',3,120,${o})`);
  await db.exec(`insert into public.pricing_packages(name,services_included,booking_visits,booking_validity_days,booking_fixed_price) values('باكج تاني','[]',2,30,999)`);
  return db;}
(async()=>{
  let db=await fresh();
  await db.exec(`set t.today='2026-12-16'`);
  await db.exec(`select clinic_reception.sync_catalog(id) from clinic_reception.workspaces`);   // templates before the migration
  await db.exec(MIG);
  const pk=await q(db,`select name,booking_fixed_price::float f,booking_validity_months m,booking_validity_days d,booking_min_first_percent::float mf from public.pricing_packages where name like 'باكج ليزر%' order by booking_fixed_price`);
  assert.deepEqual(pk.map(x=>[x.f,x.m,x.d,x.mf]),[[800,3,90,100],[2250,3,90,100],[3500,3,90,100],[6500,4,120,100]],'pulse packages normal/months/first');
  assert.equal((await q(db,`select count(*)::int n from clinic_prices.package_offers`))[0].n,32,'32 windows');
  assert.deepEqual((await q(db,`select distinct to_char(valid_from,'YYYY-MM') m from clinic_prices.package_offers order by 1`)).map(x=>x.m),['2026-12','2027-02','2027-03','2027-05','2027-07','2027-08','2027-09','2027-12']);
  assert.ok((await q(db,`select bool_and(valid_to=(valid_from+interval '1 month'-interval '1 day')::date) b from clinic_prices.package_offers`))[0].b,'whole months');
  const ar=await q(db,`select p.name,p.booking_fixed_price::float f from public.pricing_packages p where p.booking_visits=3 order by p.name`);
  for(const [a,,n] of AREAS)assert.equal(ar.find(x=>x.name.endsWith('— '+a)).f,n,'area '+a);
  assert.equal((await q(db,`select booking_fixed_price::float f from public.pricing_packages where name='باكج تاني'`))[0].f,999,'other package untouched');
  assert.equal((await q(db,`select count(*)::int n from clinic_prices.lists where list_kind='offer' and name like 'عرض نبضات كانديلا 20%'`))[0].n,8,'8 per-pulse offer lists');
  assert.equal(Number((await q(db,`select clinic_prices.resolve('00000000-0000-0000-0000-0000000000c8',1,'2027-02-10')->>'price' p`))[0].p),0.5,'per pulse 0.50 in Feb');
  assert.equal(Number((await q(db,`select clinic_prices.resolve('00000000-0000-0000-0000-0000000000c8',1,'2027-01-10')->>'price' p`))[0].p),1,'per pulse 1 in Jan');
  // sync in December: offer price on the template; January: normal
  await db.exec(`select clinic_reception.sync_catalog(id) from clinic_reception.workspaces`);
  const tp=async()=>Object.fromEntries((await q(db,`select p.name,t.price::float pr from clinic_reception.package_templates t join public.pricing_packages p on p.id=t.pricing_package_id where t.active and p.name like 'باكج ليزر%'`)).map(x=>[x.name,x.pr]));
  assert.deepEqual(Object.values(await tp()).sort((a,b)=>a-b),[450,1350,2200,4300],'December templates sell at the offer');
  await db.exec(`set t.today='2027-01-05'; select clinic_reception.sync_catalog(id) from clinic_reception.workspaces`);
  assert.deepEqual(Object.values(await tp()).sort((a,b)=>a-b),[800,2250,3500,6500],'January templates sell at the normal price');
  await db.exec(`set t.today='2027-02-01'; select clinic_reception.sync_catalog(id) from clinic_reception.workspaces`);
  assert.deepEqual(Object.values(await tp()).sort((a,b)=>a-b),[450,1350,2200,4300],'February back to the offer');
  // a fixed-price edit during an offer month keeps the offer on active templates
  await db.exec(`update public.pricing_packages set booking_fixed_price=900 where name like 'باكج ليزر كانديلا — 1000%'`);
  assert.equal((await tp())['باكج ليزر كانديلا — 1000 نبضة'],450,'fixed-price edit keeps the offer in an offer month');
  // validity in months
  const t10=(await q(db,`select t.id from clinic_reception.package_templates t join public.pricing_packages p on p.id=t.pricing_package_id where t.active and p.booking_validity_months=4`))[0].id;
  const ex=(await q(db,`insert into clinic_reception.packages(template_id,name,contract_price,visits,expires_on,terms) values('${t10}','x',4300,1,'2000-01-01','t') returning expires_on::text e`))[0].e;
  assert.equal(ex,'2027-06-01','sold 2027-02-01 + 4 months');
  const tOther=(await q(db,`select t.id from clinic_reception.package_templates t join public.pricing_packages p on p.id=t.pricing_package_id where p.name='باكج تاني' and t.active`))[0].id;
  assert.equal((await q(db,`insert into clinic_reception.packages(template_id,name,contract_price,visits,expires_on,terms) values('${tOther}','y',999,2,'2027-03-03','t') returning expires_on::text e`))[0].e,'2027-03-03','days packages unchanged');
  // overlap refused
  await assert.rejects(db.query(`insert into clinic_prices.package_offers(pricing_package_id,valid_from,valid_to,price) select pricing_package_id,'2026-12-15','2027-01-10',1 from clinic_prices.package_offers limit 1`),/سعر واحد لكل يوم/,'overlap refused');
  // the patch exists exactly once
  assert.equal((await q(db,`select (length(pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure))-length(replace(pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure),'package_offer_price','')))/length('package_offer_price') n`))[0].n,1);
  // exact rollback
  await db.exec(RB);
  const back=await q(db,`select booking_fixed_price::float f,booking_validity_days d,booking_min_first_percent::float mf from public.pricing_packages where name like 'باكج ليزر%' order by booking_fixed_price`);
  assert.deepEqual(back.map(x=>[x.f,x.d,x.mf]),[[450,90,50],[1350,90,50],[2200,90,50],[4300,90,50]],'pulse packages restored');
  assert.equal((await q(db,`select booking_fixed_price::float f from public.pricing_packages where name like '%— الموستاج'`))[0].f,120,'area restored');
  assert.equal((await q(db,`select count(*)::int n from clinic_prices.lists where name like 'عرض نبضات كانديلا%'`))[0].n,0,'offer lists removed');
  assert.equal((await q(db,`select count(*)::int n from clinic_prices.lists`))[0].n,1,'old offer kept');
  assert.equal((await q(db,`select to_regclass('clinic_prices.package_offers') r`))[0].r,null);
  assert.ok(!/package_offer_price/.test((await q(db,`select pg_get_functiondef('clinic_reception.sync_catalog(uuid)'::regprocedure) d`))[0].d),'sync_catalog restored');
  // guard: a pulse package not at its checked price stops everything
  db=await fresh();await db.exec(`update public.pricing_packages set booking_fixed_price=455 where name like '%— 1000 نبضة'`);
  await assert.rejects(db.exec(MIG),/1000 نبضة بسعر 450 لقيته 0 مرة/,'unexpected live value stops the migration');
  await db.exec('rollback');assert.equal((await q(db,`select to_regclass('clinic_prices.package_offers') r`))[0].r,null,'nothing applied');
  db=await fresh();await db.exec(`update public.pricing_packages set booking_fixed_price=1199 where name like '%— البطن'`);
  await assert.rejects(db.exec(MIG),/«البطن» بسعر 1180 لقيته 0 مرة/,'area value differs → stop');
  console.log('package-offers-pulse-sql: PASS');
})().catch(e=>{console.error(e);process.exit(1);});
