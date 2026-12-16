// ci:fast
// 20261216100000 — «تعديل سعر سريع» (owner 2026-12-16): PGlite with the clinic_prices tables / pricing_services at their real columns and
// clinic_prices.resolve stubbed to its center rule (the list item's fixed price, else the base price). Checks: a non-super login gets
// {allowed:false} and is REFUSED by price_quick_set (42501); a super admin changes a price that had an item (updated) and one that had
// none (item added), base_price follows only for a plain service (no supplies, margin 0), the list revision moves, the audit row
// carries old / new / reason; refused: a future date, the same price, a line with a list discount, a draft-only setup (no single
// active center list); contract / draft lists untouched; rollback drops the functions; live dry-run body == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG=fs.readFileSync('supabase/migrations/20261216100000_price_quick_set.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216100000_price_quick_set.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/price-quick-set-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE),'live dry-run ends in rollback');
const SCHEMA=`create role authenticated; create role anon; create schema clinic_prices;
create table public.admins(id uuid primary key default gen_random_uuid(),name text,role text,active boolean default true);
create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
create function public.is_super() returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role='super_admin')$$;
create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true,booking_code text);
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text,list_kind text default 'center',contract_id uuid,status text,deleted_at timestamptz,revision int not null default 1);
create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null references clinic_prices.lists(id),service_id uuid not null references public.pricing_services(id),fixed_price numeric,discount_percent numeric not null default 0,discount_amount numeric not null default 0,notes text not null default '',unique(list_id,service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key,actor_id uuid not null,action text not null,list_id uuid not null,details jsonb not null,created_at timestamptz default now());
create function clinic_prices.resolve(p_service uuid,p_price numeric,p_day date,p_contract uuid default null) returns jsonb language sql stable as $$
  select jsonb_build_object('price',coalesce((select i.fixed_price*(1-i.discount_percent/100)-i.discount_amount from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id
    where l.list_kind='center' and l.contract_id is null and l.status='active' and i.service_id=p_service),p_price))$$;`;
(async()=>{
  const db=new PGlite();
  await db.exec(SCHEMA);
  await db.exec(`insert into public.admins(id,name,role) values('00000000-0000-0000-0000-0000000000a1','المالك','super_admin'),('00000000-0000-0000-0000-0000000000b2','استقبال','reception'),('00000000-0000-0000-0000-0000000000c3','مدير مالي','financial_manager');
insert into clinic_prices.lists(id,name,status) values('00000000-0000-0000-0000-00000000c001','قائمة أسعار سونو','active'),('00000000-0000-0000-0000-00000000d001','مسودة','draft');
insert into clinic_prices.lists(id,name,status,contract_id) values('00000000-0000-0000-0000-00000000e001','عقد','active','00000000-0000-0000-0000-00000000ffff');
insert into public.pricing_services(id,name,category,base_price,booking_code,supplies_used,profit_margin_percent) values
 ('00000000-0000-0000-0000-000000000001','زوائد كبيرة','جلدية',400,'0000101','[]',0),
 ('00000000-0000-0000-0000-000000000002','زوائد متوسطة','جلدية',300,'0000102','[]',0),
 ('00000000-0000-0000-0000-000000000003','حقنة شاملة','طوارئ',50,'0000103','[{"supply_id":"x","quantity":1}]',10),
 ('00000000-0000-0000-0000-000000000004','عليها خصم','جلدية',200,'0000104','[]',0);
insert into clinic_prices.items(list_id,service_id,fixed_price) values('00000000-0000-0000-0000-00000000c001','00000000-0000-0000-0000-000000000001',450);
insert into clinic_prices.items(list_id,service_id,fixed_price,discount_percent) values('00000000-0000-0000-0000-00000000c001','00000000-0000-0000-0000-000000000004',200,10);
insert into clinic_prices.items(list_id,service_id,fixed_price) values('00000000-0000-0000-0000-00000000d001','00000000-0000-0000-0000-000000000001',999),('00000000-0000-0000-0000-00000000e001','00000000-0000-0000-0000-000000000001',777);`);
  await db.exec(MIG);
  const as=async id=>db.exec(`select set_config('t.me','${id}',false)`);
  const one=async(s)=>(await db.query(s)).rows[0];
  const SUPER='00000000-0000-0000-0000-0000000000a1';
  // non-super: no context, refused
  for(const id of ['00000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000c3']){await as(id);
    assert.deepEqual((await one(`select public.price_quick_context() c`)).c,{allowed:false},'non-super gets allowed:false');
    await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',600,null,'x')`),e=>/للسوبر أدمن بس/.test(e.message)&&e.code==='42501','non-super refused 42501');}
  await as('');await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',600)`),/للسوبر أدمن بس/,'anonymous refused');
  // super
  await as(SUPER);
  const ctx=(await one(`select public.price_quick_context() c`)).c;
  assert.equal(ctx.allowed,true);assert.equal(ctx.services.length,4);
  assert.equal(ctx.services.find(s=>s.name==='زوائد كبيرة').price,450,'current price = the center item');
  assert.equal(ctx.services.find(s=>s.name==='عليها خصم').discounted,true);
  const today=(await one(`select (now() at time zone 'Africa/Cairo')::date::text d`)).d;
  let r=(await one(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',600,'${today}','قرار المالك') r`)).r;
  assert.deepEqual([r.old,r.new,r.item,r.base_updated],[450,600,'updated',true],'item updated + base follows');
  r=(await one(`select public.price_quick_set('00000000-0000-0000-0000-000000000002',500) r`)).r;
  assert.deepEqual([r.old,r.new,r.item,r.base_updated],[300,500,'added',true],'item added when missing');
  r=(await one(`select public.price_quick_set('00000000-0000-0000-0000-000000000003',80,null,null) r`)).r;
  assert.deepEqual([r.item,r.base_updated],['added',false],'service with supplies/margin keeps base_price');
  assert.equal(Number((await one(`select base_price from public.pricing_services where id='00000000-0000-0000-0000-000000000003'`)).base_price),50);
  const prices=(await db.query(`select l.name,i.fixed_price::float p from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id where i.service_id='00000000-0000-0000-0000-000000000001' order by l.name`)).rows;
  assert.deepEqual(prices.map(x=>[x.name,x.p]),[['عقد',777],['قائمة أسعار سونو',600],['مسودة',999]],'contract and draft lists untouched');
  assert.equal((await one(`select revision from clinic_prices.lists where id='00000000-0000-0000-0000-00000000c001'`)).revision,4,'list revision +1 per change');
  const au=(await db.query(`select details from clinic_prices.audit where action='quick_price' order by id`)).rows;
  assert.equal(au.length,3);assert.equal(au[0].details.reason,'قرار المالك');assert.equal(au[0].details.old,450);assert.equal(au[0].details.new,600);
  const h=(await one(`select public.price_quick_context() c`)).c.history;assert.equal(h[0].service,'حقنة شاملة','history newest first');assert.equal(h[2].by,'المالك');
  // refusals
  await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',700,(now() at time zone 'Africa/Cairo')::date+1)`),/من النهارده بس/,'future date refused');
  await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',600)`),/زي الحالي/,'same price refused');
  await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000004',150)`),/عليها خصم/,'discounted line refused');
  await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',0)`),/سعر صحيح/,'zero refused');
  await db.exec(`update clinic_prices.lists set status='draft' where id='00000000-0000-0000-0000-00000000c001'`);
  await assert.rejects(db.query(`select public.price_quick_set('00000000-0000-0000-0000-000000000001',650)`),/قائمة أسعار مركز نشطة واحدة/,'no active center list refused');
  await db.exec(`update clinic_prices.lists set status='active' where id='00000000-0000-0000-0000-00000000c001'`);
  // rollback
  await db.exec(RB);
  assert.equal((await one(`select to_regprocedure('public.price_quick_set(uuid,numeric,date,text)') f`)).f,null,'rollback drops the functions');
  assert.equal((await one(`select count(*)::int n from clinic_prices.audit`)).n,3,'audit kept');
  console.log('price-quick-set-sql: PASS');
})().catch(e=>{console.error(e);process.exit(1);});
