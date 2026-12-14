-- live clinic_reception.bridge_snapshot, read 2026-12-14 15:12Z (read-only profile, after round 2)
CREATE OR REPLACE FUNCTION clinic_reception.bridge_snapshot(p_workspace uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$declare v jsonb;manager boolean;me uuid:=clinic_reception.access(p_workspace,'view');begin
 v:=clinic_reception.controls_snapshot(p_workspace,p_from,p_to);manager:=(v->>'can_manage')::boolean;
 if v->'workspace'->>'mode'='live' then
 v:=v||jsonb_build_object('stock',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from(select rx.id item_id,loc.id location_id,coalesce(rl.id,l.id) lot_id,l.lot_number number,l.expiry_date,sum(m.quantity_delta) quantity,case when manager then l.unit_cost end unit_cost from clinic_reception.items rx join public.inventory_lots l on l.item_id=rx.inventory_item_id join public.inventory_movements m on m.lot_id=l.id join clinic_reception.locations loc on loc.inventory_location_id=m.location_id and loc.workspace_id=p_workspace left join clinic_reception.lots rl on rl.inventory_lot_id=l.id and rl.workspace_id=p_workspace where rx.workspace_id=p_workspace group by rx.id,loc.id,rl.id,l.id having sum(m.quantity_delta)<>0)x));end if;
 -- Expose only the authorized archive link, not all clinical sections.
 v:=v||jsonb_build_object('patients',(select coalesce(jsonb_agg(e.x||jsonb_build_object('archive_patient_id',case when acc.ok then p.patient_id end) order by e.n),'[]') from (select public.has_archive_access() or public.has_archive_review_access() ok) acc cross join jsonb_array_elements(v->'patients') with ordinality e(x,n) left join clinic_reception.patients p on p.id=case when acc.ok then (e.x->>'id')::uuid end and p.workspace_id=p_workspace),
 'actors',(select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',coalesce(to_jsonb(a)->>'name',a.role))),'[]') from public.admins a where id in(select actor_id from clinic_reception.audit where workspace_id=p_workspace union select created_by from clinic_reception.patients where workspace_id=p_workspace)),
 'invoice_materials',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from(select i.id invoice_id,it.name,it.unit,m.kind,sum(-m.quantity) quantity,m.sale_price,case when m.kind='sale' then round(sum(-m.quantity)*m.sale_price,2) else 0 end amount from clinic_reception.invoices i join clinic_reception.movements m on m.source_id=i.order_id and m.workspace_id=i.workspace_id and m.kind in ('included','sale') join clinic_reception.items it on it.id=m.item_id where i.workspace_id=p_workspace group by i.id,it.id,m.kind,m.sale_price)x),
 'cutovers',case when manager then(select coalesce(jsonb_agg(to_jsonb(x)-'configuration'),'[]') from clinic_reception.cutovers x where trial_workspace_id=p_workspace) else '[]'::jsonb end,
 'consents',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from clinic_reception.consents x where workspace_id=p_workspace),
 'bridge',jsonb_build_object('live_enabled',(select live_enabled from clinic_reception.settings where id),'communications_enabled',(select communications_enabled from clinic_reception.settings where id),'mode',v->'workspace'->>'mode'));
 return v;
end $function$;
