-- READ-ONLY. Why every reception opening takes the workspace lock. Counts, md5s and function text only — no patient or staff data.
begin transaction read only;
set local statement_timeout = '20s';
-- 1) is the catalogue skip of 20261212970000 working? epoch = the counter at the last read sync, now_epoch = the counter now.
--    epoch <> now_epoch right after an opening = the next opening syncs again.
select w.mode, s.day, s.epoch, (select last_value from clinic_reception.catalog_input_epoch) as now_epoch, clock_timestamp() - s.synced_at as synced_ago
  from clinic_reception.catalog_read_syncs s join clinic_reception.workspaces w on w.id = s.workspace_id;
-- 2) rows the sync's «switch off» sweeps rewrite on EVERY run although they are already off (each one bumps the counter)
select 'services already inactive, rewritten every sync' as what, count(*) as n from clinic_reception.services r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = 'live'
 where not r.active and not coalesce(r.placeholder, false) and (r.pricing_service_id is null or not exists (select 1 from public.pricing_services s where s.id = r.pricing_service_id and s.active and s.booking_enabled))
union all
select 'package templates already inactive, rewritten every sync', count(*) from clinic_reception.package_templates r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = 'live'
 where not r.active and not (r.pricing_package_id is null and coalesce(r.orthodontic, false)) and (r.pricing_package_id is null or not exists (select 1 from public.pricing_packages p where p.id = r.pricing_package_id and p.active and p.booking_enabled))
union all
select 'entity contracts already rejected, rewritten every sync', count(*) from clinic_reception.entity_contracts r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = 'live'
 where r.status = 'rejected' and r.external_contract_id is not null and not exists (select 1 from public.contracting_entity_contracts c where c.id = r.external_contract_id and c.status = 'active' and clinic_reception.today() between c.start_date and coalesce(c.end_date, '9999-12-31'));
-- 3) update counters (run the file twice, a minute apart, and compare)
select relname, n_tup_upd, n_tup_ins, n_live_tup from pg_stat_user_tables where schemaname = 'clinic_reception' and relname in ('services', 'package_templates', 'entity_contracts', 'items', 'patients', 'shifts', 'registers', 'catalog_read_syncs') order by 1;
-- 4) the live text the fix will be anchored on
select p.oid::regprocedure::text as fn, md5(p.prosrc) as body_md5, p.proconfig, p.proacl::text, p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'clinic_reception' and p.proname in ('sync_native_links', 'sync_catalog', 'sync_catalog_before_supervisor', 'sync_catalog_for_read', 'sync_catalog_for_read_before_supervisor');
rollback;
