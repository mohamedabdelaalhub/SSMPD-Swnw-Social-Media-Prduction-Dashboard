// ci:fast
// The REAL contract-pricing functions of the migrations (service_group, can_edit_contract_rules, resolve_contract_rules, contract_price_rules_command)
// on PGlite; tables, permissions and list reading are minimal stand-ins. Every entity, price and percent here is INVENTED.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const SEED=String.raw`create role anon; create role authenticated;
create schema if not exists auth; create schema if not exists clinic_prices;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, name text, created_at timestamptz default now());
create table public.admin_extra_roles(admin_id uuid, role text);
create or replace function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = auth.uid() and active limit 1 $$;
create or replace function public.has_role(r text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where user_id = auth.uid() and active and role = r) $$;
create or replace function public.can_manage_contracting_entities() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('contract_manager') $$;
create or replace function public.can_approve_contracts() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
create or replace function clinic_prices.manage() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
create or replace function public.is_controlled_finance() returns boolean language sql stable as $$ select false $$;
create or replace function public.finance_module_allowed(a text, b text) returns boolean language sql stable as $$ select false $$;
create or replace function public.instinct_assert_not_ai() returns void language sql as $$ select $$;
create table public.contracting_entities(id uuid primary key default gen_random_uuid(), name text not null, entity_type text, category text, notes text,
  created_by uuid, created_at timestamptz default now(), updated_at timestamptz default now());
create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(), entity_id uuid references public.contracting_entities(id),
  start_date date, end_date date, status text, discount_percent numeric default 0, cashback_percent numeric default 0,
  booking_billing_kind text not null default 'discount', booking_coverage numeric default 0, price_list_id uuid, price_list_terms jsonb default '[]',
  price_list_link_status text default 'pending', price_list_linked_by uuid, terms_notes text, created_by uuid, created_at timestamptz default now(), updated_at timestamptz default now(),
  admin_fee_percent numeric(5,2) not null default 0 check (admin_fee_percent between 0 and 100));
create table public.contracting_incentive_tiers (id uuid primary key default gen_random_uuid(), entity_id uuid references public.contracting_entities(id) on delete cascade,
  preset_key text, min_amount numeric(14,2) not null default 0, max_amount numeric(14,2), rate_percent numeric(6,3) not null, sort_order integer not null default 0,
  active boolean not null default true, created_at timestamptz not null default now());
create table public.contracting_settlements(id uuid primary key default gen_random_uuid(), entity_id uuid, period_start date, period_end date, eligible_revenue numeric,
  referral_count int, completed_count int, incentive_amount numeric, status text, unique(entity_id, period_start, period_end));
create table public.contracting_partner_transactions(id uuid primary key default gen_random_uuid(), entity_id uuid, collected_amount numeric, refunded_amount numeric, eligible boolean, transaction_date date);
create table public.contracting_referrals(id uuid primary key default gen_random_uuid(), entity_id uuid, status text, created_at timestamptz default now());
create table public.contracting_activity_log(id uuid primary key default gen_random_uuid(), entity_id uuid, action_key text, summary text, metadata jsonb, created_by uuid);
create table public.pricing_services(id uuid primary key default gen_random_uuid(), canonical_code text unique, name text, category text, base_price numeric, active boolean default true,
  supplies_used jsonb not null default '[]', profit_margin_percent numeric default 0, booking_enabled boolean default false, canonical_unit text default '', created_by uuid,
  booking_code text, booking_department text, booking_minutes int, booking_requires_device boolean default false);
create or replace function public._svc_code() returns trigger language plpgsql as $$ begin new.canonical_code := coalesce(new.canonical_code, 'SVC-T' || new.booking_code); return new; end $$;
create trigger pricing_canonical_code before insert on public.pricing_services for each row execute function public._svc_code();
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(), name text, version int default 1, contract_id uuid, mode text default 'fixed', fallback text default 'block',
  status text, list_kind text, issue_year int, application_year int, deleted_at timestamptz, revision int default 1, created_by uuid, created_at timestamptz default now(),
  discount_percent numeric default 0, discount_amount numeric default 0, valid_from date default '2026-01-01', valid_to date default '2026-12-31', notes text default '', unique(name, version));
create table clinic_prices.sections(id uuid primary key default gen_random_uuid(), list_id uuid, name text);
create table clinic_prices.items(id uuid primary key default gen_random_uuid(), list_id uuid references clinic_prices.lists(id), service_id uuid, fixed_price numeric(14,2),
  discount_percent numeric default 0, discount_amount numeric default 0, notes text not null default '', section_id uuid, external_code text not null default '',
  external_name text not null default '', unit text not null default '', source_ref jsonb not null default '{}', unique(list_id, service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key, actor_id uuid not null, action text not null, list_id uuid not null, details jsonb not null, created_at timestamptz default now());
create table clinic_prices.service_groups(code text primary key, name_ar text not null, scope text not null, sort integer not null);
insert into clinic_prices.service_groups values ('consult','الكشف','outpatient',1),('lab','المعمل','outpatient',2),('radiology','الأشعة','outpatient',3),
  ('clinics','العيادات','outpatient',4),('emergency','الطوارئ','outpatient',5),('dental','الأسنان','outpatient',6),('physio','العلاج الطبيعي','outpatient',7),('ward','الإقامة','inpatient',8);
create table clinic_prices.service_group_categories(category text primary key, group_code text not null references clinic_prices.service_groups(code));
create table clinic_prices.service_group_services(service_id uuid primary key, group_code text not null references clinic_prices.service_groups(code));
create table clinic_prices.contract_price_rules(id uuid primary key default gen_random_uuid(), contract_id uuid not null references public.contracting_entity_contracts(id) on delete cascade,
  group_code text not null references clinic_prices.service_groups(code), source text not null, source_list_id uuid references clinic_prices.lists(id),
  adjust_percent numeric(7,3) not null default 0 check (adjust_percent between -100 and 1000), rounding numeric(8,2) not null default 0.01 check (rounding > 0),
  notes text not null default '', created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id), updated_at timestamptz, fixed_price numeric(14,2), unique (contract_id, group_code),
  constraint contract_price_rules_source_kind check (source in ('center','list','fixed')),
  constraint contract_price_rules_fixed_price check ((source = 'fixed') = (fixed_price is not null and fixed_price > 0)));
create table clinic_prices.rule_audit(id bigint generated always as identity primary key, actor_id uuid not null references public.admins(id), action text not null,
  contract_id uuid, details jsonb not null, created_at timestamptz not null default now());
create or replace function clinic_prices.resolve_explicit_list(p_service uuid, p_base numeric, p_date date, p_list uuid) returns jsonb language sql stable as $$
  select jsonb_build_object('price', fixed_price, 'source', 'list', 'reason', 'لايحة الشركة') from clinic_prices.items where list_id = p_list and service_id = p_service $$;
create or replace function clinic_prices.resolve_before_offer(p_service uuid, p_base numeric, p_date date, p_contract uuid) returns jsonb language plpgsql stable as $$
begin if p_contract is not null then
  if exists (select 1 from public.contracting_entity_contracts k join clinic_prices.items i on i.list_id = k.price_list_id where k.id = p_contract and i.service_id = p_service) then
    return (select jsonb_build_object('price', i.fixed_price, 'source', 'list') from public.contracting_entity_contracts k join clinic_prices.items i on i.list_id = k.price_list_id where k.id = p_contract and i.service_id = p_service);
  end if;
  if exists (select 1 from public.contracting_entity_contracts where id = p_contract and price_list_id is not null) then raise exception 'blocked'; end if;
  end if;
  return jsonb_build_object('price', p_base, 'source', 'base'); end $$;

`;
const fn=(file,name,end='end $$;')=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),s=t.indexOf('create or replace function '+name);assert(s>=0,name);return t.slice(s,t.indexOf(end,s)+end.length);};
const A='a0000000-0000-4000-8000-00000000000',K='c0000000-0000-4000-8000-00000000000',V='5e000000-0000-4000-8000-00000000000',L='11000000-0000-4000-8000-00000000000',D='2030-06-01';
(async()=>{const db=new PGlite();await db.exec(SEED);
 await db.exec(fn('20261127330000_contract_price_rules.sql','clinic_prices.service_group'));await db.exec(fn('20261128230000_contract_price_rules_ui.sql','clinic_prices.can_edit_contract_rules'));
 for(const n of ['clinic_prices.resolve_contract_rules','public.contract_price_rules_command'])await db.exec(fn('20261128240000_contract_price_rules_fixed.sql',n));
 await db.exec(`insert into public.admins values ('${A}1','${A}1','super_admin',true,'مدير تجريبي'),('${A}2','${A}2','reception',true,'استقبال تجريبي');
  insert into clinic_prices.service_group_categories values ('قسم الكشف','consult'),('قسم المعمل','lab'),('قسم الأشعة','radiology'),('قسم الأسنان','dental');
  insert into public.pricing_services(id,canonical_code,name,category,base_price) values ('${V}1','T-1','كشف تجريبي','قسم الكشف',111),('${V}2','T-2','تحليل تجريبي','قسم المعمل',77),('${V}3','T-3','أشعة تجريبية','قسم الأشعة',99),('${V}4','T-4','حشو تجريبي','قسم الأسنان',55);
  insert into public.contracting_entities(id,name) values ('e0000000-0000-4000-8000-000000000001','شركة تجريبية');
  insert into clinic_prices.lists(id,name,status) values ('${L}1','لايحة تجريبية','active'),('${L}2','استثناءات تجريبية','active');
  insert into clinic_prices.items(list_id,service_id,fixed_price) values ('${L}1','${V}2',40),('${L}2','${V}4',33);
  insert into public.contracting_entity_contracts(id,entity_id,start_date,end_date,status,booking_billing_kind,booking_coverage,price_list_id,price_list_link_status) values
   ('${K}1','e0000000-0000-4000-8000-000000000001','2030-01-01','2030-12-31','active','insurer',60,'${L}2','active'),('${K}2','e0000000-0000-4000-8000-000000000001','2030-01-01',null,'active','discount',0,null,'pending')`);
 const as=u=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[u]),cmd=async(a,p)=>(await db.query('select public.contract_price_rules_command($1,$2) v',[a,p])).rows[0].v;
 const price=async(v,k=1,d=D)=>(await db.query('select clinic_prices.resolve_contract_rules($1,(select base_price from public.pricing_services where id=$1),$2,$3) v',[V+v,d,K+k])).rows[0].v,rule=(g,o)=>cmd('set_rule',{contract_id:K+'1',group_code:g,...o});
 await as(A+'2');await assert.rejects(()=>rule('lab',{source:'center'}),/لمسؤول التعاقدات/,'reception cannot edit');
 await as(A+'1');assert.equal(await price(1),null,'a contract with no rules prices as before');
 await rule('consult',{source:'center',adjust_percent:-10,rounding:1});await rule('lab',{source:'list',source_list_id:L+'1',adjust_percent:15,rounding:5});await rule('radiology',{source:'fixed',fixed_price:44,adjust_percent:20});
 let r=await price(1);assert.deepEqual([+r.price,+r.source_price,+r.coverage],[100,111,60],'centre price less a percent, rounded; insurer coverage');
 assert.equal(+(await price(2)).price,45,'list price plus a percent, rounded to the step');assert.equal(+(await price(3)).price,44,'a fixed group price ignores the percent');
 r=await price(4);assert.deepEqual([+r.price,r.rule],[33,'exception'],"an item on the contract's own list wins");
 assert.equal(await price(1,2),null,'another contract is not touched');await assert.rejects(()=>price(1,1,'2031-01-01'),/غير ساري/);
 await cmd('delete_rule',{contract_id:K+'1',group_code:'lab'});await assert.rejects(()=>price(2),/مش في عقد الجهة/,'no rule → refused, never the cash price');
 await cmd('map_service',{service_id:V+'2',group_code:'radiology'});assert.equal(+(await price(2)).price,44,'one service mapped to another group');
 await cmd('set_admin_fee',{contract_id:K+'1',admin_fee_percent:8});assert.equal(+(await price(1)).admin_fee_percent,8);
 await assert.rejects(()=>rule('lab',{source:'fixed'}),/السعر الثابت/);await assert.rejects(()=>rule('lab',{source:'center',adjust_percent:-101}),/-100/);await assert.rejects(()=>cmd('set_admin_fee',{contract_id:K+'1',admin_fee_percent:101}),/0 لـ 100/);
 assert.equal((await db.query('select count(*)::int n from clinic_prices.rule_audit')).rows[0].n,6,'every change is logged');
 await db.close();console.log('PASS contract price rules: centre / list / fixed / own list, refusals, permission, admin fee, audit');
})().catch(e=>{console.error(e.message);process.exit(1);});
