// supabase/ops/20261209_contracts_excel{,_dry_run}.sql + migration 20261210010000_contract_volume_tiers_yearly on PGlite.
// The contract-pricing functions are the REAL ones from the migrations (service_group, can_edit_contract_rules,
// resolve_contract_rules, contract_price_rules_command); tables, permissions and resolve() are minimal stand-ins, seeded with the
// live ids / names / rules / list items read on 2026-12-09/10 (no patient data). Checks: the apply refuses before the migration; the dry run's
// (step, ok, detail) table is all true and leaves nothing; the apply then lands; a second apply / dry run is refused; the
// migration's rollback refuses while yearly tiers exist; tests/contract-volume-tiers-yearly-live-rollback.sql is all PASS on a
// fresh database with the live (pre-migration) bodies of the two incentive functions; tests/claim-admin-fee-used-contract-live-rollback.sql
// is all PASS on the live claim_admin_fee body, and 20261210200000 is idempotent, rolls back exactly and refuses a changed body.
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
const DATA=String.raw`insert into public.admins values ('bd5a528f-af8d-4ada-afe9-ce64e68b1d92','11111111-1111-4111-8111-111111111111','super_admin',true,'owner'),
  ('22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333','reception',true,'rec');
insert into clinic_prices.service_group_categories values ('خدمات الكشف','consult'),('الاسنان','dental'),('التحاليل','lab'),('الاشعة','radiology'),('العلاج الطبيعي','physio'),('الطوارئ','emergency'),('العظام','clinics');
insert into public.pricing_services(id,canonical_code,name,category,base_price) values
 ('1afb3b14-508c-4b81-880f-2a47b5a471f4','SVC-0001371','كشف الأخصائي','خدمات الكشف',500),
 ('b45d4577-c34b-4064-8dd4-208c2a0a1f7b','SVC-0001372','كشف الاستشاري','خدمات الكشف',600),
 ('7c5afa3c-dcc6-4203-a771-6772a66a8d12','SVC-0001373','كشف الأسنان','خدمات الكشف',350),
 ('dcfd7449-d5f3-4bb2-8fea-1d4c35ab44db','SVC-0001384','كشف أخصائي أمراض الدم والمناعة','خدمات الكشف',800),
 ('e2ae44da-8306-44c3-b1e2-45bb4579ca96','SVC-0001380','كشف استشاري الأمراض النفسية','خدمات الكشف',800),
 ('d473662e-c053-4f88-8a84-df4f46cf5f53','SVC-0001369','رسوم تسجيل المريض','خدمات الكشف',50),
 ('aaaa0001-0000-4000-8000-000000000001','SVC-9000001','CBC','التحاليل',200),
 ('aaaa0001-0000-4000-8000-000000000002','SVC-9000002','حشو','الاسنان',800),
 ('aae9fa3f-a51d-44d9-83e9-b8538b05b7bc','SVC-0001166','جلسة علاج طبيعي','العلاج الطبيعي',500),
 ('b49857a5-4457-4fa3-875d-768a2d37aafb','SVC-0001169','جلسة كشف وتقييم علاج طبيعي','العلاج الطبيعي',500);
-- lists
insert into clinic_prices.lists(id,name,status,list_kind,issue_year,contract_id) values
 ('b6bdacd9-8693-4ebb-8699-883bf359bedc','لائحة نقابة الأطباء 2023','draft','reference',2023,null),
 ('708a29bf-9b91-458e-9d56-39a742fdb107','لائحة نقابة الأطباء 2024','draft','reference',2024,null),
 ('5f9167a0-bec6-4097-9658-8dbb7050889a','لائحة نقابة الأطباء 2025','draft','reference',2025,null),
 ('3426ff70-97ba-425e-908d-e8fff6353c7e','لائحة نقابة الأطباء 2026','draft','reference',2026,null),
 ('0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6','لائحة أسعار سونو 2026 — مرجع التعاقدات','active','reference',2026,null),
 ('0f6bee47-14e3-4a5a-b53e-e2843ad203e5','قائمة أسعار صحة وان','active','reference',2026,'2fc8078a-9a37-41ed-a446-f5caf2b07ff4'),
 ('85d30f15-4b99-4259-bf73-f6aa12ae81c2','قائمة أسعار مصر هيلث كير','active','reference',2026,'8463d86c-e84a-4aed-b419-a129d880440c'),
 ('204a6972-c817-4074-a1dd-c3ff1c8fc3b9','قائمة أسعار شركة ميد نت','active','reference',2026,'1c1b0ccc-d948-4ed9-8989-97c47a37e636'),
 ('9a06e47f-ea94-4f0e-9585-310556696b0a','قائمة أسعار ميد شور','active','reference',2026,'2916c549-915f-426b-a868-ec0b50f4ddcc'),
 ('72d6419a-22e1-4255-be9d-aac9be684a8c','قائمة أسعار نقابة الاطباء 2026','active','reference',2026,'652f7ae1-aa7f-42dd-a753-ce92a2f1b126'),
 ('80be4064-7d30-414b-87de-c665a89306cb','قائمة أسعار نقابة المهندسين 2026','active','reference',2026,'4637310c-69c3-4c9b-99f1-1b6e063b3c61'),
 ('4385028b-1133-43e4-9e1c-8ec53f16e616','قائمة أسعار مصر لتامينات الحياة','active','reference',2026,'ee8c1760-1be7-4769-a865-b3ff7b25662d');
insert into clinic_prices.sections(list_id,name) values ('0f6bee47-14e3-4a5a-b53e-e2843ad203e5','الكشف');
insert into clinic_prices.items(list_id,service_id,fixed_price) select '0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6', id, base_price from public.pricing_services;
insert into clinic_prices.items(id,list_id,service_id,fixed_price) select i, l, s, p from (values
 ('9e62ac51-f0e5-409f-ac0e-cfb2aba34561'::uuid,'0f6bee47-14e3-4a5a-b53e-e2843ad203e5'::uuid,'1afb3b14-508c-4b81-880f-2a47b5a471f4'::uuid,300),
 ('45d80a0f-dde7-4476-9876-b9f7726acc19','0f6bee47-14e3-4a5a-b53e-e2843ad203e5','b45d4577-c34b-4064-8dd4-208c2a0a1f7b',300),
 ('8c967953-274f-4c69-9b33-524277d2c9af','0f6bee47-14e3-4a5a-b53e-e2843ad203e5','e2ae44da-8306-44c3-b1e2-45bb4579ca96',300),
 ('f9013caa-2243-4a36-8fcb-adb0a3384b34','0f6bee47-14e3-4a5a-b53e-e2843ad203e5','aae9fa3f-a51d-44d9-83e9-b8538b05b7bc',100),
 (gen_random_uuid(),'85d30f15-4b99-4259-bf73-f6aa12ae81c2','7c5afa3c-dcc6-4203-a771-6772a66a8d12',50),(gen_random_uuid(),'85d30f15-4b99-4259-bf73-f6aa12ae81c2','aaaa0001-0000-4000-8000-000000000001',90),
 (gen_random_uuid(),'204a6972-c817-4074-a1dd-c3ff1c8fc3b9','7c5afa3c-dcc6-4203-a771-6772a66a8d12',30),(gen_random_uuid(),'204a6972-c817-4074-a1dd-c3ff1c8fc3b9','e2ae44da-8306-44c3-b1e2-45bb4579ca96',250),
 ('5eb823f8-3ed4-4754-89aa-32ca2e2604e9','204a6972-c817-4074-a1dd-c3ff1c8fc3b9','aae9fa3f-a51d-44d9-83e9-b8538b05b7bc',60),
 ('e1886f8b-c2a2-43c5-b351-798422ea83f0','204a6972-c817-4074-a1dd-c3ff1c8fc3b9','b49857a5-4457-4fa3-875d-768a2d37aafb',120),
 (gen_random_uuid(),'9a06e47f-ea94-4f0e-9585-310556696b0a','e2ae44da-8306-44c3-b1e2-45bb4579ca96',250),(gen_random_uuid(),'9a06e47f-ea94-4f0e-9585-310556696b0a','aaaa0001-0000-4000-8000-000000000001',110),
 ('b59f6f40-8281-453c-ae06-d1d1f21bfcec','9a06e47f-ea94-4f0e-9585-310556696b0a','b49857a5-4457-4fa3-875d-768a2d37aafb',120),
 (gen_random_uuid(),'72d6419a-22e1-4255-be9d-aac9be684a8c','1afb3b14-508c-4b81-880f-2a47b5a471f4',230),(gen_random_uuid(),'80be4064-7d30-414b-87de-c665a89306cb','1afb3b14-508c-4b81-880f-2a47b5a471f4',150),
 (gen_random_uuid(),'4385028b-1133-43e4-9e1c-8ec53f16e616','aaaa0001-0000-4000-8000-000000000001',95),
 (gen_random_uuid(),'708a29bf-9b91-458e-9d56-39a742fdb107','aaaa0001-0000-4000-8000-000000000001',120)) v(i,l,s,p);
-- entities + contracts (ids as on live 2026-12-09)
insert into public.contracting_entities(id,name,entity_type,category) values
 ('bbe11a38-cf2f-4408-9358-434ba5a6a6bc','نقابة الصحفيين','other','unions'),('0af40dd7-d069-446e-943f-b95baf0122be','لميتلس كير','other','insurance'),
 ('ad0c17c9-edb5-4147-9229-5948a7595ec0','ميدي كونسلت','other','insurance'),('73683395-3027-48c6-a594-daf35fb261e8','ميد شور','other','insurance'),
 ('956f2093-7f8d-4379-a67e-cf549ef32c25','صحة وان','other','insurance'),('666bd1c9-0bde-481e-a44b-bfc8e840a935','مصر هيلث كير','other','insurance'),
 ('53e36b00-e5f1-48f0-b90c-56f2b2e5eac6','شركة ميد نت','other','insurance'),('1f597410-ce50-445b-8539-70ef565362b5','نقابة التجاريين','other','unions'),
 ('770dea41-9c34-4811-98a0-6c2ca14ee44f','ميد كارد','other','insurance'),('87b0ef5f-3503-4ca8-996e-b374c8d62532','selektiv','other','insurance'),
 ('ee3c6b17-c735-43c3-91f6-93fa4479a277','عناية Enaya','other','insurance'),('cde8dc16-2e88-4c9d-8a24-e5538152c252','مشروع علاج نقابة الأطباء','other','unions'),
 ('c587de4f-c5cf-465f-93cf-6435a42e6aad','نقابة المهندسين','other','unions'),('c944b291-5c78-409a-b3f3-9a24a69b34a5','مصر لتامينات الحياة','other','insurance'),
 ('5bbab675-27f8-4f80-8dbb-d1006b84889a','2learn academy','nursery','cash');
insert into public.contracting_entity_contracts(id,entity_id,start_date,end_date,status,booking_billing_kind,price_list_id,price_list_link_status,cashback_percent) values
 ('3bf596c1-5f16-4afe-bb08-13689191432c','bbe11a38-cf2f-4408-9358-434ba5a6a6bc','2026-11-30',null,'negotiating','discount',null,'pending',0),
 ('ee573998-675d-42d8-b0c8-710a1c762423','0af40dd7-d069-446e-943f-b95baf0122be','2026-07-28','2027-07-27','negotiating','insurer',null,'pending',0),
 ('3e87729e-f0c2-4fc0-aaa3-7a8b33850170','ad0c17c9-edb5-4147-9229-5948a7595ec0','2026-09-01','2027-09-01','negotiating','insurer',null,'pending',0),
 ('2916c549-915f-426b-a868-ec0b50f4ddcc','73683395-3027-48c6-a594-daf35fb261e8','2026-10-28',null,'active','insurer','9a06e47f-ea94-4f0e-9585-310556696b0a','active',0),
 ('2fc8078a-9a37-41ed-a446-f5caf2b07ff4','956f2093-7f8d-4379-a67e-cf549ef32c25','2026-10-28',null,'active','insurer','0f6bee47-14e3-4a5a-b53e-e2843ad203e5','active',0),
 ('8463d86c-e84a-4aed-b419-a129d880440c','666bd1c9-0bde-481e-a44b-bfc8e840a935','2026-10-28',null,'active','insurer','85d30f15-4b99-4259-bf73-f6aa12ae81c2','active',0),
 ('1c1b0ccc-d948-4ed9-8989-97c47a37e636','53e36b00-e5f1-48f0-b90c-56f2b2e5eac6','2026-10-28',null,'active','insurer','204a6972-c817-4074-a1dd-c3ff1c8fc3b9','active',0),
 ('6382deb4-b557-48b4-bbf2-8ce5d813c6da','1f597410-ce50-445b-8539-70ef565362b5','2026-10-28',null,'negotiating','discount',null,'pending',0),
 ('2322d6cd-919b-49e3-b15a-45cb3367f734','770dea41-9c34-4811-98a0-6c2ca14ee44f','2026-07-15','2027-07-14','negotiating','discount',null,'pending',10),
 ('a4bfc398-31d1-4e26-a1e6-0a36033d4df1','87b0ef5f-3503-4ca8-996e-b374c8d62532','2026-07-15','2027-07-14','negotiating','discount',null,'pending',0),
 ('f7dd0f91-4a9c-4273-a289-f079022272a9','ee3c6b17-c735-43c3-91f6-93fa4479a277','2026-07-27','2027-07-26','negotiating','insurer',null,'pending',0),
 ('652f7ae1-aa7f-42dd-a753-ce92a2f1b126','cde8dc16-2e88-4c9d-8a24-e5538152c252','2026-06-16','2027-06-15','active','insurer','72d6419a-22e1-4255-be9d-aac9be684a8c','active',0),
 ('1f1401fe-07e4-4451-98e4-b961d7b2903d','cde8dc16-2e88-4c9d-8a24-e5538152c252','2023-01-01','2023-12-31','expired','discount',null,'pending',0),
 ('4637310c-69c3-4c9b-99f1-1b6e063b3c61','c587de4f-c5cf-465f-93cf-6435a42e6aad','2026-01-01','2026-12-31','active','discount','80be4064-7d30-414b-87de-c665a89306cb','active',0),
 ('ee8c1760-1be7-4769-a865-b3ff7b25662d','c944b291-5c78-409a-b3f3-9a24a69b34a5','2026-10-28',null,'active','insurer','4385028b-1133-43e4-9e1c-8ec53f16e616','active',0),
 ('c398524d-c821-4858-89bc-1247e8d8e569','5bbab675-27f8-4f80-8dbb-d1006b84889a','2026-09-30','2027-09-28','active','discount',null,'pending',10);
-- existing rules
insert into clinic_prices.contract_price_rules(contract_id,group_code,source,source_list_id,adjust_percent,rounding,created_by)
select k, g, 'list', l, case when k='6382deb4-b557-48b4-bbf2-8ce5d813c6da' and g='consult' then -50 else a end, 1, 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'
from (values ('3bf596c1-5f16-4afe-bb08-13689191432c'::uuid,'0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6'::uuid,-30),('3e87729e-f0c2-4fc0-aaa3-7a8b33850170','0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6',-30),
 ('6382deb4-b557-48b4-bbf2-8ce5d813c6da','0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6',-30),('2322d6cd-919b-49e3-b15a-45cb3367f734','0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6',-25),
 ('a4bfc398-31d1-4e26-a1e6-0a36033d4df1','0bb1bf6a-458b-480b-9b1d-8e6ef30dc8e6',-20),('ee573998-675d-42d8-b0c8-710a1c762423','b6bdacd9-8693-4ebb-8699-883bf359bedc',0),
 ('f7dd0f91-4a9c-4273-a289-f079022272a9','3426ff70-97ba-425e-908d-e8fff6353c7e',0)) v(k,l,a)
cross join unnest(array['consult','lab','radiology','clinics','emergency','dental','physio']) g;
insert into public.contracting_incentive_tiers(entity_id,preset_key,min_amount,max_amount,rate_percent,sort_order) values (null,'standard',0,10000,5,1),(null,'standard',10000,null,7.5,2);
update public.pricing_services set booking_enabled = true, booking_code = '0001166', booking_department = 'العلاج الطبيعي', booking_minutes = 20 where canonical_code = 'SVC-0001166';
update public.pricing_services set booking_code = '0001429' where canonical_code = 'SVC-0001371';
`;
const fn=(file,name,end='end $$;')=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),s=t.indexOf('create or replace function '+name);assert(s>=0,name);return t.slice(s,t.indexOf(end,s)+end.length);};
const rows=r=>r.filter(x=>x.rows&&x.rows.length);
const refuses=async(db,sql,re,label)=>{let msg=null;try{await db.exec(sql);}catch(e){msg=e.message;await db.exec('rollback').catch(()=>{});}assert(msg&&re.test(msg),label+' must be refused, got '+msg);};
async function fresh(){const db=new PGlite();await db.exec(SEED);
  await db.exec(fn('20261127330000_contract_price_rules.sql','clinic_prices.service_group'));
  await db.exec(fn('20261128230000_contract_price_rules_ui.sql','clinic_prices.can_edit_contract_rules'));
  await db.exec(fn('20261128240000_contract_price_rules_fixed.sql','clinic_prices.resolve_contract_rules'));
  await db.exec(fn('20261128240000_contract_price_rules_fixed.sql','public.contract_price_rules_command'));
  await db.exec(`create or replace function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language plpgsql stable as $$ begin return coalesce(clinic_prices.resolve_contract_rules(p_service,p_base,p_date,p_contract),clinic_prices.resolve_before_offer(p_service,p_base,p_date,p_contract)); end $$;`);
  await db.exec(DATA);return db;}
(async()=>{
  const APPLY=fs.readFileSync('supabase/ops/20261209_contracts_excel.sql','utf8'),DRY=fs.readFileSync('supabase/ops/20261209_contracts_excel_dry_run.sql','utf8');
  const body=s=>s.slice(s.indexOf('do $cx$'),s.indexOf('end $cx$;')+9);
  assert.equal(body(APPLY),body(DRY),'the dry run runs exactly the apply body');
  assert(/^rollback;\s*$/m.test(DRY.slice(-40))&&/^commit;\s*$/m.test(APPLY.slice(-20)),'dry run ends ROLLBACK, apply ends COMMIT');
  let db=await fresh();
  await refuses(db,APPLY,/20261210010000/,'apply before the migration');
  await db.exec(fs.readFileSync('supabase/migrations/20261210010000_contract_volume_tiers_yearly.sql','utf8'));
  const r=rows(await db.exec(DRY)),tbl=r.find(x=>'step' in x.rows[0]).rows,all=r.find(x=>'all_ok' in x.rows[0]).rows[0];
  for(const x of tbl)assert.equal(x.ok,true,'dry-run step '+x.n+' '+x.step+' → '+x.detail);
  assert.equal(all.all_ok,true);assert(tbl.length>=60,'one row per entity × field');
  assert.equal((await db.query("select count(*)::int n from clinic_prices.rule_audit")).rows[0].n,0,'dry run leaves nothing');
  await db.exec(APPLY);
  assert.equal((await db.query("select count(*)::int n from public.contracting_incentive_tiers where period_basis='yearly'")).rows[0].n,17);
  assert.equal((await db.query("select name from public.contracting_entities where id='1f597410-ce50-445b-8539-70ef565362b5'")).rows[0].name,'نقابة التجاريين (AMIS)');
  assert.deepEqual((await db.query("select booking_billing_kind k, admin_fee_percent::text f from public.contracting_entity_contracts where entity_id='bbe11a38-cf2f-4408-9358-434ba5a6a6bc' order by 1")).rows,
    [{k:'discount',f:'0.00'},{k:'insurer',f:'5.00'}],'Press: cash contract kept + a second deferred contract');
  assert.equal((await db.query("select count(*)::int n from public.contracting_incentive_tiers where period_basis='yearly' and preset_key='insurer_yearly_cashback'")).rows[0].n,17,'tiers are labelled yearly cashback');
  assert.equal((await db.query("select count(*)::int n from public.pricing_services where name like 'جلسة علاج طبيعي — %' and booking_code in ('0001430','0001431')")).rows[0].n,2,'two physio services with the next booking codes');
  await refuses(db,APPLY,/اتطبق قبل كده/,'second apply');
  await refuses(db,DRY,/اتطبق قبل كده/,'dry run after apply');
  await refuses(db,fs.readFileSync('supabase/rollbacks/20261210010000_contract_volume_tiers_yearly.rollback.sql','utf8'),/yearly volume tiers exist/,'migration rollback with yearly tiers');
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
  console.log('contracts-excel-ops-sql: OK ('+tbl.length+' dry-run checks, apply once, reruns refused, live tests of 20261210010000 and 20261210200000 all PASS)');
})().catch(e=>{console.error(e.message);process.exit(1);});
