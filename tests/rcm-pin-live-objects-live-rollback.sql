-- Live dry-run for 20261212990000_rcm_pin_live_objects.sql («تثبيت كائنات RCM الحية في الريبو») — self-contained, READ-ONLY IN EFFECT:
-- 1) takes a schema FINGERPRINT (md5 of columns, constraints, indexes, RLS flags, policies, triggers, grants, row counts) of every table the migration touches,
-- 2) runs the migration body verbatim (without begin/commit),
-- 3) takes the fingerprint again and RAISES if anything differs (so the dry-run itself proves the migration is a no-op on this database),
-- 4) ROLLBACK. Nothing stays either way. Reads no patient rows (counts only).
begin;
set local lock_timeout = '5s';
create temp table _fp(stage text primary key, h text, detail text) on commit drop;
create or replace function pg_temp.rcm_fp() returns table(h text, detail text) language sql as $f$
  with t(rel) as (values ('public.insurance_plans'),('public.insurance_plan_service_rules'),('public.contract_patient_links'),
        ('public.patient_visits'),('public.contracting_entities'),('clinic_finance.insurance_claims')),
  r as (select rel, to_regclass(rel) as oid from t),
  cols as (select r.rel, string_agg(a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull||':'||coalesce(pg_get_expr(d.adbin,d.adrelid),''), ',' order by a.attname) x
           from r join pg_attribute a on a.attrelid=r.oid and a.attnum>0 and not a.attisdropped left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum group by r.rel),
  cons as (select r.rel, string_agg(c.conname||':'||pg_get_constraintdef(c.oid), ',' order by c.conname) x from r join pg_constraint c on c.conrelid=r.oid group by r.rel),
  idx as (select r.rel, string_agg(i.indexname||':'||i.indexdef, ',' order by i.indexname) x from r join pg_indexes i on (i.schemaname||'.'||i.tablename)=r.rel group by r.rel),
  rls as (select r.rel, c.relrowsecurity::text||c.relforcerowsecurity::text x from r join pg_class c on c.oid=r.oid),
  pol as (select r.rel, string_agg(p.policyname||':'||p.permissive||':'||p.cmd||':'||coalesce(p.qual,'')||':'||coalesce(p.with_check,''), ',' order by p.policyname) x from r join pg_policies p on (p.schemaname||'.'||p.tablename)=r.rel group by r.rel),
  trg as (select r.rel, string_agg(t.tgname||':'||pg_get_triggerdef(t.oid), ',' order by t.tgname) x from r join pg_trigger t on t.tgrelid=r.oid and not t.tgisinternal group by r.rel),
  gr as (select r.rel, string_agg(g.grantee||':'||g.privilege_type, ',' order by g.grantee, g.privilege_type) x from r join information_schema.role_table_grants g on (g.table_schema||'.'||g.table_name)=r.rel group by r.rel),
  parts as (select r.rel, coalesce(cols.x,'-')||'|'||coalesce(cons.x,'-')||'|'||coalesce(idx.x,'-')||'|'||coalesce(rls.x,'-')||'|'||coalesce(pol.x,'-')||'|'||coalesce(trg.x,'-')||'|'||coalesce(gr.x,'-') p
            from r left join cols using(rel) left join cons using(rel) left join idx using(rel) left join rls using(rel) left join pol using(rel) left join trg using(rel) left join gr using(rel))
  select md5(string_agg(rel||'='||md5(p), ';' order by rel)), string_agg(rel||'='||md5(p), E'\n' order by rel) from parts
$f$;
create or replace function pg_temp.rcm_counts() returns text language plpgsql as $f$
declare rel text; n bigint; out text := '';
begin
  foreach rel in array array['public.insurance_plans','public.insurance_plan_service_rules','public.contract_patient_links','clinic_finance.insurance_claims','public.contracting_entities','public.patient_visits'] loop
    if to_regclass(rel) is null then out := out||'-,'; else execute format('select count(*) from %s', rel) into n; out := out||n||','; end if;
  end loop;
  return out;
end $f$;
insert into _fp select 'before', h||'|'||pg_temp.rcm_counts(), detail from pg_temp.rcm_fp();

-- ===== migration 20261212990000 body (verbatim, without begin/commit) =====
-- >>> body (copied verbatim into tests/rcm-pin-live-objects-live-rollback.sql) >>>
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
-- <<< end of migration body <<<

insert into _fp select 'after', h||'|'||pg_temp.rcm_counts(), detail from pg_temp.rcm_fp();
select stage, h from _fp order by stage;
do $chk$
declare b text; a text; bd text; ad text;
begin
  select h, detail into b, bd from _fp where stage='before'; select h, detail into a, ad from _fp where stage='after';
  if b is distinct from a then
    raise exception 'RCM P0 NOT a no-op: fingerprint changed. before=% after=% -- before detail: % -- after detail: %', b, a, bd, ad;
  end if;
  raise notice 'RCM P0 OK: schema fingerprint + row counts identical before/after (%).', b;
end
$chk$;
rollback;
