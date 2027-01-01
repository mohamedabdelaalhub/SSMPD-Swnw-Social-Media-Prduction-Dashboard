// The live-shaped tables + the discount / offers migrations that 20261222100000_entity_kinds.sql sits on (used by the SQL and the UI test).
// o.LAB / o.OFF: optional service ids (a New-Year-list service / an offer-priced service); o.payerKind=false when that file is applied already.
const fs=require('fs'),path=require('path');
const mig=n=>fs.readFileSync(path.join(__dirname,'..','..','supabase','migrations',n+'.sql'),'utf8');
async function prereq(db,o={}){
 await db.exec('reset role');
 await db.exec(`
  create table public.contracting_entities(id uuid primary key default gen_random_uuid(),name text not null,entity_type text not null default 'other',category text not null,created_by uuid,
    constraint contracting_entities_entity_type_check check (entity_type in ('school','nursery','center','clinic','other')));
  create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(),entity_id uuid not null references public.contracting_entities(id),status text not null,start_date date,end_date date,discount_percent numeric,cashback_percent numeric,booking_billing_kind text);
  create table public.contracting_entity_activities(id uuid primary key default gen_random_uuid(),entity_id uuid,activity_type text,summary text,created_by uuid);
  create function public.can_manage_contracting_entities() returns boolean language sql stable as $$select has_role('contract_manager') or has_role('general_manager') or has_role('super_admin')$$;
  create function public.contracting_entity_in_scope(p uuid) returns boolean language sql stable as $$select true$$;
  create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true);
  create table public.pricing_supplies(id uuid primary key default gen_random_uuid(),name text,package_price numeric,units_per_package numeric,active boolean default true);
  alter table clinic_reception.services add column if not exists pricing_evidence jsonb, add column if not exists pricing_service_id uuid, add column if not exists is_home boolean not null default false;
  create schema clinic_prices;
  create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text not null,list_kind text,version int not null default 1,contract_id uuid,mode text,fallback text,discount_percent numeric,discount_amount numeric,valid_from date,valid_to date,status text not null);
  create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null,service_id uuid not null,fixed_price numeric,discount_percent numeric,discount_amount numeric);
  create table public.contract_patient_links(id uuid primary key default gen_random_uuid(),contract_id uuid not null,patient_id uuid not null,member_reference text,insurance_plan_id uuid,linked_from date not null,linked_until date,linked_by uuid);
  create unique index one_link on public.contract_patient_links(patient_id) where linked_until is null;
  create function public.contracting_entities_overview_categories() returns table(entity_id uuid,entity_name text) language sql stable security invoker as $$select o.entity_id,o.entity_name from (select id entity_id,name entity_name from public.contracting_entities) o join public.contracting_entities e on e.id = o.entity_id$$;
  create schema if not exists clinic_finance;create or replace function public.clinic_review_inbox() returns jsonb language sql stable security definer as $$select case when has_role('general_manager') or has_role('super_admin') then
    jsonb_build_object('visible',true,'can_review',true,'shifts','[]'::jsonb,'open_shifts','[]'::jsonb,'handovers','[]'::jsonb,'requests','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0)) else jsonb_build_object('visible',false) end$$;
  revoke all on function public.clinic_review_inbox() from public;grant execute on function public.clinic_review_inbox() to authenticated;
  create schema if not exists storage;create table if not exists storage.objects(bucket_id text,name text);
  alter table public.patients add column if not exists phone text;create schema if not exists clinic_people;create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null,full_name text not null,phone text not null default '',status text not null default 'active',end_date date);
  create function public.default_branch_id() returns uuid language sql stable as $$select '00000000-0000-4000-8000-000000000002'::uuid$$;
  create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),order_id uuid,status text);
  create function public.clinic_reception_invoice_print(p_workspace uuid,p_visit uuid) returns jsonb language sql stable security definer as $$select '{}'::jsonb$$;`);
 for(const m of [...(o.payerKind===false?[]:['20261123070000_booking_payer_kind']),'20261123130000_visit_discount_all_services','20261123200000_offer_no_other_discount','20261126170000_staff_discount','20261126190000_vezeeta_sms_proof','20261127210000_consult_no_approval','20261203100000_vezeeta_sms_only','20261129220000_payer_card_memory'])
  try{await db.exec(mig(m));}catch(e){throw new Error(m+': '+e.message);}
 await db.exec(`alter table clinic_reception.appointments add column payer_pending boolean not null default false;
  create function clinic_reception.approval_case_drop(p_appointment uuid,p_order uuid,p_me uuid,p_why text) returns int language sql as $$select 0$$;
  insert into clinic_prices.lists(id,name,list_kind,status,valid_from,valid_to) values('a1502b18-c42d-4659-a75f-62c68f041b3e','عرض خصومات رأس السنة','offer','active','2026-12-19','2027-01-15');
  insert into public.pricing_services(id,name) values('00000000-0000-4000-8000-0000000000bb','تحليل');insert into clinic_prices.items(list_id,service_id) values('a1502b18-c42d-4659-a75f-62c68f041b3e','00000000-0000-4000-8000-0000000000bb');`);
 if(o.LAB)await db.query("update clinic_reception.services set pricing_service_id='00000000-0000-4000-8000-0000000000bb' where id=$1",[o.LAB]);
 for(const m of ['20261219500000_new_year_derm_discount','20261220130000_desk_offers'])try{await db.exec(mig(m));}catch(e){throw new Error(m+': '+e.message);}
 if(o.OFF)await db.query(`update clinic_reception.services set pricing_evidence='{"source":"offer","price":600}' where id=$1`,[o.OFF]);
}
// live shape (20261218610000): public.clinic_reception_payer_last_cards is only the read-only-wall wrapper, its body lives in ro_inner
async function wall(db){await db.exec(`reset role;create schema ro_inner;revoke all on schema ro_inner from public,anon,authenticated;
 create or replace function public.ro_shape(p_mode text,v jsonb) returns jsonb language sql stable as $$select v$$;revoke all on function public.ro_shape(text,jsonb) from public,anon,authenticated;
 alter function public.clinic_reception_payer_last_cards(uuid,uuid) set schema ro_inner;revoke all on function ro_inner.clinic_reception_payer_last_cards(uuid,uuid) from public,anon,authenticated;
 create function public.clinic_reception_payer_last_cards(p_workspace uuid,p_patient uuid) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as 'begin return public.ro_shape(''patients'', ro_inner.clinic_reception_payer_last_cards($1, $2)); end';
 revoke all on function public.clinic_reception_payer_last_cards(uuid,uuid) from public,anon;grant execute on function public.clinic_reception_payer_last_cards(uuid,uuid) to authenticated;`);}
module.exports={prereq,wall,mig};
