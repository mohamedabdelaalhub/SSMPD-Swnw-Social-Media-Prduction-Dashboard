// The contract price rules on top of helpers/entity-kinds-db.cjs (PGlite): the REAL price functions of the migrations, on the columns they need.
// payer_price / payer_price_before_rules: the live server has a wrapper that asks the rules after the list; it is in no migration file, so it stands here as it is there.
const {mig}=require('./entity-kinds-db.cjs');
const cut=(file,head,end='end $$;')=>{const t=mig(file),s=t.indexOf(head);if(s<0)throw new Error(head);return t.slice(s,t.indexOf(end,s)+end.length);};
const PAYER_PRICE=String.raw`alter function clinic_reception.payer_price(uuid,uuid,date) rename to payer_price_before_rules;
CREATE FUNCTION clinic_reception.payer_price(p_contract uuid, p_service uuid, p_day date) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'pg_catalog', 'public'
    AS $$
declare pr jsonb; base numeric; psid uuid; r jsonb;
begin
  pr := clinic_reception.payer_price_before_rules(p_contract, p_service, p_day);
  if pr is not null then return pr; end if;                     -- a contract with its own active list: unchanged
  if not exists (select 1 from clinic_prices.contract_price_rules where contract_id = p_contract) then return null; end if;
  select s.price, nullif(to_jsonb(s)->>'pricing_service_id', '')::uuid into base, psid from clinic_reception.services s where s.id = p_service;
  if base is null then return null; end if;
  if psid is null then
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد',
                              'reason', 'الخدمة مش مربوطة بالتسعير');
  end if;
  begin
    r := clinic_prices.resolve_contract_rules(psid, base, p_day, p_contract);
  exception when others then
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد', 'reason', sqlerrm);
  end;
  if r is null or nullif(r->>'price', '') is null then
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد',
                              'reason', 'الخدمة مش في عقد الجهة — الاستقبال هيأكد');
  end if;
  return jsonb_build_object('price', round(greatest((r->>'price')::numeric, 0), 2), 'blocked', false, 'source', 'contract_rule',
    'list_id', null, 'list_name', coalesce(nullif(r->>'reason', ''), 'قواعد تسعير العقد'), 'rule', r->>'rule', 'rule_source_list_id', r->>'source_list_id',
    'valid_from', null, 'valid_to', null);
end $$;
revoke all on function clinic_reception.payer_price(uuid,uuid,date) from public,anon,authenticated;`;
// «الموافقة مستنية» and the older coverage-% way, before 20261222100000 (the pieces around them are the ones of tests/letters-follow-service-sql.cjs)
async function approvals(db){
 await db.exec('reset role');await db.exec(mig('20261126090000_entity_service_names'));
 await db.exec(`alter table clinic_reception.appointments drop column payer_pending;drop function clinic_reception.approval_case_drop(uuid,uuid,uuid,text);
  create table if not exists public.admin_extra_roles(admin_id uuid,role text);create function public.money_scope() returns text language sql stable as $$select 'all'$$;create function public.can_see_branch(uuid) returns boolean language sql stable as $$select true$$;
  create function clinic_finance.allowed(text) returns boolean language sql stable as $$select false$$;create table clinic_finance.doctor_payouts(id uuid primary key,doctor_key text,status text);create table clinic_finance.desk_payout_rx(payout_id uuid,rx_invoice_id uuid,doctor_key text,fee numeric);
  create function clinic_reception.money_request_kind(p_kind text) returns boolean language sql immutable set search_path=pg_catalog as $$
  select p_kind in ('refund', 'service_void', 'credit_note', 'claim_correction', 'visit_edit')
$$;
  create function clinic_reception.credit_free(uuid,uuid) returns numeric language sql stable as $$select 0::numeric$$;create function clinic_reception.order_patient_estimate(uuid) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_reception.check_money_reference(uuid,text,text,text,uuid) returns void language sql stable as $$select$$;create function clinic_reception.doctor_reduction(uuid,numeric,numeric) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$select (t at time zone 'Africa/Cairo')::date$$;create function clinic_reception.admin_name(uuid) returns text language sql stable as $$select 'موظف'::text$$;
  create table clinic_reception.appointment_extra_lines(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,service_id uuid,added_order_id uuid);
  alter table clinic_reception.requests drop constraint requests_kind_check;alter table clinic_reception.requests add constraint requests_kind_check check (kind in ('claim_correction','credit_note','refund','service_void','visit_edit','waste'));
  create function clinic_reception.today() returns date language sql stable as $$select (now() at time zone 'Africa/Cairo')::date$$;
  alter table clinic_reception.services add column if not exists placeholder boolean not null default false;
  insert into storage.objects values('booking-discount-cards','approvals/t.jpg');`);
 await db.exec(mig('20261213100000_rcm_approval_cases'));await db.exec(mig('20261213200000_rcm_approval_case_json_volatile'));
 await db.exec("create function clinic_reception.ws_is_live(p_workspace uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$select exists(select 1 from clinic_reception.workspaces w where w.id=p_workspace)$$");
}
async function priceRules(db){
 await db.exec(`reset role;alter table public.contracting_entity_contracts add column if not exists price_list_id uuid,add column if not exists price_list_terms jsonb not null default '[]',add column if not exists price_list_link_status text not null default 'pending',
   add column if not exists booking_coverage numeric not null default 0,add column if not exists admin_fee_percent numeric not null default 0;
  alter table public.contracting_entities add column if not exists branch_id uuid;
  alter table clinic_prices.lists add column if not exists deleted_at timestamptz,add column if not exists issue_year int default 2026,add column if not exists created_by uuid;alter table clinic_prices.lists alter column list_kind set default 'center';
  create table clinic_prices.service_groups(code text primary key);insert into clinic_prices.service_groups values('consult'),('clinics');
  create table clinic_prices.service_group_categories(category text primary key,group_code text not null);create table clinic_prices.service_group_services(service_id uuid primary key,group_code text not null);
  create table clinic_prices.contract_price_rules(id uuid primary key default gen_random_uuid(),contract_id uuid not null,group_code text not null,source text not null,source_list_id uuid,adjust_percent numeric(7,3) not null default 0,rounding numeric(8,2) not null default 0.01,fixed_price numeric(14,2),created_by uuid not null,unique(contract_id,group_code));
  do $$ begin if to_regprocedure('public.money_scope()') is null then create function public.money_scope() returns text language sql stable as 'select ''reception''::text'; end if; end $$;`);
 await db.exec(cut('20261127330000_contract_price_rules','create or replace function clinic_prices.service_group(','$$;\n\n'));
 await db.exec(cut('20261128240000_contract_price_rules_fixed','create or replace function clinic_prices.resolve_contract_rules('));
 await db.exec(cut('20261028215551_shared_price_references_and_list_permissions','create or replace function clinic_prices.resolve_explicit_list('));
 await db.exec(PAYER_PRICE);
 // the resolver, only to show that it has the rule's price before the fix
 await db.exec(`do $$ begin if to_regprocedure('clinic_prices.resolve(uuid,numeric,date,uuid)') is null then create function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language sql stable as 'select clinic_prices.resolve_contract_rules($1,$2,$3,$4)'; end if; end $$;`);
 const wq=mig('20261127240000_website_payer_options');await db.exec(wq.slice(wq.indexOf('create function public.website_payer_quote('),wq.indexOf('end $$;',wq.indexOf('create function public.website_payer_quote('))+7));
 await db.exec(mig('20261224040000_entity_options_speed'));await db.exec('reset role');
}
module.exports={approvals,priceRules};
