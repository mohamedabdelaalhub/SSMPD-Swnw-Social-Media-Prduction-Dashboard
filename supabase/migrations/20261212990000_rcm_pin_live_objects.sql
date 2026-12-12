-- RCM phase 0 (owner 2026-12-12, docs/RCM-PHASE0-ARCHITECTURE.md): PIN into the repo objects that already exist LIVE but have no
-- CREATE/ALTER under supabase/migrations (only supabase/live-capture, or the loose scripts supabase/contracting_entities*.sql).
-- This is a NO-OP on the live database: every statement is "if not exists" or guarded by a catalog check, nothing is dropped,
-- updated, deleted or inserted, no grants and no policies are changed. On a fresh database it creates the same shape live has.
-- Shape source: read-only capture of 2026-12-12 (docs/module-chats/readonly/rcm-p0-live-shape.sql).
--   public.insurance_plans, public.insurance_plan_service_rules,
--   public.contract_patient_links.insurance_plan_id, public.patient_visits.insurance_plan_id,
--   public.contracting_entities.receivable_account_code,
--   clinic_finance.insurance_claims.{contract_id,insurance_plan_id,service_id,center_price,contracted_price,contractual_discount,
--     patient_copay,receivable_account_code,collected_amount,status,updated_at}.
begin;
set local lock_timeout = '5s';

create table if not exists public.insurance_plans (
  id uuid not null default gen_random_uuid(),
  contract_id uuid not null,
  name text not null,
  code text not null,
  price_list_id uuid,
  copay_type text not null default 'none'::text,
  copay_value numeric(14,2) not null default 0,
  valid_from date not null default current_date,
  valid_to date,
  active boolean not null default true,
  notes text not null default ''::text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint insurance_plans_code_unique unique (contract_id, code),
  constraint insurance_plans_contract_id_fkey foreign key (contract_id) references public.contracting_entity_contracts(id) on delete cascade,
  constraint insurance_plans_copay_type_check check (copay_type = any (array['none'::text,'percentage'::text,'fixed'::text])),
  constraint insurance_plans_copay_value_check check (copay_value >= 0),
  constraint insurance_plans_created_by_fkey foreign key (created_by) references public.admins(id),
  constraint insurance_plans_dates_valid check (valid_to is null or valid_to >= valid_from),
  constraint insurance_plans_none_zero check (copay_type <> 'none'::text or copay_value = 0),
  constraint insurance_plans_percent_valid check (copay_type <> 'percentage'::text or copay_value <= 100),
  constraint insurance_plans_pkey primary key (id),
  constraint insurance_plans_price_list_id_fkey foreign key (price_list_id) references clinic_prices.lists(id)
);
create index if not exists insurance_plans_contract_idx on public.insurance_plans using btree (contract_id, active, valid_from, valid_to);
create index if not exists insurance_plans_created_by_idx on public.insurance_plans using btree (created_by) where created_by is not null;
create index if not exists insurance_plans_price_list_idx on public.insurance_plans using btree (price_list_id) where price_list_id is not null;

create table if not exists public.insurance_plan_service_rules (
  id uuid not null default gen_random_uuid(),
  plan_id uuid not null,
  service_id uuid not null,
  copay_type text not null default 'inherit'::text,
  copay_value numeric(14,2) not null default 0,
  notes text not null default ''::text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint insurance_plan_service_percent_valid check (copay_type <> 'percentage'::text or copay_value <= 100),
  constraint insurance_plan_service_rule_unique unique (plan_id, service_id),
  constraint insurance_plan_service_rules_copay_type_check check (copay_type = any (array['inherit'::text,'none'::text,'percentage'::text,'fixed'::text])),
  constraint insurance_plan_service_rules_copay_value_check check (copay_value >= 0),
  constraint insurance_plan_service_rules_created_by_fkey foreign key (created_by) references public.admins(id),
  constraint insurance_plan_service_rules_pkey primary key (id),
  constraint insurance_plan_service_rules_plan_id_fkey foreign key (plan_id) references public.insurance_plans(id) on delete cascade,
  constraint insurance_plan_service_rules_service_id_fkey foreign key (service_id) references public.pricing_services(id) on delete cascade,
  constraint insurance_plan_service_zero_valid check (copay_type <> all (array['inherit'::text,'none'::text]) or copay_value = 0)
);
create index if not exists insurance_plan_rules_created_by_idx on public.insurance_plan_service_rules using btree (created_by) where created_by is not null;
create index if not exists insurance_plan_rules_plan_idx on public.insurance_plan_service_rules using btree (plan_id, service_id);
create index if not exists insurance_plan_rules_service_idx on public.insurance_plan_service_rules using btree (service_id);

alter table public.contract_patient_links add column if not exists insurance_plan_id uuid;
alter table public.patient_visits add column if not exists insurance_plan_id uuid;
alter table public.contracting_entities add column if not exists receivable_account_code text;
alter table clinic_finance.insurance_claims
  add column if not exists contract_id uuid,
  add column if not exists insurance_plan_id uuid,
  add column if not exists service_id uuid,
  add column if not exists center_price numeric(14,2),
  add column if not exists contracted_price numeric(14,2),
  add column if not exists contractual_discount numeric(14,2) not null default 0,
  add column if not exists patient_copay numeric(14,2) not null default 0,
  add column if not exists receivable_account_code text,
  add column if not exists collected_amount numeric(14,2) not null default 0,
  add column if not exists status text not null default 'submitted'::text,
  add column if not exists updated_at timestamptz not null default now();

-- constraints on added columns: added only when no constraint with that name exists on the table (live already has all of them)
do $pin$
declare r record;
begin
  for r in select * from (values
    ('public.contract_patient_links'::regclass, 'contract_patient_links_insurance_plan_id_fkey', 'foreign key (insurance_plan_id) references public.insurance_plans(id)'),
    ('public.contracting_entities'::regclass, 'contracting_entities_receivable_account_code_fkey', 'foreign key (receivable_account_code) references clinic_finance.accounts(code)'),
    ('clinic_finance.insurance_claims'::regclass, 'insurance_claims_contract_id_fkey', 'foreign key (contract_id) references public.contracting_entity_contracts(id)'),
    ('clinic_finance.insurance_claims'::regclass, 'insurance_claims_insurance_plan_id_fkey', 'foreign key (insurance_plan_id) references public.insurance_plans(id)'),
    ('clinic_finance.insurance_claims'::regclass, 'insurance_claims_service_id_fkey', 'foreign key (service_id) references public.pricing_services(id)'),
    ('clinic_finance.insurance_claims'::regclass, 'insurance_claims_receivable_account_code_fkey', 'foreign key (receivable_account_code) references clinic_finance.accounts(code)'),
    ('clinic_finance.insurance_claims'::regclass, 'insurance_claims_status_check', 'check (status = any (array[''submitted''::text,''partially_collected''::text,''collected''::text,''cancelled''::text]))')
  ) as t(rel, cname, def) loop
    if not exists (select 1 from pg_constraint where conrelid = r.rel and conname = r.cname) then
      execute format('alter table %s add constraint %I %s', r.rel, r.cname, r.def);
    end if;
  end loop;
end
$pin$;

create index if not exists contract_patient_links_plan_idx on public.contract_patient_links using btree (insurance_plan_id);
create index if not exists contracting_entities_receivable_account_idx on public.contracting_entities using btree (receivable_account_code) where receivable_account_code is not null;
create index if not exists insurance_claims_contract_idx on clinic_finance.insurance_claims using btree (contract_id, status, created_at);
create index if not exists insurance_claims_plan_idx on clinic_finance.insurance_claims using btree (insurance_plan_id);
create index if not exists insurance_claims_receivable_account_idx on clinic_finance.insurance_claims using btree (receivable_account_code) where receivable_account_code is not null;
create index if not exists insurance_claims_service_idx on clinic_finance.insurance_claims using btree (service_id) where service_id is not null;

-- RLS: live has it enabled on both new tables + the shared AI-block restrictive policy (nothing else — access is through SECURITY DEFINER RPCs).
do $pin$
declare t text;
begin
  foreach t in array array['insurance_plans','insurance_plan_service_rules'] loop
    if not (select c.relrowsecurity from pg_class c where c.oid = format('public.%I', t)::regclass) then
      execute format('alter table public.%I enable row level security', t);
    end if;
    if to_regprocedure('public.instinct_not_ai()') is not null
       and not exists (select 1 from pg_policies where schemaname = 'public' and tablename = t and policyname = 'instinct_ai_block') then
      execute format('create policy instinct_ai_block on public.%I as restrictive for all to authenticated using ((select public.instinct_not_ai())) with check ((select public.instinct_not_ai()))', t);
    end if;
  end loop;
end
$pin$;
commit;
