// ci:fast
// 20261216010000 — «تقرير طبي مع كشف» 150 / «تقرير طبي بدون كشف» 250 (owner 2026-12-15/16): PGlite with the tables the data migration
// touches (stubbed to their real columns). Checks: two pricing services at 150 / 250 in «التقارير الطبية» with the next free codes, items
// on the ACTIVE center list (not on a draft list), a unit provider (no doctor_key) per LIVE workspace only, an existing unit provider kept,
// the audit row; a second run is a no-op; the guards (doctor contract on «قسم:التقارير الطبية», two active center lists); the exact
// rollback, refused once a report was ordered; the live dry-run body == the migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG=fs.readFileSync('supabase/migrations/20261216010000_medical_report_services.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216010000_medical_report_services.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/medical-report-services-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE),'live dry-run ends in rollback');
const SCHEMA=`create schema clinic_prices; create schema clinic_finance; create schema clinic_reception;
create table public.admins(id uuid primary key default gen_random_uuid(),name text,role text,active boolean default true,created_at timestamptz default now());
create function public.my_admin_id() returns uuid language sql stable as $$select null::uuid$$;
create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text not null,category text,base_price numeric,supplies_used jsonb,profit_margin_percent numeric,
  active boolean default true,booking_enabled boolean default false,canonical_unit text not null default '',created_by uuid,booking_code text,booking_department text,booking_minutes int,booking_requires_device boolean default false);
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text,list_kind text,contract_id uuid,status text,deleted_at timestamptz,valid_from date default current_date);
create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null references clinic_prices.lists(id),service_id uuid not null references public.pricing_services(id),fixed_price numeric,notes text not null default '',unique(list_id,service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key,actor_id uuid not null references public.admins(id),action text not null,list_id uuid not null references clinic_prices.lists(id),details jsonb not null);
create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,service_scope text,status text);
create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text,created_at timestamptz default now());
create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,name text not null,doctor_key text,department text not null,branch text not null,active boolean default true,unique(workspace_id,name));
create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,pricing_service_id uuid references public.pricing_services(id));
create table clinic_reception.catalog_issues(id serial,source_id uuid);
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),service_id uuid,provider_id uuid);
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),provider_id uuid);
create table clinic_reception.weekly_slots(id serial,provider_id uuid);`;
const SEED=`insert into public.admins(name,role) values('المالك','super_admin');
insert into public.pricing_services(name,booking_code,booking_enabled) values('كشف','0001431',true),('كشف ب','0001432',true),('قديمة','ABC',false);
insert into clinic_prices.lists(name,list_kind,status) values('قائمة أسعار سونو','center','active'),('مسودة','center','draft');
insert into clinic_reception.workspaces(mode) values('live'),('live'),('trial');
insert into clinic_reception.providers(workspace_id,name,department,branch) select id,'د. تجربة','الباطنة','حدائق الأهرام' from clinic_reception.workspaces;`;
const q=async(db,s)=>(await db.query(s)).rows;
(async()=>{
  let db=new PGlite();await db.exec(SCHEMA+SEED);
  await db.exec(MIG);
  const ps=await q(db,"select name,base_price::float p,booking_code,booking_department,category,booking_minutes,active,booking_enabled from public.pricing_services where category='التقارير الطبية' order by base_price");
  assert.deepEqual(ps.map(x=>[x.name,x.p,x.booking_code]),[['تقرير طبي مع كشف',150,'0001433'],['تقرير طبي بدون كشف',250,'0001434']],'two services, next free codes');
  assert.ok(ps.every(x=>x.booking_department==='التقارير الطبية'&&x.booking_minutes===10&&x.active&&x.booking_enabled),'booking set up');
  const it=await q(db,"select l.status,i.fixed_price::float p from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id order by p");
  assert.deepEqual(it,[{status:'active',p:150},{status:'active',p:250}],'items only on the ACTIVE center list');
  const pv=await q(db,"select w.mode,p.doctor_key,p.department,p.branch from clinic_reception.providers p join clinic_reception.workspaces w on w.id=p.workspace_id where p.name='التقارير الطبية'");
  assert.equal(pv.length,2,'one unit provider per LIVE workspace (not the trial one)');
  assert.ok(pv.every(x=>x.mode==='live'&&x.doctor_key===null&&x.department==='التقارير الطبية'&&x.branch==='حدائق الأهرام'),'unit provider, no doctor_key, branch copied');
  assert.equal((await q(db,"select count(*)::int n from clinic_prices.audit where action='medical_report_services'"))[0].n,1,'audit row');
  await db.exec(MIG);   // second run: no-op
  assert.equal((await q(db,"select count(*)::int n from public.pricing_services where category='التقارير الطبية'"))[0].n,2,'idempotent');
  // rollback refused once ordered, then exact
  await db.exec(`insert into clinic_reception.services(workspace_id,code,pricing_service_id) select null,booking_code,id from public.pricing_services where category='التقارير الطبية'`);
  await db.exec(`insert into clinic_reception.orders(service_id,provider_id) select id,null from clinic_reception.services limit 1`);
  await assert.rejects(db.exec(RB),/الرجوع يدوي/,'rollback refused once a report was ordered');
  await db.exec('rollback; delete from clinic_reception.orders;');
  await db.exec(RB);
  assert.deepEqual(await q(db,"select (select count(*)::int from public.pricing_services where category='التقارير الطبية') s,(select count(*)::int from clinic_prices.items) i,(select count(*)::int from clinic_reception.providers where name='التقارير الطبية') p,(select count(*)::int from clinic_reception.services) r,(select count(*)::int from clinic_prices.audit) a"),[{s:0,i:0,p:0,r:0,a:0}],'exact rollback');
  assert.equal((await q(db,"select count(*)::int n from clinic_reception.providers"))[0].n,3,'other providers untouched');
  // an existing unit provider of that name is kept; one with a doctor_key stops the migration
  await db.exec(`insert into clinic_reception.providers(workspace_id,name,department,branch) select id,'التقارير الطبية','التقارير الطبية','x' from clinic_reception.workspaces where mode='live' order by created_at limit 1`);
  await db.exec(MIG);
  assert.equal((await q(db,"select count(*)::int n from clinic_reception.providers where name='التقارير الطبية'"))[0].n,2,'existing unit provider kept, the other live workspace gets one');
  assert.equal((await q(db,"select jsonb_array_length(details->'providers') n from clinic_prices.audit"))[0].n,1,'audit lists only the provider it created');
  await db.exec(RB);
  assert.equal((await q(db,"select count(*)::int n from clinic_reception.providers where name='التقارير الطبية'"))[0].n,1,'rollback keeps the pre-existing provider');
  // guards
  await db.exec(`insert into clinic_finance.doctor_contracts(doctor_key,service_scope,status) values('DR1','قسم:التقارير الطبية','active')`);
  await assert.rejects(db.exec(MIG),/الطبيب هياخد نسبة/,'refused when a doctor contract covers the department');
  await db.exec(`rollback; delete from clinic_finance.doctor_contracts; update clinic_prices.lists set status='active'`);
  await assert.rejects(db.exec(MIG),/قائمة أسعار مركز نشطة واحدة/,'refused with two active center lists');
  await db.exec(`rollback; update clinic_prices.lists set status='draft' where name='مسودة'; update clinic_reception.providers set doctor_key='DR9' where name='التقارير الطبية'`);
  await assert.rejects(db.exec(MIG),/مربوط بطبيب/,'refused when «التقارير الطبية» is a doctor provider');
  console.log('medical-report-services-sql: PASS');
})().catch(e=>{console.error(e);process.exit(1);});
