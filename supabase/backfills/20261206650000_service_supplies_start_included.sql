-- OPTIONAL backfill for 20261206650000_service_supplies_included.sql (owner's choice, main chat 7 2026-12-06: «اختيار إن الخدمات اللي
-- فيها BOM «مشمول» النهارده تبدأ «شاملة»، علشان مافيش مريض يتحاسب فجأة. المالك يختار»).
-- Marks «شاملة» every active LIVE service that TODAY gives the patient at least one supply at cost — a BOM line whose item would
-- have been included under the old rule (item not «يتحاسب على المريض» and no per-service exception billing it) and that HAS a
-- sale price (so the new default would start charging it). Nothing else changes: services already شاملة, services with no such
-- supply, items, prices, invoices.
-- Every service it marks gets an audit row 'supplies_included_set' {from:false, to:true, via:'start_included_backfill'} so the
-- accounts can see the list and switch any of them back from «الأدوية والمستلزمات (شاملة / غير شاملة)».
-- Prints the count + names before and after. ENDS IN ROLLBACK: to keep it, the main chat changes the last line to COMMIT after the
-- owner chooses it. Needs 20261206650000.
begin;
set local lock_timeout = '5s';
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'services' and column_name = 'supplies_included') then
    raise exception 'طبّق 20261206650000 الأول'; end if;
end $$;

create temp table ssi_start on commit drop as
select distinct s.id, s.workspace_id, s.name
  from clinic_reception.services s
  join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
  cross join lateral jsonb_array_elements(coalesce(s.bom, '[]'::jsonb)) x
  join clinic_reception.items i on i.id = (x->>'item_id')::uuid
 where s.active and not s.supplies_included
   and coalesce(i.sale_price, 0) > 0 and not coalesce(i.patient_billable, false)
   and not exists (select 1 from clinic_reception.service_billing b where b.service_id = s.id and b.item_id = i.id and b.billable);

select 'before' stage, count(*) services_to_mark, string_agg(name, '، ' order by name) names from ssi_start;

update clinic_reception.services s set supplies_included = true from ssi_start t where s.id = t.id;
insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
select t.workspace_id,
       (select a.id from public.admins a where a.active and a.role = 'super_admin' and coalesce(a.name, '') <> 'Admin Test' order by a.id limit 1),
       'supplies_included_set', t.id, jsonb_build_object('from', false, 'to', true, 'service', t.name, 'via', 'start_included_backfill')
  from ssi_start t;

select 'after' stage, count(*) filter (where supplies_included) included, count(*) filter (where not supplies_included) not_included
  from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live' where s.active;
rollback;
