// ci:fast
// Migrations 20261210010000_contract_volume_tiers_yearly and 20261210200000_claim_admin_fee_used_contract on PGlite. Every entity, percent and
// amount here is INVENTED. Checks: yearly tiers never enter the monthly incentive or settlement; the migration's rollback refuses while
// yearly tiers exist; both live-rollback files are all PASS on the pre-migration bodies; 20261210200000 is idempotent, rolls back exactly and
// refuses a changed body.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const SEED=String.raw`create role anon; create role authenticated;
create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, name text, created_at timestamptz default now());
create table public.admin_extra_roles(admin_id uuid, role text);
create or replace function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = auth.uid() and active limit 1 $$;
create or replace function public.has_role(r text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where user_id = auth.uid() and active and role = r) $$;
create or replace function public.can_manage_contracting_entities() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('contract_manager') $$;
create or replace function public.can_approve_contracts() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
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
create schema if not exists clinic_reception;
create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(), mode text, created_at timestamptz default now());
insert into clinic_reception.workspaces(mode) values ('live');
create table clinic_reception.entities(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, kind text, contracting_entity_id uuid);
create table clinic_reception.entity_contracts(id uuid primary key default gen_random_uuid(), workspace_id uuid not null, entity_id uuid not null, service_code text not null, price numeric not null,
  coverage numeric not null, valid_from date not null, valid_to date not null, reference text not null, terms text not null, status text not null default 'pending', created_by uuid not null, external_contract_id uuid);
create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(), workspace_id uuid not null, patient_id uuid not null, order_id uuid, kind text not null, amount numeric not null,
  description text not null, invoice_no bigint not null, created_at timestamptz not null default now());
create table clinic_reception.order_quotes(order_id uuid primary key, workspace_id uuid not null, contract_id uuid not null references clinic_reception.entity_contracts(id), snapshot jsonb not null,
  authorization_ref text not null, quoted_by uuid not null, quoted_at timestamptz default now());
create table clinic_reception.claims(id uuid primary key default gen_random_uuid(), workspace_id uuid not null, invoice_id uuid not null references clinic_reception.invoices(id),
  entity_id uuid not null references clinic_reception.entities(id), amount numeric not null, authorization_ref text not null, snapshot jsonb not null);
CREATE OR REPLACE FUNCTION clinic_reception.claim_admin_fee(p_claim uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare cl record; pct numeric;
begin
  select c.id, c.amount, i.created_at, e.contracting_entity_id into cl from clinic_reception.claims c join clinic_reception.entities e on e.id = c.entity_id
    join clinic_reception.invoices i on i.id = c.invoice_id where c.id = p_claim;
  if not found then return null; end if;
  select k.admin_fee_percent into pct from public.contracting_entity_contracts k
   where k.entity_id = cl.contracting_entity_id and k.status in ('active','expired')
     and (cl.created_at at time zone 'Africa/Cairo')::date between k.start_date and coalesce(k.end_date, '9999-12-31')
   order by k.start_date desc limit 1;
  return jsonb_build_object('percent', coalesce(pct, 0), 'amount', round(cl.amount * coalesce(pct, 0) / 100, 2));
end $function$;
`;
const DATA=`insert into public.admins values ('a0000000-0000-4000-8000-000000000001','a1111111-1111-4111-8111-111111111111','super_admin',true,'مدير تجريبي'),
  ('a0000000-0000-4000-8000-000000000002','a2222222-2222-4222-8222-222222222222','reception',true,'استقبال تجريبي');
insert into public.contracting_entities(id,name,entity_type,category) values ('e0000000-0000-4000-8000-000000000001','شركة تجريبية','other','insurance'),('e0000000-0000-4000-8000-000000000002','جهة تجريبية','other','unions');
insert into public.contracting_incentive_tiers(entity_id,preset_key,min_amount,max_amount,rate_percent,sort_order) values (null,'standard',0,1000,1,1),(null,'standard',1000,null,2,2),
  ('e0000000-0000-4000-8000-000000000002',null,0,null,4,1);`;
const rows=r=>r.filter(x=>x.rows&&x.rows.length),M='supabase/migrations/',R='supabase/rollbacks/',read=f=>fs.readFileSync(f,'utf8');
const refuses=async(db,sql,re,label)=>{let msg=null;try{await db.exec(sql);}catch(e){msg=e.message;await db.exec('rollback').catch(()=>{});}assert(msg&&re.test(msg),label+' must be refused, got '+msg);};
async function fresh(){const db=new PGlite();await db.exec(SEED);await db.exec(DATA);return db;}
(async()=>{
  let db=await fresh();const E1='e0000000-0000-4000-8000-000000000001',E2='e0000000-0000-4000-8000-000000000002';
  await db.exec(read(M+'20261210010000_contract_volume_tiers_yearly.sql'));
  assert.deepEqual((await db.query('select distinct period_basis b from public.contracting_incentive_tiers')).rows,[{b:'monthly'}],'existing tiers stay monthly');
  await db.exec(`insert into public.contracting_incentive_tiers(entity_id,preset_key,min_amount,max_amount,rate_percent,sort_order,period_basis) values ('${E1}','insurer_yearly_cashback',0,null,9,1,'yearly'),('${E2}','insurer_yearly_cashback',0,null,9,2,'yearly');
    insert into public.contracting_partner_transactions(entity_id,collected_amount,refunded_amount,eligible,transaction_date) select e::uuid,1000,0,true,(now() at time zone 'Africa/Cairo')::date from unnest(array['${E1}','${E2}']) e;
    select set_config('request.jwt.claim.sub','a1111111-1111-4111-8111-111111111111',false);`);
  const inc=async e=>Number((await db.query('select public.contracting_progressive_incentive(1000,$1) v',[e])).rows[0].v),settle=async e=>Number((await db.query('select public.contracting_create_settlement_before_money_scope($1) v',[e])).rows[0].v.incentive_amount);
  assert.deepEqual([await inc(E1),await settle(E1),await inc(E2),await settle(E2)],[0,0,40,40],'yearly only → 0; monthly + yearly → the monthly tier alone');
  await refuses(db,"insert into public.contracting_incentive_tiers(rate_percent,period_basis) values (1,'weekly')",/period_basis/,'unknown period');
  await refuses(db,read(R+'20261210010000_contract_volume_tiers_yearly.rollback.sql'),/yearly volume tiers exist/,'migration rollback with yearly tiers');
  await db.close();
  // live test of the migration, on the pre-migration (live 2026-12-09) incentive functions
  db=await fresh();
  const live=fs.readFileSync('supabase/rollbacks/20261210010000_contract_volume_tiers_yearly.rollback.sql','utf8');
  await db.exec(live.slice(live.indexOf('create or replace function public.contracting_progressive_incentive'),live.indexOf('alter table public.contracting_incentive_tiers drop constraint')).replace(/revoke all on function[^;]*;/,''));
  await db.exec(`create function public.contracting_create_settlement(p_entity uuid, p_month date default null) returns jsonb language plpgsql security definer as $$ begin return public.contracting_create_settlement_before_money_scope(p_entity,p_month); end $$;`);
  const lr=rows(await db.exec(fs.readFileSync('tests/contract-volume-tiers-yearly-live-rollback.sql','utf8')));
  for(const x of lr.find(t=>'result' in t.rows[0]).rows)assert.equal(x.result,'PASS','live test step '+x.n+' '+x.step+' → '+x.detail);
  assert.equal((await db.query("select count(*)::int n from information_schema.columns where table_name='contracting_incentive_tiers' and column_name='period_basis'")).rows[0].n,0,'live test ends ROLLBACK');
  await db.close();
  // claim admin fee from the contract actually used (20261210200000): its live test on the live body, then idempotence / rollback
  db=await fresh();
  const cr=rows(await db.exec(fs.readFileSync('tests/claim-admin-fee-used-contract-live-rollback.sql','utf8')));
  const crt=cr.find(t=>'result' in t.rows[0]).rows;assert.equal(crt.length,8);
  for(const x of crt)assert.equal(x.result,'PASS','claim fee live test step '+x.n+' '+x.step+' → '+x.detail);
  const fnsrc=async()=>(await db.query("select prosrc from pg_proc where oid='clinic_reception.claim_admin_fee(uuid)'::regprocedure")).rows[0].prosrc;
  const before=await fnsrc();
  await db.exec(fs.readFileSync('supabase/migrations/20261210200000_claim_admin_fee_used_contract.sql','utf8'));
  const after=await fnsrc();assert.notEqual(after,before);
  await db.exec(fs.readFileSync('supabase/migrations/20261210200000_claim_admin_fee_used_contract.sql','utf8'));assert.equal(await fnsrc(),after,'migration idempotent');
  await db.exec(fs.readFileSync('supabase/rollbacks/20261210200000_claim_admin_fee_used_contract.rollback.sql','utf8'));assert.equal(await fnsrc(),before,'rollback restores');
  await db.exec("create or replace function clinic_reception.claim_admin_fee(p_claim uuid) returns jsonb language sql as $$ select '{}'::jsonb $$");
  await refuses(db,fs.readFileSync('supabase/migrations/20261210200000_claim_admin_fee_used_contract.sql','utf8'),/anchor found 0 times/,'migration on a changed body');
  await db.close();
  console.log('contract-yearly-tiers-claim-fee-sql: OK (yearly tiers stay out of the monthly figures, rollback refused while they exist, live tests of 20261210010000 and 20261210200000 all PASS)');
})().catch(e=>{console.error(e.message);process.exit(1);});
