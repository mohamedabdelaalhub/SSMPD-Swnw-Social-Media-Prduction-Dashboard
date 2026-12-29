-- Step 1 of the stores split: MEASURE. Read only (the transaction refuses any write), nothing is kept. Run it before the three files 20261229600000, 20261229610000, 20261229620000.
-- It prints counts, «same / different» and fingerprints (md5): no name, no quantity, no amount.
--   A  the text of each function the files change, against the text they expect
--   B  the stock entries whose branch is not the branch of their store
--   C  the settings that decide whether anybody in Swnw would notice the change
--   D  a fingerprint of what each role reads today. Stock moves all day, so compare two runs only when nothing was saved in between;
--      the exact before / after comparison is tests/stores-branch-split-live-rollback.sql
begin transaction read only;
set local statement_timeout = '5min';

-- A
select 'A' part, t.file, t.sig, case when p.oid is null then 'MISSING' when md5(p.prosrc) = t.want then 'same' else 'DIFFERENT ' || md5(p.prosrc) end live
  from (values
  ('20261229600000', 'public.inventory_location_can(uuid,text)', 'a30deef94c8390ac48ce81ec6822b750'),
  ('20261229600000', 'public.inventory_my_access()', 'a76c2618f2d73822d3ef15006dd1957f'),
  ('20261229600000', 'public.inventory_prepare_count(uuid)', 'a3d8fc94813bf8cad72ebf8623e0561e'),
  ('20261229600000', 'public.inventory_save_count_draft(uuid,jsonb,boolean)', 'f99c86342f79aaccf94820839e22e62f'),
  ('20261229600000', 'clinic_finance.inventory_snapshot_before_invoice(uuid)', '1930d47fe7af330a199f8cba5c39763a'),
  ('20261229600000', 'public.inventory_stores_overview()', 'afca5bbb21a491e20173d8706ea13da2'),
  ('20261229610000', 'public.inventory_review_request_legacy_supply(uuid,boolean,text)', 'f72a0cd8f5e915c6590f123073853a22'),
  ('20261229610000', 'clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', '6473b448027c41d518db93f8e05115b8'),
  ('20261229610000', 'public.inventory_supply_can_read(uuid)', 'c773dd452ebf49114b40f4fc7b7683b2'),
  ('20261229610000', 'public.inventory_supply_can_request(uuid)', '7a0f0bd5eb805b30a36caa1741243c38'),
  ('20261229610000', 'public.inventory_supply_snapshot()', '9e0dff2490a60a697d5a0b832a9db402'),
  ('20261229610000', 'clinic_finance.review_inbox_before_hr5a()', '9af3733cd7e0b489ca6eab99c36611fb'),
  ('20261229610000', 'clinic_finance.review_inbox_before_entity_kinds()', '752bf10cb05fbde349f2435e58fb85e6'),
  ('20261229610000', 'public.inventory_resolve_alert(uuid)', '273b475d6ef10aa6b882d345d471c61f'),
  ('20261229610000', 'public.report_daily_flash(date,uuid)', '0b2d0018366cde637ec1d987f71a4fbc'),
  ('20261229610000', 'public.inventory_assign_location(uuid,uuid,text,boolean)', '01fbc185bbc06e706779740065b8c311'),
  ('20261229610000', 'public.inventory_rename_structure(uuid,text,text)', '20469d366e51b24bb1e9240019094631'),
  ('20261229610000', 'public.inventory_save_structure(text,uuid,uuid,boolean)', '3670a815ba643efde3b61dc97f73f3d3'),
  ('20261229610000', 'public.inventory_transfer_stock(uuid)', '7a52a72881c5b66bbef597ea99b58456'),
  ('20261229610000', 'clinic_finance.beauty_can_report()', 'f221c8de5b5edd8133132fcc8146612c'),
  ('20261229610000', 'public.beauty_supplies_report(uuid,text)', '2b746c6b6ba1895da0d136082bb32879'),
  ('20261229610000', 'public.nursing_stores(text,jsonb)', 'cc3a83f564dfe9c9b873833ea72d1aeb'),
  ('20261229610000', 'clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', 'ca978c5f4f326fe4ac14ee0c92173e3c'),
  ('20261229610000', 'public.report_locations(uuid)', '40fbd958b0c5f7a0caf65573989b1abc'),
  ('20261229610000', 'public.clinic_finance_supplier_invoices(text,jsonb)', 'b3e33b723938a5f2ad8e5258f9810354'),
  ('20261229610000', 'public.clinic_finance_supplier_return(text,jsonb)', 'ff4ebb34a12466a08c6a74c7f857a64f'),
  ('20261229610000', 'public.clinic_finance_supplier_discount(text,jsonb)', '659ad9c63a4b3c7a4ff2b6d9b458e4a4'),
  ('20261229610000', 'public.clinic_reception_supply_sale(uuid,text,jsonb)', 'd2ca44f2d81bb4b5687d5cfd290f6886'),
  ('20261229610000', 'public.clinic_reception_store_stock(uuid,uuid[])', 'c7bdd907f10980905a19ea0c27a2801a'),
  ('20261229610000', 'public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', '85c0a2d98a9145f3d29b263b869eba74'),
  ('20261229610000', 'clinic_reception.sync_native_links(uuid)', '0a0f3ad69f949a6e139162c7fe5d84ba'),
  ('20261229610000', 'clinic_reception.native_links_differ(uuid)', 'a0d13b976c31080226faf0b10eccc7e3'),
  ('20261229610000', 'public.clinic_reception_masters(uuid)', 'a8f7e9d6e9cf6c4383d3430c3e639e40'),
  ('20261229610000', 'clinic_reception.visit_usage_full(uuid,text,jsonb)', 'f5171b29aa1187baadcaff36c25d90d7'),
  ('20261229620000', 'clinic_finance.post_purchase()', 'f44281dc3459be5d95eb2669bfb9d302'),
  ('20261229620000', 'clinic_finance.post_inventory_usage()', '9ca0c6793403a3357a3c021a6b357de8'),
  ('20261229620000', 'clinic_finance.post_waste()', '0dae92aa7c44a3ae8814fe976cf6a536'),
  ('20261229620000', 'clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', '63b59a98e8908457249709cd08cf70b9')) t(file, sig, want) left join pg_proc p on p.oid = to_regprocedure(t.sig) order by md5(p.prosrc) is not distinct from t.want, 2, 3;

-- B: what the store says, and what the entry says
with e as (
  select n.id, n.source, n.branch_id, coalesce(l.branch_id, public.default_branch_id()) store_branch
    from clinic_finance.entries n join public.inventory_movements m on m.id = n.source_id join public.inventory_locations l on l.id = m.location_id
   where n.source in ('inventory_purchase', 'inventory_usage', 'inventory_count', 'inventory_waste')
  union all
  select n.id, n.source, n.branch_id, coalesce(l.branch_id, public.default_branch_id())
    from clinic_finance.entries n join clinic_finance.supplier_actions a on a.id = n.source_id join public.inventory_movements m on m.id = a.movement_id join public.inventory_locations l on l.id = m.location_id
   where n.source in ('supplier_return_credit', 'supplier_return_variance', 'patient_stock_return'))
select 'B' part, source, count(*) entries, count(*) filter (where branch_id is distinct from store_branch) on_another_branch from e group by source order by source;

-- C
with b as (select a.id, a.role, coalesce((select array_agg(x.branch_id) from public.admin_branches x where x.admin_id = a.id), array[public.default_branch_id()]) mine,
             a.role in ('super_admin', 'financial_manager') or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('super_admin', 'financial_manager')) everywhere
             from public.admins a where a.active),
  l as (select l.*, coalesce(l.branch_id, public.default_branch_id()) br from public.inventory_locations l where l.active)
select 'C' part, q.what, q.n, q.want from (
  select 1 o, 'working stores of the main branch (the central one included)' what, (select count(*) from l where br = public.default_branch_id()) n, 'all of them' want
  union all select 2, 'working stores of any other branch', (select count(*) from l where br <> public.default_branch_id()), '0 today'
  union all select 3, 'stores marked «main» in another branch', (select count(*) from l where is_main and br <> public.default_branch_id()), '0'
  union all select 4, 'people assigned to a store outside their branches (they lose it)', (select count(distinct s.admin_id) from public.inventory_location_staff s join l on l.id = s.location_id join b on b.id = s.admin_id where not b.everywhere and not l.br = any(b.mine)), '0'
  union all select 5, 'people allowed to ask supplies from a store outside their branches (they lose it)', (select count(distinct s.admin_id) from public.inventory_supply_access s join l on l.id = s.location_id join b on b.id = s.admin_id where not b.everywhere and not l.br = any(b.mine)), '0'
  union all select 6, 'general managers, head nurses and accountants without the main branch (they stop seeing its stores)', (select count(*) from b where not everywhere and not public.default_branch_id() = any(mine) and (role in ('general_manager', 'head_nursing', 'accountant') or exists (select 1 from public.admin_extra_roles r where r.admin_id = b.id and r.role in ('general_manager', 'head_nursing', 'accountant')))), 'know who'
  union all select 7, 'people who worked in the live reception in the last 60 days without its branch (their supply sales would stop)', (select count(distinct u.actor_id) from clinic_reception.audit u join clinic_reception.workspaces w on w.id = u.workspace_id and w.mode = 'live' join b on b.id = u.actor_id
        where u.created_at > now() - interval '60 days' and not b.everywhere and not coalesce(w.branch_id, public.default_branch_id()) = any(b.mine)), '0'
  union all select 8, 'stores linked to the live reception from another branch', (select count(*) from clinic_reception.locations r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = 'live' join l on l.id = r.inventory_location_id where l.br <> coalesce(w.branch_id, public.default_branch_id())), '0'
  union all select 9, 'people with a store role and no written branch (read as the main one, as today)', (select count(distinct s.admin_id) from public.inventory_location_staff s join b on b.id = s.admin_id where not exists (select 1 from public.admin_branches x where x.admin_id = b.id)), 'know who'
  union all select 10, 'stock movements (for the time a direct read takes)', (select count(*) from public.inventory_movements), '-') q order by q.o;

-- D
do $d$
declare who record; c record; j jsonb; h text; r text := ''; st uuid; begin
  select id into st from public.inventory_locations where active and branch_id = public.default_branch_id() order by name limit 1;
  for who in select distinct on (x.role) x.role, x.id, x.user_id,
      case when k.branch_id is null then 'every branch' when k.branch_id = public.default_branch_id() then 'the main branch' else 'another branch' end pick
      from public.admins x left join public.admin_active_branch k on k.admin_id = x.id
     where x.active and x.user_id is not null and x.role in ('super_admin', 'financial_manager', 'general_manager', 'accountant', 'head_nursing', 'nursing', 'reception')
       and (x.role in ('super_admin', 'financial_manager', 'general_manager', 'accountant', 'head_nursing') or not exists (select 1 from public.admin_extra_roles e where e.admin_id = x.id and e.role in ('super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant', 'owner')))
       and (not exists (select 1 from public.admin_branches z where z.admin_id = x.id) or exists (select 1 from public.admin_branches z where z.admin_id = x.id and z.branch_id = public.default_branch_id()))
     order by x.role, (select count(*) from public.inventory_location_staff s where s.admin_id = x.id) desc, x.created_at, x.id loop
    perform set_config('request.jwt.claim.sub', who.user_id::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', who.user_id, 'role', 'authenticated')::text, true);
    for c in select * from (values ('inventory_workspace_snapshot', 'public.inventory_workspace_snapshot(null)'), ('inventory_workspace_snapshot (a Swnw store)', 'public.inventory_workspace_snapshot(' || quote_literal(st) || ')'), ('inventory_supply_snapshot', 'public.inventory_supply_snapshot()'),
        ('inventory_transfers_list', 'public.inventory_transfers_list(null)'), ('personal_home_supplies', 'public.personal_home_supplies()'), ('inventory_stores_overview', 'public.inventory_stores_overview()'), ('clinic_review_inbox', 'public.clinic_review_inbox()'),
        ('nursing_stores expiry', 'public.nursing_stores(''expiry'')'), ('nursing_stores waste', 'public.nursing_stores(''waste'')'), ('report_stock_shortage_expiry', 'public.report_stock_shortage_expiry(null, null)'), ('beauty_supplies_card', 'public.beauty_supplies_card()'),
        ('inventory_transfer_stock', 'public.inventory_transfer_stock(' || quote_literal(st) || ')'), ('inventory_tracking_codes', 'public.inventory_tracking_codes(' || quote_literal(st) || ')'), ('clinic_finance_supplier_invoices', 'public.clinic_finance_supplier_invoices(''list'')')) v(fn, sql) loop
      begin
        execute 'select ' || c.sql into j;
        -- the same whatever the order of the lists: every value with its path, sorted
        with recursive w(p, v) as (select ''::text, j union all select w.p || x.k, x.e from w cross join lateral (select '.' || key k, value e from jsonb_each(case when jsonb_typeof(w.v) = 'object' then w.v else '{}' end)
            union all select '[]', value from jsonb_array_elements(case when jsonb_typeof(w.v) = 'array' then w.v else '[]' end)) x)
        select md5(string_agg(w.p || '=' || w.v::text, '|' order by w.p, w.v::text)) into h from w where jsonb_typeof(w.v) not in ('object', 'array');
        h := coalesce(h, 'empty');
      exception when others then h := 'refused ' || sqlstate; end;
      r := r || who.role || '|' || who.pick || '|' || c.fn || '|' || h || E'\n';
    end loop;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '', true), set_config('stores_split.fingerprints', rtrim(r, E'\n'), true);
end $d$;
select 'D' part, split_part(x, '|', 1) role, split_part(x, '|', 2) picked, split_part(x, '|', 3) function, split_part(x, '|', 4) fingerprint from regexp_split_to_table(current_setting('stores_split.fingerprints'), E'\n') x;
rollback;
