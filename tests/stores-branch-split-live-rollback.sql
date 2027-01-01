-- Live dry-run of the three draft files 20261229600000, 20261229610000 and 20261229620000 together. Everything is undone at the end.
-- Invented people, stores, goods and amounts (marks SWMARK / ZZMARK / TTMARK / HHMARK). Four branches: the main one, another real one (z), and two invented: a second branch of Swnw (t)
-- and a second hospital (h). Real accounts that work with the stores are only read, before and after, and only counted.
-- The output says right or wrong, never a name, a quantity or an amount. Run it after hours: the policies lock the stores tables until the rollback (the last rows give the time taken).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '10min';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _t(k text, at timestamptz default clock_timestamp()) on commit drop;
insert into _t(k) values ('start');
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f';
create temp table _pol on commit drop as select tablename, policyname, cmd, qual, with_check from pg_policies;

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text, br text) on commit drop;
insert into _w(k, role, br) values ('owner', 'super_admin', null), ('fin', 'financial_manager', null), ('sm', 'general_manager', 's'), ('sa', 'accountant', 's'), ('sk', 'nursing', 's'), ('sn', 'nursing', 's'),
  ('sh', 'head_nursing', 's'), ('sr', 'reception', 's'), ('none', 'nursing', null), ('nobody', 'designer', 's'),
  ('tm', 'general_manager', 't'), ('tk', 'nursing', 't'), ('tn', 'nursing', 't'), ('ta', 'accountant', 't'), ('hm', 'general_manager', 'h'), ('hk', 'nursing', 'h'), ('hn', 'nursing', 'h'), ('ha', 'accountant', 'h'), ('two', 'general_manager', 's'),
  ('zm', 'general_manager', 'z'), ('za', 'accountant', 'z'), ('zk', 'nursing', 'z'), ('zn', 'nursing', 'z'), ('zh', 'head_nursing', 'z'), ('zx', 'nursing', 'z');
create temp table _v(k text primary key, v text) on commit drop;
create function pg_temp.w(p_k text) returns uuid language sql as $$ select a from _w where k = p_k $$;
create function pg_temp.v(p_k text) returns uuid language sql as $$ select v::uuid from _v where k = p_k $$;
create function pg_temp.sign(x uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true); end $$;
create function pg_temp.act(p_k text) returns void language plpgsql as $$ begin perform pg_temp.sign((select u from _w where k = p_k)); end $$;
create function pg_temp.pick(p_k text, p_branch uuid) returns void language sql as $$
  insert into public.admin_active_branch(admin_id, branch_id) values (pg_temp.w(p_k), p_branch) on conflict (admin_id) do update set branch_id = excluded.branch_id $$;
create function pg_temp.fill(p text, p_side text) returns text language plpgsql as $$
declare x record; begin
  for x in select k, v from _v where k like p_side || '.%' or k like 'c.%' loop p := replace(p, '{' || split_part(x.k, '.', 2) || '}', coalesce(quote_literal(x.v), 'null')); end loop; return p; end $$;
-- the same answer whatever the order of its lists
create function pg_temp.canon(j jsonb) returns text language plpgsql immutable as $$ begin
  return case jsonb_typeof(j) when 'object' then (select '{' || coalesce(string_agg(key || ':' || pg_temp.canon(value), ',' order by key), '') || '}' from jsonb_each(j))
    when 'array' then (select '[' || coalesce(string_agg(c, ',' order by c), '') || ']' from (select pg_temp.canon(value) c from jsonb_array_elements(j)) z) else coalesce(j::text, 'null') end; end $$;
-- one call: what came back, or the refusal; the entries it wrote (branch, accounts, amounts); always undone
create function pg_temp.try(p_sql text, p_role text default null) returns jsonb language plpgsql as $$
declare v jsonb; seq bigint; e jsonb; begin
  begin
    select coalesce(max(event_no), 0) into seq from clinic_finance.entries;
    if p_role is not null then execute 'set local role ' || p_role; end if;
    execute 'select to_jsonb((' || p_sql || '))' into v;
    if p_role is not null then reset role; end if;
    select jsonb_agg(jsonb_build_array(n.source, n.branch_id, l.account, l.debit, l.credit, l.branch_id)) into e from clinic_finance.entries n join clinic_finance.lines l on l.entry_id = n.id where n.event_no > seq;
    v := jsonb_build_object('ok', true, 'v', v, 'entries', e, 'rows', jsonb_build_array((select count(*) from public.inventory_movements), (select count(*) from public.inventory_requests), (select count(*) from public.inventory_count_sessions),
      (select count(*) from public.inventory_count_lines), (select count(*) from public.inventory_transfers), (select count(*) from public.inventory_import_batches), (select count(*) from public.inventory_audit_events), (select count(*) from public.inventory_location_staff),
      (select count(*) from public.inventory_supply_access), (select count(*) from public.inventory_locations), (select count(*) from public.inventory_price_history), (select count(*) from clinic_finance.supplier_actions), (select count(*) from clinic_finance.entries)),
      'marked', (select md5(string_agg(t, '|' order by t)) from (
        select x::text t from public.inventory_locations x union all select x::text from public.inventory_requests x where note like '%MARK%' union all select x::text from public.inventory_count_sessions x where title like '%MARK%'
        union all select l::text from public.inventory_count_lines l join public.inventory_count_sessions x on x.id = l.session_id where x.title like '%MARK%' union all select x::text from public.inventory_transfers x where note like '%MARK%'
        union all select x::text from public.inventory_import_batches x where filename like '%MARK%' union all select x::text from public.inventory_alerts x where message like '%MARK%' union all select x::text from public.inventory_suppliers x where name like '%MARK%') q));
    raise exception using errcode = 'ZZ001', message = v::text;
  exception when sqlstate 'ZZ001' then return sqlerrm::jsonb;
    when others then return jsonb_build_object('ok', false, 'state', sqlstate, 'error', regexp_replace(sqlerrm, '[0-9a-f]{8}-[0-9a-f-]{27}', '#', 'g')); end;
end $$;

do $s$
declare o uuid := (select a from _w where k = 'owner'); d uuid := public.default_branch_id(); z uuid; ws uuid; cen uuid; it uuid; r record; x uuid; en uuid;
begin
  select id into z from clinic_finance.branch_list where active and id <> d order by (id = 'b0000000-0000-4000-8000-000000000002') desc, sort limit 1;
  select id into ws from clinic_reception.workspaces where mode = 'live'; select id into cen from public.inventory_locations where kind = 'central';
  if d is null or z is null or ws is null or cen is null then raise exception 'two branches, the live workspace and the central store are needed'; end if;
  -- a second branch of Swnw and a second hospital, for this run only
  for r in select * from (values ('c.t', 'فرع تجربة ثاني'), ('c.h', 'مستشفى تجربة ثانية')) q(k, nm) loop
    insert into public.inventory_branches(name) values (r.nm || ' ' || left(gen_random_uuid()::text, 8)) returning id into x; 
    -- with the entity level (20261229500000) a branch belongs to an entity: the second branch of Swnw to Swnw's, the second hospital to a new one
    if exists (select 1 from pg_attribute where attrelid = 'public.branch_settings'::regclass and attname = 'entity_id' and not attisdropped) then
      if r.k = 'c.t' then execute 'select entity_id from public.branch_settings where branch_id = $1' into en using d;
      else execute 'insert into public.org_entities(name_ar, kind, sort) values ($1, ''hospital'', 90) returning id' into en using 'كيان تجربة ' || left(gen_random_uuid()::text, 8); end if;
      execute 'insert into public.branch_settings(branch_id, is_default, sort, entity_id) values ($1, false, 90, $2)' using x, en;
    else insert into public.branch_settings(branch_id, is_default, sort) values (x, false, 90); end if;
    insert into _v values (r.k, x); end loop;
  insert into _v values ('c.d', d), ('c.z', z), ('c.ws', ws), ('c.cen', cen);
  insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'sbs-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
  insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k || ' (rollback)', 'sbs-' || left(u::text, 8) || '@invalid.test', role, true from _w;
  insert into public.admin_branches(admin_id, branch_id) select a, case br when 's' then d else pg_temp.v('c.' || br) end from _w where br is not null;
  insert into public.admin_branches(admin_id, branch_id) values (pg_temp.w('two'), pg_temp.v('c.t'));   -- one manager of both Swnw branches

  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) select a, 'accounting', true, true, true, false from _w where role in ('accountant', 'financial_manager');
  perform pg_temp.act('owner');
  insert into public.inventory_items(name, category, base_unit, minimum_quantity, pricing_kind, fixed_sale_price, current_sale_price, patient_billable, created_by) values ('صنف تجربة ' || left(o::text, 8), 'مستلزمات', 'قطعة', 5, 'fixed', 10, 10, true, o) returning id into it;
  insert into _v values ('c.item', it);
end $s$;

-- one branch's invented store with a batch, a count, a transfer, an import, a staff request and a purchase
create function pg_temp.seed(p_side text, p_branch uuid, p_mark text, p_keeper text, p_nurse text, p_acc text) returns void language plpgsql as $$
declare st uuid; s2 uuid; lt uuid; mv uuid; rq uuid; pr uuid; c uuid; cl uuid; t uuid; tl uuid; im uuid; al uuid; su uuid; o uuid := pg_temp.w('owner'); it uuid := pg_temp.v('c.item'); rc uuid;
begin
  perform pg_temp.act('owner');
  insert into public.inventory_locations(branch_id, name, kind) values (p_branch, 'مخزن ' || p_mark, 'substore') returning id into st;
  insert into public.inventory_locations(branch_id, name, kind) values (p_branch, 'مخزن تاني ' || p_mark, 'substore') returning id into s2;
  insert into public.inventory_location_staff(location_id, admin_id, responsibility) values (st, pg_temp.w(p_keeper), 'storekeeper'), (st, pg_temp.w(p_keeper), 'manager'), (st, pg_temp.w(p_nurse), 'receiver'), (st, pg_temp.w(p_nurse), 'counter'), (st, pg_temp.w(p_nurse), 'senior_nursing');
  insert into public.inventory_supply_access(admin_id, location_id, granted_by) values (pg_temp.w(p_nurse), st, o);
  insert into public.inventory_suppliers(name, created_by) values ('مورد ' || p_mark, o) returning id into su;
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, supplier_name, created_by) values (it, p_mark || '-LOT', current_date + 40, 100, 3, '', o) returning id into lt;
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, note, created_by) values (it, st, lt, 'receipt', 100, 3, p_mark || ' note', o) returning id into mv;
  insert into public.inventory_requests(request_type, requester_id, note, staff_supply, supply_location_id, supply_token) values ('issue', pg_temp.w(p_nurse), p_mark || ' supply', true, st, gen_random_uuid()) returning id into rq;
  insert into public.inventory_request_lines(request_id, item_id, quantity) values (rq, it, 1);
  if p_side = 's' then
    insert into public.inventory_requests(request_type, requester_id, note, supplier_name) values ('purchase', pg_temp.w(p_acc), p_mark || ' purchase', 'مورد ' || p_mark) returning id into pr;
    insert into public.inventory_request_lines(request_id, item_id, quantity, package_cost, requested_unit_cost) values (pr, it, 4, 3, 3);
    insert into public.inventory_alerts(item_id, alert_type, message) values (it, 'late_count', p_mark || ' alert') returning id into al;
  end if;
  insert into public.inventory_count_sessions(title, assigned_to, created_by, location_id, starts_at) values (p_mark || ' count', pg_temp.w(p_nurse), o, st, now() - interval '1 minute') returning id into c;
  insert into public.inventory_count_lines(session_id, item_id, lot_id, system_quantity) values (c, it, lt, 100) returning id into cl;
  insert into public.inventory_transfers(source_id, destination_id, requested_by, note) values (st, s2, o, p_mark || ' transfer') returning id into t;
  insert into public.inventory_transfer_lines(transfer_id, item_id, quantity) values (t, it, 2) returning id into tl;
  insert into public.inventory_import_batches(location_id, mode, as_of, fingerprint, filename, payload, created_by) values (st, 'opening', now(), p_mark, p_mark || '.xlsx', '[]', o) returning id into im;
  insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (t, 'transfer_requested', o, p_mark || ' log');
  insert into _v values (p_side || '.store', st), (p_side || '.store2', s2), (p_side || '.lot', lt), (p_side || '.mv', mv), (p_side || '.req', rq), (p_side || '.pur', pr), (p_side || '.al', al), (p_side || '.cnt', c), (p_side || '.cl', cl),
    (p_side || '.tr', t), (p_side || '.tl', tl), (p_side || '.imp', im), (p_side || '.sup', su), (p_side || '.branch', p_branch), (p_side || '.mark', p_mark);
  perform pg_temp.act(null);
end $$;
select pg_temp.seed('s', pg_temp.v('c.d'), 'SWMARK', 'sk', 'sn', 'sa');
insert into public.inventory_location_staff(location_id, admin_id, responsibility) values (pg_temp.v('s.store'), pg_temp.w('none'), 'receiver'), (pg_temp.v('c.cen'), pg_temp.w('sk'), 'manager'), (pg_temp.v('c.cen'), pg_temp.w('sa'), 'manager'), (pg_temp.v('s.store'), pg_temp.w('zx'), 'storekeeper'), (pg_temp.v('s.store'), pg_temp.w('zx'), 'receiver');
insert into public.inventory_supply_access(admin_id, location_id, granted_by) values (pg_temp.w('zx'), pg_temp.v('s.store'), pg_temp.w('owner')), (pg_temp.w('zh'), pg_temp.v('s.store'), pg_temp.w('owner')), (pg_temp.w('sh'), pg_temp.v('s.store'), pg_temp.w('owner'));
do $l$ begin perform pg_temp.act('owner'); perform clinic_reception.sync_native_links(pg_temp.v('c.ws')); perform pg_temp.act(null); end $l$;   -- as any reception command does
insert into _v select 's.rloc', id::text from clinic_reception.locations where workspace_id = pg_temp.v('c.ws') and inventory_location_id = pg_temp.v('s.store');
insert into _v select 'c.ritem', id::text from clinic_reception.items where workspace_id = pg_temp.v('c.ws') and inventory_item_id = pg_temp.v('c.item');
insert into clinic_reception.sale_locations(workspace_id, location_id) select pg_temp.v('c.ws'), pg_temp.v('s.rloc');
with p as (insert into clinic_reception.patients(workspace_id, file_no, name, created_by) select pg_temp.v('c.ws'), 'SBS-' || left(gen_random_uuid()::text, 8), 'مريض تجربة', pg_temp.w('owner') returning id) insert into _v select 'c.pat', id from p;

create function pg_temp.buy(p_store uuid) returns text language plpgsql as $$ begin
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, note, created_by) values (pg_temp.v('c.item'), p_store, 'receipt', 2, 3, 'purchase', pg_temp.v('s.pur'), 'تجربة', public.my_admin_id()); return 'ok'; end $$;
create function pg_temp.adjust(p_store uuid) returns text language plpgsql as $$ begin
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, note, created_by) values (pg_temp.v('c.item'), p_store, 'count_adjustment', -2, 3, 'تجربة', public.my_admin_id()); return 'ok'; end $$;

-- every store function the app may call. kind: read (must show the branch's own people their data), names (store names are shown on purpose), act
create temp table _c(n serial, kind text, fn text, sql text) on commit drop;
insert into _c(kind, fn, sql) values
 ('read', 'inventory_workspace_snapshot', $c$public.inventory_workspace_snapshot({store})$c$),
 ('read', 'inventory_workspace_snapshot (own first store)', $c$public.inventory_workspace_snapshot(null)$c$),
 ('read', 'inventory_stores_overview', $c$public.inventory_stores_overview()$c$),
 ('read', 'inventory_supply_snapshot', $c$public.inventory_supply_snapshot()$c$),
 ('read', 'personal_home_supplies', $c$public.personal_home_supplies()$c$),
 ('names', 'inventory_transfers_list', $c$public.inventory_transfers_list({store})$c$),
 ('names', 'inventory_transfers_list (all)', $c$public.inventory_transfers_list(null)$c$),
 ('read', 'inventory_transfer_stock', $c$public.inventory_transfer_stock({store})$c$),
 ('blind', 'inventory_tracking_codes', $c$public.inventory_tracking_codes({store})$c$),
 ('read', 'inventory_request_detail', $c$public.inventory_request_detail({pur})$c$),
 ('blind', 'inventory_people', $c$(select jsonb_agg(x.name) from public.inventory_people() x)$c$),
 ('read', 'clinic_review_inbox', $c$public.clinic_review_inbox()$c$),
 ('read', 'nursing_stores expiry', $c$public.nursing_stores('expiry')$c$),
 ('blind', 'nursing_stores moves', $c$public.nursing_stores('moves')$c$),
 ('blind', 'nursing_stores waste', $c$public.nursing_stores('waste')$c$),
 ('read', 'report_stock_shortage_expiry', $c$public.report_stock_shortage_expiry(null, null)$c$),
 ('read', 'report_stock_shortage_expiry (branch)', $c$public.report_stock_shortage_expiry(null, {branch})$c$),
 ('blind', 'beauty_supplies_card', $c$public.beauty_supplies_card()$c$),
 ('read', 'clinic_reception_masters', $c$public.clinic_reception_masters({ws})$c$),
 ('blind', 'clinic_reception_store_stock', $c$public.clinic_reception_store_stock({ws}, array[{ritem}]::uuid[])$c$),
 ('read', 'clinic_reception_supply_sale context', $c$public.clinic_reception_supply_sale({ws}, 'context')$c$),
 ('read', 'clinic_reception_supply_sale stores', $c$public.clinic_reception_supply_sale({ws}, 'stores')$c$),
 ('blind', 'visit_usage list', $c$(public.clinic_reception_visit_usage({ws}, 'list', '{}')) - 'rows'$c$),
 ('blind', 'inventory_patient_supply_context', $c$public.inventory_patient_supply_context({store}, {item})$c$),
 ('blind', 'inventory_direct_invoice context', $c$public.inventory_direct_invoice('context')$c$),
 ('suppliers', 'clinic_finance_supplier_invoices', $c$public.clinic_finance_supplier_invoices('list')$c$),
 ('suppliers', 'clinic_finance_supplier_invoices statement', $c$public.clinic_finance_supplier_invoices('statement', jsonb_build_object('supplier_id', {sup}))$c$),
 ('suppliers', 'clinic_finance_supplier_invoices request', $c$public.clinic_finance_supplier_invoices('print_pr', jsonb_build_object('order_id', {pur}))$c$),
 ('suppliers', 'clinic_finance_supplier_return pending', $c$public.clinic_finance_supplier_return('pending')$c$),
 ('suppliers', 'clinic_finance_supplier_discount list', $c$public.clinic_finance_supplier_discount('list')$c$),
 ('suppliers', 'clinic_finance_supplier_page', $c$public.clinic_finance_supplier_page('list')$c$),
 ('act', 'inventory_consume_at issue', $c$public.inventory_consume_at({store}, {item}, 1, 'issue', 'تجربة')$c$),
 ('act', 'inventory_consume_at waste', $c$public.inventory_consume_at({store}, {item}, 1, 'waste', 'تجربة')$c$),
 ('act', 'inventory_prepare_count', $c$public.inventory_prepare_count({cnt})::text$c$),
 ('act', 'inventory_save_count_draft', $c$public.inventory_save_count_draft({cnt}, jsonb_build_array(jsonb_build_object('line_id', {cl}, 'counted_quantity', 90)))::text$c$),
 ('act', 'inventory_open_count_at', $c$public.inventory_open_count_at({store}, 'تجربة', public.my_admin_id(), now(), now() + interval '1 day', '')$c$),
 ('act', 'inventory_monthly_schedule', $c$public.inventory_monthly_schedule({store}, public.my_admin_id(), now(), 30)$c$),
 ('act', 'inventory_approve_import', $c$public.inventory_approve_import({imp}, false)::text$c$),
 ('act', 'inventory_stage_import', $c$public.inventory_stage_import({store}, 'opening', now(), 'x.xlsx', '[]')$c$),
 ('act', 'inventory_import_catalog', $c$public.inventory_import_catalog({store}, '[]', gen_random_uuid(), true)$c$),
 ('act', 'inventory_create_transfer', $c$public.inventory_create_transfer({store}, {store2}, null, jsonb_build_array(jsonb_build_object('item_id', {item}, 'quantity', 1)))$c$),
 ('act', 'inventory_review_transfer storekeeper', $c$public.inventory_review_transfer({tr}, 'storekeeper', true)::text$c$),
 ('act', 'inventory_review_transfer manager', $c$public.inventory_review_transfer({tr}, 'manager', true)::text$c$),
 ('act', 'inventory_dispatch_transfer', $c$public.inventory_dispatch_transfer({tr})::text$c$),
 ('act', 'inventory_confirm_transfer', $c$public.inventory_confirm_transfer({tr})::text$c$),
 ('act', 'inventory_transfer_dismiss', $c$public.inventory_transfer_dismiss({tr})::text$c$),
 ('act', 'inventory_supply_create', $c$public.inventory_supply_create({store}, jsonb_build_array(jsonb_build_object('item_id', {item}, 'quantity', 1)), 'تجربة', gen_random_uuid())$c$),
 ('read', 'inventory_missing context', $c$public.inventory_missing('context')$c$),
 ('act', 'inventory_missing create', $c$public.inventory_missing('create', jsonb_build_object('token', gen_random_uuid(), 'store', {store}, 'needed', 'week', 'lines', jsonb_build_array(jsonb_build_object('item', {item}, 'quantity', 1))))->'x'$c$),
 ('act', 'inventory_supply_process', $c$public.inventory_supply_process({req}, 'dispatch')::text$c$),
 ('act', 'inventory_supply_confirm', $c$public.inventory_supply_confirm({req})::text$c$),
 ('act', 'inventory_review_request', $c$public.inventory_review_request({pur}, true, 'تجربة')::text$c$),
 ('act', 'inventory_review_request_legacy_supply', $c$public.inventory_review_request_legacy_supply({req}, true, 'تجربة')::text$c$),
 ('act', 'inventory_fulfill_issue', $c$public.inventory_fulfill_issue({pur}, '[]', '')::text$c$),
 ('act', 'inventory_receive_invoice', $c$public.inventory_receive_invoice({pur}, '[]', 'x', current_date, '', gen_random_uuid())$c$),
 ('act', 'inventory_resolve_alert', $c$public.inventory_resolve_alert({al})::text$c$),
 ('act', 'inventory_assign_location', $c$public.inventory_assign_location({store}, public.my_admin_id(), 'counter')::text$c$),
 ('act', 'inventory_rename_structure', $c$public.inventory_rename_structure({store}, 'اسم تاني', 'location')::text$c$),
 ('act', 'inventory_rename_structure branch', $c$public.inventory_rename_structure({branch}, 'اسم تاني', 'branch')::text$c$),
 ('act', 'inventory_save_structure', $c$public.inventory_save_structure('مخزن جديد', {branch})$c$),
 ('act', 'inventory_dispense_patient', $c$public.inventory_dispense_patient(jsonb_build_object('workspace_id', {ws}, 'location_id', {store}), gen_random_uuid())$c$),
 ('act', 'supply_sale set_stores', $c$public.clinic_reception_supply_sale({ws}, 'set_stores', jsonb_build_object('location_ids', jsonb_build_array({rloc})))$c$),
 ('act', 'supply_sale sell', $c$public.clinic_reception_supply_sale({ws}, 'sell', jsonb_build_object('token', gen_random_uuid(), 'patient_id', {pat}, 'location_id', {rloc}, 'patient_confirmed', true, 'lines', jsonb_build_array(jsonb_build_object('item_id', {ritem}, 'quantity', 1, 'sale_price', (select sale_price from clinic_reception.items where id = {ritem})))))->'amount'$c$);
create temp table _d(tbl text, sql text) on commit drop;   -- direct reads, with the role of the app
insert into _d select t, 'select jsonb_agg(to_jsonb(x)) from (select ' || (select string_agg(quote_ident(a.attname), ', ' order by a.attnum) from pg_attribute a where a.attrelid = ('public.' || t)::regclass and a.attnum > 0 and not a.attisdropped
    and has_column_privilege('authenticated', a.attrelid, a.attnum, 'select')) || ' from public.' || t || case t when 'inventory_movements' then ' where created_at > now() - interval ''3 days''' when 'inventory_lots' then ' where received_at > now() - interval ''3 days''' else '' end || ') x' from unnest(array['inventory_locations', 'inventory_lots', 'inventory_movements', 'inventory_requests', 'inventory_request_lines', 'inventory_alerts',
  'inventory_count_sessions', 'inventory_count_lines', 'inventory_count_schedules', 'inventory_import_batches', 'inventory_location_staff', 'inventory_audit_events', 'inventory_transfers', 'inventory_transfer_lines']) t;

-- ---------- Swnw before
create temp table _real on commit drop as select a.id, a.user_id u from public.admins a where a.active and a.user_id is not null and a.id not in (select a from _w) and (a.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'head_nursing')
   or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'head_nursing')) or exists (select 1 from public.inventory_location_staff s where s.admin_id = a.id) or exists (select 1 from public.inventory_supply_access s where s.admin_id = a.id));
create temp table _f(phase text, who text, pick text, fn text, ans text, ok boolean) on commit drop;
create function pg_temp.answers(p_phase text) returns void language plpgsql as $$
declare w record; c record; j jsonb; p text; begin
  -- invented people: every call; the owner and the financial manager with every branch and with the main branch picked
  for w in select k from _w where coalesce(br, 's') = 's' order by k loop
    foreach p in array case when w.k in ('owner', 'fin') then array['all', 'main'] else array['own'] end loop
      perform pg_temp.pick(w.k, case when p = 'main' then pg_temp.v('c.d') end);
      for c in select * from _c order by n loop
        perform pg_temp.act(w.k); j := pg_temp.try(pg_temp.fill(c.sql, 's'));
        -- an answer that is a new id is only compared as «done»
        insert into _f values (p_phase, w.k, p, c.fn, md5(case when c.kind = 'act' then coalesce(j->>'error', 'done') || coalesce(j->>'state', '') || pg_temp.canon(coalesce(j->'entries', '[]')) || coalesce(j->>'rows', '') else pg_temp.canon(j) end), (j->>'ok')::boolean);
      end loop;
      for c in select * from _d loop perform pg_temp.act(w.k); j := pg_temp.try(c.sql, 'authenticated'); insert into _f values (p_phase, w.k, p, 'table ' || c.tbl, md5(pg_temp.canon(j)), (j->>'ok')::boolean); end loop;
    end loop;
  end loop;
  -- real accounts, with the branch each of them has picked: reads only
  for w in select id, u from _real loop
    for c in select * from _c where kind <> 'act' and fn not like 'report%' order by n loop perform pg_temp.sign(w.u); j := pg_temp.try(pg_temp.fill(c.sql, 's')); insert into _f values (p_phase, w.id::text, 'real', c.fn, md5(pg_temp.canon(j)), (j->>'ok')::boolean); end loop;
  end loop;
  perform pg_temp.act(null);
end $$;
select pg_temp.answers('before'); insert into _t(k) values ('answers before');
-- the test must see a wrong branch when there is one: before the files, with another branch picked
do $g$ declare j jsonb; begin perform pg_temp.pick('owner', pg_temp.v('c.z')); perform pg_temp.act('owner'); j := pg_temp.try(pg_temp.fill((select sql from _c where fn = 'inventory_consume_at issue'), 's'));
  insert into _r values (10, j#>>'{entries,0,1}' = (select v from _v where k = 'c.z'), 'the test sees the difference: before the files the entry follows the branch picked');
  perform pg_temp.pick('owner', null); perform pg_temp.act(null); end $g$;

-- 20261229600000_stores_branch_gate
-- >>> body 20261229600000_stores_branch_gate >>>
do $$ begin
  if to_regprocedure('public.inventory_store_branch(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.my_branch_ids()') is null or public.default_branch_id() is null then raise exception 'نظام الفروع غير مكتمل'; end if;
end $$;

-- scope-decision: public.inventory_store_branch = shared
-- THE ONE PLACE that says which branch a store belongs to. No branch (the central store, or no store at all) = the main branch.
-- Any number of branches: nothing here knows a branch by its id. A level above the branch would be added here and in inventory_branch_act / inventory_branch_read.
create function public.inventory_store_branch(p_location uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select l.branch_id from public.inventory_locations l where l.id = p_location), public.default_branch_id()) $$;

-- ACT: may this person work in the branch? The picker has no say, so changing it never blocks or moves a sale
create function public.inventory_branch_act(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.sees_all_branches() or coalesce(coalesce(p_branch, public.default_branch_id()) = any(public.my_branch_ids()), false) $$;
create function public.inventory_store_act(p_location uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.inventory_branch_act(public.inventory_store_branch(p_location)) $$;

-- READ: the same branches, narrowed by the picker. The answer of public.branch_read_ids() (nothing picked, or a pick that is no longer theirs = all of their branches),
-- written out because it is asked once per row in places
create function public.inventory_branch_read(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.inventory_branch_act(p_branch) and not exists (select 1 from public.admin_active_branch k where k.admin_id = public.my_admin_id()
    and k.branch_id is distinct from coalesce(p_branch, public.default_branch_id()) and k.branch_id = any(public.my_branch_ids())) $$;
create function public.inventory_store_read(p_location uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.inventory_branch_read(public.inventory_store_branch(p_location)) $$;
-- the same for every store at once, for lists: ask once, then compare
create function public.inventory_read_stores() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(l.id), '{}') from public.inventory_locations l where public.inventory_store_read(l.id) $$;

revoke all on function public.inventory_store_branch(uuid) from public, anon;
grant execute on function public.inventory_store_branch(uuid) to authenticated, service_role;
revoke all on function public.inventory_branch_act(uuid) from public, anon;
grant execute on function public.inventory_branch_act(uuid) to authenticated, service_role;
revoke all on function public.inventory_store_act(uuid) from public, anon;
grant execute on function public.inventory_store_act(uuid) to authenticated, service_role;
revoke all on function public.inventory_branch_read(uuid) from public, anon;
grant execute on function public.inventory_branch_read(uuid) to authenticated, service_role;
revoke all on function public.inventory_store_read(uuid) from public, anon;
grant execute on function public.inventory_store_read(uuid) to authenticated, service_role;
revoke all on function public.inventory_read_stores() from public, anon;
grant execute on function public.inventory_read_stores() to authenticated, service_role;

do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_location_can(uuid,text)', 'a30deef94c8390ac48ce81ec6822b750', 'ec96054f304109e5b371dbc25eb0e4b9'),
    ('public.inventory_my_access()', 'a76c2618f2d73822d3ef15006dd1957f', 'dab9545eaab5a77f5b332d3180f9e665'),
    ('public.inventory_prepare_count(uuid)', 'a3d8fc94813bf8cad72ebf8623e0561e', '9ee089736484ef5e191348b4afbdcbf4'),
    ('public.inventory_save_count_draft(uuid,jsonb,boolean)', 'f99c86342f79aaccf94820839e22e62f', '449a71583c17df1db5b8b80b8466e36f'),
    ('clinic_finance.inventory_snapshot_before_invoice(uuid)', '1930d47fe7af330a199f8cba5c39763a', '43750134d6fcf6bb6c3fb9b10ff6f9f8'),
    ('public.inventory_stores_overview()', 'afca5bbb21a491e20173d8706ea13da2', 'aca03d33412dec6e6192e551d7744bc6')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_location_can(uuid,text)', 1, 1, $x$then p_action in ('view','manage',$x$,
        $x$then p_action in ('view','access','manage',$x$),
      ('public.inventory_location_can(uuid,text)', 2, 1, $x$case p_action when 'view' then true when 'manage'$x$,
        $x$case p_action when 'view' then true when 'access' then true when 'manage'$x$),
      ('public.inventory_location_can(uuid,text)', 3, 1, $x$ else false end) end;$x$,
        $x$ else false end) end
 -- the store's branch: reading follows the branch picker, an action only asks whether the person may act in that branch
 and case when p_action='view' then public.inventory_store_read(p_location) else public.inventory_store_act(p_location) end;$x$),
      ('public.inventory_my_access()', 1, 1, $x$public.inventory_location_can(l.id,'view')$x$,
        $x$public.inventory_location_can(l.id,'access')$x$),
      ('public.inventory_prepare_count(uuid)', 1, 1, $x$not public.inventory_location_can(s.location_id,'view')$x$,
        $x$not public.inventory_location_can(s.location_id,'access')$x$),
      ('public.inventory_save_count_draft(uuid,jsonb,boolean)', 1, 1, $x$not public.inventory_location_can(s.location_id,'view')$x$,
        $x$not public.inventory_location_can(s.location_id,'access')$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 1, 1, $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب'; end if;$x$,
        $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب' using hint=case when public.inventory_is_manager() or public.inventory_my_access() then 'no_store_in_branch' else '' end; end if;$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 2, 1, $x$where l.active and (public.inventory_location_can(l.id,'view') or public.inventory_location_can(v_loc,'request')))$x$,
        $x$where l.active and (public.inventory_location_can(l.id,'view') or (public.inventory_location_can(v_loc,'request') and public.inventory_store_act(l.id))))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 3, 1, $x$where a.active and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$,
        $x$where a.active and public.inventory_store_act(s.location_id) and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 4, 1, $x$from public.inventory_movements where public.inventory_location_can(location_id,'view') group by$x$,
        $x$from public.inventory_movements where location_id in (select l.id from public.inventory_locations l where public.inventory_location_can(l.id,'view')) group by$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 5, 1, $x$where (can_manage or r.requester_id=me) order by r.requested_at$x$,
        $x$where (r.requester_id=me or (can_manage and public.inventory_store_branch(r.supply_location_id)=public.inventory_store_branch(v_loc))) order by r.requested_at$x$),
      ('public.inventory_stores_overview()', 1, 1, $x$where r.requester_id = me or exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage'))$x$,
        $x$where r.requester_id = me or ((case when r.supply_location_id is null then (select public.inventory_store_read(null)) else r.supply_location_id = any((select public.inventory_read_stores())::uuid[]) end) and exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage')))$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
-- <<< body 20261229600000_stores_branch_gate <<<
-- 20261229610000_stores_branch_side_doors
-- >>> body 20261229610000_stores_branch_side_doors >>>
do $$ begin
  if to_regprocedure('public.inventory_store_read(uuid)') is null then raise exception 'طبّق 20261229600000 أولًا'; end if;
  if to_regprocedure('clinic_finance.ws_branch(uuid)') is null or to_regprocedure('clinic_finance.supplier_opening_branch_ok()') is null then raise exception 'نظام الفروع غير مكتمل'; end if;
  if to_regprocedure('public.inventory_lot_seen(uuid,uuid[],boolean)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- Direct reads of the tables (the functions above them do not pass through these rules).
-- Both compare with the stores the policies hand them, public.inventory_read_stores():
-- scope-decision: public.inventory_lot_seen = delegated
-- scope-decision: public.inventory_audit_seen = delegated
-- a batch is seen by whoever reads a branch it moved in; one that never moved belongs to the main branch
create function public.inventory_lot_seen(p_lot uuid, p_stores uuid[], p_main boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.inventory_movements m where m.lot_id = p_lot and m.location_id = any(p_stores))
      or (p_main and not exists (select 1 from public.inventory_movements m where m.lot_id = p_lot)) $$;
-- a log line follows its transfer, import, request or store; anything else (items, prices, branches) belongs to the main branch
create function public.inventory_audit_seen(p_entity uuid, p_stores uuid[], p_main boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(
    (select t.source_id = any(p_stores) or t.destination_id = any(p_stores) from public.inventory_transfers t where t.id = p_entity),
    (select b.location_id = any(p_stores) from public.inventory_import_batches b where b.id = p_entity),
    (select case when r.supply_location_id is null then p_main else r.supply_location_id = any(p_stores) end from public.inventory_requests r where r.id = p_entity),
    (select l.id = any(p_stores) from public.inventory_locations l where l.id = p_entity), p_main) $$;
revoke all on function public.inventory_lot_seen(uuid, uuid[], boolean) from public, anon;
grant execute on function public.inventory_lot_seen(uuid, uuid[], boolean) to authenticated, service_role;
revoke all on function public.inventory_audit_seen(uuid, uuid[], boolean) from public, anon;
grant execute on function public.inventory_audit_seen(uuid, uuid[], boolean) to authenticated, service_role;

create policy inventory_branch_scope on public.inventory_requests as restrictive for select to authenticated
  using (requester_id = (select public.my_admin_id()) or case when supply_location_id is null then (select public.inventory_store_read(null)) else supply_location_id = any((select public.inventory_read_stores())::uuid[]) end);
create policy inventory_branch_scope on public.inventory_lots as restrictive for select to authenticated using (public.inventory_lot_seen(id, (select public.inventory_read_stores()), (select public.inventory_store_read(null))));
create policy inventory_branch_scope on public.inventory_alerts as restrictive for select to authenticated using ((select public.inventory_store_read(null)));
create policy inventory_branch_scope on public.inventory_import_batches as restrictive for select to authenticated using (location_id = any((select public.inventory_read_stores())::uuid[]));
create policy inventory_branch_scope on public.inventory_location_staff as restrictive for select to authenticated using (admin_id = (select public.my_admin_id()) or location_id = any((select public.inventory_read_stores())::uuid[]));
create policy inventory_branch_scope on public.inventory_audit_events as restrictive for select to authenticated using (public.inventory_audit_seen(entity_id, (select public.inventory_read_stores()), (select public.inventory_store_read(null))));
create policy inventory_branch_scope on public.inventory_count_schedules as restrictive for select to authenticated using (location_id = any((select public.inventory_read_stores())::uuid[]));
create policy inventory_branch_work on public.inventory_count_schedules as restrictive for all to authenticated using (public.inventory_store_act(location_id)) with check (public.inventory_store_act(location_id));

do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_review_request_legacy_supply(uuid,boolean,text)', 'f72a0cd8f5e915c6590f123073853a22', '8fe68ec1c5ced3aae5367d98f456c5bb'),
    ('clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', '6473b448027c41d518db93f8e05115b8', '0798d4147a74b59cd515d9198be6bb2f'),
    ('public.inventory_supply_can_read(uuid)', 'c773dd452ebf49114b40f4fc7b7683b2', '42d2ac23c53a866fb5b23bbe3930e08a'),
    ('public.inventory_supply_can_request(uuid)', '7a0f0bd5eb805b30a36caa1741243c38', '0ce8c35afa5c6ccfd7032bd5a8c477fd'),
    ('public.inventory_supply_snapshot()', '9e0dff2490a60a697d5a0b832a9db402', 'f1e8f738288e89ab91ba055cdfa1c192'),
    ('clinic_finance.review_inbox_before_hr5a()', '9af3733cd7e0b489ca6eab99c36611fb', 'b4e3e7c4ce2e91ad7dd82fde75c2984e'),
    ('clinic_finance.review_inbox_before_entity_kinds()', '752bf10cb05fbde349f2435e58fb85e6', '1fb58d7814a8ee115fb223534d8ec20f'),
    ('public.inventory_resolve_alert(uuid)', '273b475d6ef10aa6b882d345d471c61f', '2cd71dc43b65a6d71e8eefeeea1d1670'),
    ('public.report_daily_flash(date,uuid)', '0b2d0018366cde637ec1d987f71a4fbc', 'e9b58af2be9dcd0b1596c1dc279afe63'),
    ('public.inventory_assign_location(uuid,uuid,text,boolean)', '01fbc185bbc06e706779740065b8c311', 'd60790624f0b89e5c41d700905938888'),
    ('public.inventory_rename_structure(uuid,text,text)', '20469d366e51b24bb1e9240019094631', 'da4c4a806103a3a3ef3cc2c623488ccd'),
    ('public.inventory_save_structure(text,uuid,uuid,boolean)', '3670a815ba643efde3b61dc97f73f3d3', '232c32949aa171c02196b6543686081d'),
    ('public.inventory_transfer_stock(uuid)', '7a52a72881c5b66bbef597ea99b58456', 'a62594d596da2ec1a2bd235c02bbcfd2'),
    ('clinic_finance.beauty_can_report()', 'f221c8de5b5edd8133132fcc8146612c', '7f5607fb5ea2f944f237469ef03be18c'),
    ('public.beauty_supplies_report(uuid,text)', '2b746c6b6ba1895da0d136082bb32879', '55883674b57fb819104956057cee86ef'),
    ('public.nursing_stores(text,jsonb)', 'cc3a83f564dfe9c9b873833ea72d1aeb', '81d09bbf8184f5ee3ff2f95e07894084'),
    ('clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', 'ca978c5f4f326fe4ac14ee0c92173e3c', '3f1d7e2fe9905d01262da37a433a75df'),
    ('public.report_locations(uuid)', '40fbd958b0c5f7a0caf65573989b1abc', '959cdfb95eb85a9e8a82e0f4f6d4f500'),
    ('public.clinic_finance_supplier_invoices(text,jsonb)', 'b3e33b723938a5f2ad8e5258f9810354', 'a53cecbe8f3b79b4df65cd0da2970ade'),
    ('public.clinic_finance_supplier_return(text,jsonb)', 'ff4ebb34a12466a08c6a74c7f857a64f', 'e0544902d3163b62269f9adf7af4f673'),
    ('public.clinic_finance_supplier_discount(text,jsonb)', '659ad9c63a4b3c7a4ff2b6d9b458e4a4', '69509fe19b7db2cc6f1849935606afa2'),
    ('public.clinic_reception_supply_sale(uuid,text,jsonb)', 'd2ca44f2d81bb4b5687d5cfd290f6886', 'af9585f85ac3b8b43bd452f567163937'),
    ('public.clinic_reception_store_stock(uuid,uuid[])', 'c7bdd907f10980905a19ea0c27a2801a', '6ede71f1c8278a284d3632c3a1f537c8'),
    ('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', '85c0a2d98a9145f3d29b263b869eba74', '33ef37edbf594d2fe6812b687e954a34'),
    ('clinic_reception.sync_native_links(uuid)', '0a0f3ad69f949a6e139162c7fe5d84ba', 'a22dbcf98d64699674d4147dfbc8b924'),
    ('clinic_reception.native_links_differ(uuid)', 'a0d13b976c31080226faf0b10eccc7e3', '69acb154992e388300410a90cc1ec667'),
    ('public.clinic_reception_masters(uuid)', 'a8f7e9d6e9cf6c4383d3430c3e639e40', '2d17e9ac74b4b487cec22dcc61e6c3b3'),
    ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 'f5171b29aa1187baadcaff36c25d90d7', '8abbfa43391bd809812fcde210ce6a60')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_review_request_legacy_supply(uuid,boolean,text)', 1, 1, $x$  update public.inventory_requests set
$x$,
        $x$  if exists(select 1 from public.inventory_requests r where r.id=p_id and not public.inventory_store_act(r.supply_location_id)) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
  update public.inventory_requests set
$x$),
      ('clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', 1, 1, $x$raise exception 'غير مسموح بطلب مستلزمات';end if;
$x$,
        $x$raise exception 'غير مسموح بطلب مستلزمات';end if;
 if not public.inventory_store_act(null) then raise exception 'طلبات الشراء والصرف متاحة حاليًا لمخزن الفرع الرئيسي فقط' using errcode='42501';end if;
$x$),
      ('public.inventory_supply_can_read(uuid)', 1, 1, $x$or public.inventory_supply_can_manage(r.supply_location_id))$x$,
        $x$or (public.inventory_store_read(r.supply_location_id) and public.inventory_supply_can_manage(r.supply_location_id)))$x$),
      ('public.inventory_supply_can_request(uuid)', 1, 1, $x$and l.active and l.id=p_location and not$x$,
        $x$and l.active and l.id=p_location and public.inventory_store_act(l.id) and not$x$),
      ('public.inventory_supply_snapshot()', 1, 1, $x$where l.active and (public.inventory_supply_can_request(l.id)$x$,
        $x$where l.active and public.inventory_store_read(l.id) and (public.inventory_supply_can_request(l.id)$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 1, 1, $x$where q.staff_supply and q.status = 'pending' and case when$x$,
        $x$where q.staff_supply and q.status = 'pending' and public.inventory_store_read(q.supply_location_id) and case when$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 2, 1, $x$where not q.staff_supply and q.status = 'pending';$x$,
        $x$where not q.staff_supply and q.status = 'pending' and (select public.inventory_store_read(null));$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 3, 1, $x$where t.lane is not null;$x$,
        $x$where t.lane is not null and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id));$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 4, 1, $x$where s.status = 'submitted' and public.inventory_location_can(s.location_id, 'manager');$x$,
        $x$where s.status = 'submitted' and public.inventory_store_read(s.location_id) and public.inventory_location_can(s.location_id, 'manager');$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 5, 1, $x$where b.status = 'pending' and public.inventory_location_can(b.location_id, 'manager');$x$,
        $x$where b.status = 'pending' and public.inventory_store_read(b.location_id) and public.inventory_location_can(b.location_id, 'manager');$x$),
      ('clinic_finance.review_inbox_before_entity_kinds()', 1, 1, $x$       and public.inventory_location_can(t.destination_id, 'receive');$x$,
        $x$       and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id)) and public.inventory_location_can(t.destination_id, 'receive');$x$),
      ('clinic_finance.review_inbox_before_entity_kinds()', 2, 1, $x$and t.received_at > now() - interval '14 days'
$x$,
        $x$and t.received_at > now() - interval '14 days' and public.inventory_store_act(t.source_id) and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id))
$x$),
      ('public.inventory_resolve_alert(uuid)', 1, 1, $x$raise exception 'Not allowed'; end if;
$x$,
        $x$raise exception 'Not allowed'; end if;
  if not public.inventory_store_act(null) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
$x$),
      ('public.report_daily_flash(date,uuid)', 1, 1, $x$where alert_type = 'low_stock' and resolved_at is null)$x$,
        $x$where alert_type = 'low_stock' and resolved_at is null and (p_branch is null or p_branch = public.default_branch_id())
                     and (public.my_admin_id() is null or public.inventory_store_act(null)))$x$),
      ('public.inventory_assign_location(uuid,uuid,text,boolean)', 1, 1, $x$raise exception 'غير مسموح بتعديل المسؤوليات'; end if;
$x$,
        $x$raise exception 'غير مسموح بتعديل المسؤوليات'; end if;
 if not public.inventory_store_act(p_location) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
$x$),
      ('public.inventory_rename_structure(uuid,text,text)', 1, 1, $x$ if p_kind='branch' then
$x$,
        $x$ if (p_kind='branch' and not public.inventory_branch_act(p_id)) or (p_kind='location' and not public.inventory_store_act(p_id)) then raise exception 'هذا المكان خارج فروعك' using errcode='42501'; end if;
 if p_kind='branch' then
$x$),
      ('public.inventory_save_structure(text,uuid,uuid,boolean)', 1, 1, $x$ if p_new_branch then
$x$,
        $x$ if (not coalesce(p_new_branch,false) and not public.inventory_branch_act(p_branch)) or (p_copy_branch is not null and not public.inventory_branch_act(p_copy_branch)) then raise exception 'هذا الفرع خارج فروعك' using errcode='42501'; end if;
 if p_new_branch then
$x$),
      ('public.inventory_transfer_stock(uuid)', 1, 1, $x$  if me is null or not (public.inventory_location_can(p_source, 'view')$x$,
        $x$  if me is null or not public.inventory_store_act(p_source) or not (public.inventory_location_can(p_source, 'access')$x$),
      ('clinic_finance.beauty_can_report()', 1, 1, $x$where id = public.my_admin_id() and active)
$x$,
        $x$where id = public.my_admin_id() and active)
     and public.inventory_store_act(null)
$x$),
      ('public.beauty_supplies_report(uuid,text)', 1, 1, $x$from public.inventory_movements m where m.item_id = p_item
$x$,
        $x$from public.inventory_movements m where m.item_id = p_item
                  and m.location_id in (select l.id from public.inventory_locations l where public.inventory_store_branch(l.id) = public.inventory_store_branch(null))
$x$),
      ('public.nursing_stores(text,jsonb)', 1, 2, $x$(br is null or l.branch_id is null or l.branch_id = any(br))$x$,
        $x$(br is null or public.inventory_store_branch(l.id) = any(br))$x$),
      ('clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', 1, 1, $x$(p_branches is null or l.branch_id is null or l.branch_id = any(p_branches))$x$,
        $x$(p_branches is null or public.inventory_store_branch(l.id) = any(p_branches))$x$),
      ('public.report_locations(uuid)', 1, 1, $x$   where p_branch is null or l.branch_id = p_branch
$x$,
        $x$   where (p_branch is null or l.branch_id = p_branch)
     -- no person = a scheduled report; a person reads only the stores of the branches they may act in, and with no branch asked for, the picked one
     and (public.my_admin_id() is null or (public.inventory_store_act(l.id) and (p_branch is not null or public.inventory_store_read(l.id))))
$x$),
      ('public.clinic_finance_supplier_invoices(text,jsonb)', 1, 1, $x$  me := clinic_finance.require_access('view');
  p := coalesce(p, '{}');
$x$,
        $x$  me := clinic_finance.require_access('view');
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
  p := coalesce(p, '{}');
$x$),
      ('public.clinic_finance_supplier_return(text,jsonb)', 1, 1, $x$  p := coalesce(p, '{}');
$x$,
        $x$  p := coalesce(p, '{}');
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
$x$),
      ('public.clinic_finance_supplier_discount(text,jsonb)', 1, 1, $x$  else raise exception 'إجراء غير معروف'; end if;
$x$,
        $x$  else raise exception 'إجراء غير معروف'; end if;
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
$x$),
      ('public.clinic_reception_supply_sale(uuid,text,jsonb)', 1, 1, $x$raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;
$x$,
        $x$raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('public.clinic_reception_store_stock(uuid,uuid[])', 1, 1, $x$begin
  if p_items is null$x$,
        $x$begin
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
  if p_items is null$x$),
      ('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', 1, 1, $x$raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
$x$,
        $x$raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('clinic_reception.sync_native_links(uuid)', 1, 1, $x$from public.inventory_locations l where l.active and not exists($x$,
        $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id)=clinic_finance.ws_branch(p_workspace) and not exists($x$),
      ('clinic_reception.native_links_differ(uuid)', 1, 1, $x$from public.inventory_locations l where l.active and not exists ($x$,
        $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id) = clinic_finance.ws_branch(p_workspace) and not exists ($x$),
      ('public.clinic_reception_masters(uuid)', 1, 1, $x$raise exception 'راجع صلاحية الحسابات';end if;
$x$,
        $x$raise exception 'راجع صلاحية الحسابات';end if;
 if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('public.clinic_reception_masters(uuid)', 2, 1, $x$from public.inventory_locations where active)$x$,
        $x$from public.inventory_locations where active and public.inventory_store_branch(id)=clinic_finance.ws_branch(p_workspace))$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 1, 1, $x$    raise exception 'استخدم مساحة الاستقبال المتصلة';
  end if;
$x$,
        $x$    raise exception 'استخدم مساحة الاستقبال المتصلة';
  end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 2, 1, $x$from public.inventory_locations l where l.active),$x$,
        $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id) = clinic_finance.ws_branch(p_workspace)),$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 3, 1, $x$where item_id = i.id and lot_id is not null group by location_id$x$,
        $x$where item_id = i.id and lot_id is not null
                                 and location_id in (select sl.id from public.inventory_locations sl where public.inventory_store_branch(sl.id) = clinic_finance.ws_branch(p_workspace)) group by location_id$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
-- <<< body 20261229610000_stores_branch_side_doors <<<
-- 20261229620000_stores_entry_branch
-- >>> body 20261229620000_stores_entry_branch >>>
do $$ begin
  if to_regprocedure('public.inventory_store_branch(uuid)') is null then raise exception 'طبّق 20261229600000 أولًا'; end if;
  if to_regprocedure('clinic_finance.post_stock_entry(uuid,text,uuid,text,uuid,text,text,numeric)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- clinic_finance.post with the branch of the store, through the setting clinic_finance.stamp_branch() already reads. The setting is put back as it was
create function clinic_finance.post_stock_entry(p_location uuid, p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare was text := coalesce(current_setting('clinic_finance.entry_branch', true), ''); v uuid;
begin
  perform set_config('clinic_finance.entry_branch', public.inventory_store_branch(p_location)::text, true);
  v := clinic_finance.post(p_source, p_source_id, p_description, p_shift, p_debit, p_credit, p_amount);
  perform set_config('clinic_finance.entry_branch', was, true);
  return v;
end $$;
revoke all on function clinic_finance.post_stock_entry(uuid, text, uuid, text, uuid, text, text, numeric) from public, anon, authenticated;

do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('clinic_finance.post_purchase()', 'f44281dc3459be5d95eb2669bfb9d302', 'b5be9c9281192307a434bdccd326a369'),
    ('clinic_finance.post_inventory_usage()', '9ca0c6793403a3357a3c021a6b357de8', '403e77033bd36738e06977a08d7b5541'),
    ('clinic_finance.post_waste()', '0dae92aa7c44a3ae8814fe976cf6a536', '057b060b1b5833692d9abcc04c303f16'),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', '63b59a98e8908457249709cd08cf70b9', 'd555771fdeb514712cfab366f9c8aff9')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('clinic_finance.post_purchase()', 1, 1, $x$perform clinic_finance.post('inventory_purchase'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_purchase'$x$),
      ('clinic_finance.post_inventory_usage()', 1, 1, $x$perform clinic_finance.post('inventory_usage'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_usage'$x$),
      ('clinic_finance.post_inventory_usage()', 2, 1, $x$perform clinic_finance.post('inventory_count'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_count'$x$),
      ('clinic_finance.post_waste()', 1, 1, $x$perform clinic_finance.post('inventory_waste'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_waste'$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 1, 1, $x$from public.inventory_locations l where l.active and l.is_main),$x$,
        $x$from public.inventory_locations l where l.active and l.is_main and public.inventory_store_branch(l.id) = public.inventory_store_branch(central)),$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 2, 1, $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main;$x$,
        $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main
     and public.inventory_store_branch(id) = public.inventory_store_branch(central);$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
-- <<< body 20261229620000_stores_entry_branch <<<
insert into _t(k) values ('three files applied');

-- ---------- Swnw after: every answer the same
select pg_temp.answers('after'); insert into _t(k) values ('answers after');
insert into _r select 1, count(*) filter (where a.ans is distinct from b.ans) = 0 and count(*) > 0 and count(a.*) = count(b.*), 'Swnw unchanged: ' || coalesce(b.who, a.who) || ' (' || coalesce(b.pick, a.pick) || '), ' || count(*) || ' answers, ' || count(*) filter (where b.ok) || ' not refused'
    || coalesce(' — changed: ' || string_agg(coalesce(b.fn, a.fn), ', ') filter (where a.ans is distinct from b.ans), '')
  from (select * from _f where phase = 'before' and pick <> 'real') b full join (select * from _f where phase = 'after' and pick <> 'real') a using (who, pick, fn) group by coalesce(b.who, a.who), coalesce(b.pick, a.pick);
insert into _r select 2, count(*) filter (where a.ans is distinct from b.ans) = 0, 'real accounts with a store role: ' || count(distinct b.who) || ' people, ' || count(*) || ' answers, changed ' || count(*) filter (where a.ans is distinct from b.ans)
    || coalesce(' in ' || (select string_agg(distinct x.fn, ', ') from _f x join _f y on y.who = x.who and y.fn = x.fn and y.pick = 'real' and y.phase = 'after' where x.pick = 'real' and x.phase = 'before' and x.ans <> y.ans), '')
  from _f b join _f a on a.who = b.who and a.fn = b.fn and a.pick = 'real' and a.phase = 'after' where b.pick = 'real' and b.phase = 'before';

-- ---------- the other branches get stores, and each side calls everything with every other side's ids
select pg_temp.seed('z', pg_temp.v('c.z'), 'ZZMARK', 'zk', 'zn', 'za'), pg_temp.seed('t', pg_temp.v('c.t'), 'TTMARK', 'tk', 'tn', 'ta'), pg_temp.seed('h', pg_temp.v('c.h'), 'HHMARK', 'hk', 'hn', 'ha');
do $l$ begin perform pg_temp.act('owner'); perform clinic_reception.sync_native_links(pg_temp.v('c.ws')); perform pg_temp.act(null); end $l$;
insert into _r select 3, not exists (select 1 from clinic_reception.locations where inventory_location_id in (select v::uuid from _v where k ~ '^[zth]\.store')), 'the other branch''s stores do not enter the reception workspace';
create temp table _x(side text, who text, fn text, kind text, res text, note text) on commit drop;
do $x$
declare w record; c record; j jsonb; side text; mk text; base jsonb; txt text; res text; begin
  for w in select p.k, m.x side, m.mk from _w p cross join (values ('s', 'SWMARK'), ('z', 'ZZMARK'), ('t', 'TTMARK'), ('h', 'HHMARK')) m(x, mk)
            where p.k not in ('owner', 'fin', 'sr', 'nobody', 'two') and coalesce(p.br, 's') <> m.x order by 2, 1 loop
    side := w.side; mk := w.mk;
    base := pg_temp.try('select 1');
    for c in select kind, fn, sql, null::text rl from _c union all select 'table', 'table ' || tbl, sql, 'authenticated' from _d loop
      if c.sql like '%{pur}%' and side <> 's' or c.sql like '%{al}%' and side <> 's' or c.sql like '%{rloc}%' and side <> 's' then continue; end if;
      perform pg_temp.act(w.k); j := pg_temp.try(pg_temp.fill(c.sql, side), c.rl); txt := coalesce(j->>'v', '');
      txt := replace(txt, 'مورد ' || mk, '');   -- the supplier's name is shared between the branches on purpose
      if c.kind = 'names' then txt := replace(replace(txt, 'مخزن تاني ' || mk, ''), 'مخزن ' || mk, ''); end if;
      res := case when not (j->>'ok')::boolean then 'refused' when position(mk in txt) > 0 or (c.kind <> 'names' and position((select v from _v where k = side || '.store') in txt) > 0) then 'LEAK'
                  when c.kind = 'suppliers' then 'LEAK' when j->'rows' is distinct from base->'rows' or j->'marked' is distinct from base->'marked' then 'WROTE' when c.kind = 'act' then 'ACCEPTED' else 'nothing shown' end;
      insert into _x values (side, w.k, c.fn, c.kind, res, coalesce(j->>'error', ''));
    end loop;
  end loop; perform pg_temp.act(null);
end $x$;
-- a person sees the line that assigns them, a wrong one included
delete from _x where who = 'zx' and fn = 'table inventory_location_staff';
-- calling the supplier screens with another branch's supplier is not a crossing: the only balance there is belongs to the main branch
delete from _x where side <> 's' and kind = 'suppliers' and who in ('sm', 'sa', 'sk', 'sn', 'sh', 'none');
insert into _r select 4, count(*) filter (where res in ('LEAK', 'WROTE', 'ACCEPTED')) = 0, 'crossing: ' || who || ' with the ids of ' || case side when 's' then 'Swnw' when 'z' then 'the other hospital' when 't' then 'a second Swnw branch' else 'a second hospital' end || ': ' || count(*) || ' calls, refused ' || count(*) filter (where res = 'refused') || ', nothing shown ' || count(*) filter (where res = 'nothing shown')
    || coalesce(' — BAD: ' || string_agg(fn || ' ' || res, ', ') filter (where res in ('LEAK', 'WROTE', 'ACCEPTED')), '') from _x group by who, side;
-- the same calls are not empty for their own people, so the refusals above mean something
do $o$
declare c record; w record; j jsonb; hit boolean; begin
  for c in select kind, fn, sql, null::text rl from _c where kind in ('read', 'names', 'suppliers', 'act') and fn not in ('inventory_approve_import', 'inventory_stage_import', 'inventory_import_catalog', 'inventory_dispatch_transfer', 'inventory_confirm_transfer', 'inventory_transfer_dismiss', 'inventory_supply_confirm',
      'inventory_fulfill_issue', 'inventory_receive_invoice', 'inventory_dispense_patient') union all select 'read', 'table ' || tbl, sql, 'authenticated' from _d where tbl not in ('inventory_count_schedules', 'inventory_request_lines', 'inventory_count_lines', 'inventory_transfer_lines') loop
    hit := false;
    for w in select k from _w where k in ('owner', 'sm', 'sk', 'sa', 'sn', 'sh') loop perform pg_temp.act(w.k); j := pg_temp.try(pg_temp.fill(c.sql, 's'), c.rl); hit := hit or ((j->>'ok')::boolean and (c.kind in ('act', 'suppliers') or position('SWMARK' in coalesce(j->>'v', '')) > 0 or position(pg_temp.v('s.store')::text in coalesce(j->>'v', '')) > 0)); end loop;
    insert into _r values (5, hit, 'its own people can: ' || c.fn);
  end loop; perform pg_temp.act(null);
end $o$;

-- ---------- the picker reads, it does not stop work
do $p$
declare j jsonb; k jsonb; q text; w text; n1 text; c record; begin
  insert into _t(k) values ('crossing');
  -- the owner: picks each branch in turn
  perform pg_temp.act('owner'); perform pg_temp.pick('owner', pg_temp.v('c.z'));
  j := pg_temp.try('public.inventory_stores_overview()');
  insert into _r values (6, position('ZZMARK' in j::text) > 0 and position('SWMARK' in j::text) = 0, 'the other branch picked: its stores only');
  j := pg_temp.try(pg_temp.fill('public.inventory_workspace_snapshot({store})', 's')); insert into _r values (6, not (j->>'ok')::boolean, 'the other branch picked: a Swnw store does not open');
  insert into _r values (6, public.inventory_my_access(), 'and the stores tab stays');
  perform pg_temp.pick('owner', pg_temp.v('c.d')); j := pg_temp.try('public.inventory_stores_overview()'); insert into _r values (6, position('ZZMARK' in j::text) = 0 and position('SWMARK' in j::text) > 0, 'Swnw picked: its stores only');
  perform pg_temp.pick('owner', null); j := pg_temp.try('public.inventory_stores_overview()'); insert into _r values (6, position('ZZMARK' in j::text) > 0 and position('SWMARK' in j::text) > 0, 'every branch: all of them');
  -- one manager of two of the four branches
  perform pg_temp.act('two'); j := pg_temp.try('public.inventory_stores_overview()'); insert into _r values (6, position('SWMARK' in j::text) > 0 and position('TTMARK' in j::text) > 0 and position('ZZMARK' in j::text) = 0 and position('HHMARK' in j::text) = 0, 'a manager of two branches: these two, not the hospitals');
  perform pg_temp.pick('two', pg_temp.v('c.t')); j := pg_temp.try('public.inventory_stores_overview()'); insert into _r values (6, position('SWMARK' in j::text) = 0 and position('TTMARK' in j::text) > 0, 'and picks one of them: that one only');
  insert into _r values (7, public.inventory_location_can(pg_temp.v('s.store'), 'manage') and not public.inventory_location_can(pg_temp.v('h.store'), 'manage'), 'while the work in the other one goes on');
  perform pg_temp.pick('two', null); perform pg_temp.act('owner');
  -- every action of the main branch gives the same result and the same entries whatever is picked
  for w in select x from unnest(array['owner', 'fin']) x loop
    n1 := null;
    for c in select fn, sql from _c where kind = 'act' loop
      perform pg_temp.pick(w, null), pg_temp.act(w); j := pg_temp.try(pg_temp.fill(c.sql, 's')) - 'v' - 'marked';
      perform pg_temp.pick(w, pg_temp.v('c.z')), pg_temp.act(w); k := pg_temp.try(pg_temp.fill(c.sql, 's')) - 'v' - 'marked';
      -- for a sale at the desk: the sale itself, its accounts and its amounts. These files do not change how the reception writes its entries
      if c.fn = 'supply_sale sell' then j := replace(j::text, pg_temp.v('c.z')::text, pg_temp.v('c.d')::text)::jsonb; k := replace(k::text, pg_temp.v('c.z')::text, pg_temp.v('c.d')::text)::jsonb; end if;
      if pg_temp.canon(j) is distinct from pg_temp.canon(k) then n1 := concat_ws(', ', n1, c.fn); end if;
    end loop;
    insert into _r values (7, n1 is null, 'every action on a Swnw store is the same with the other branch picked: ' || w || coalesce(' — differs: ' || n1, ''));
  end loop;
  -- picked in the middle: a count opened under one branch is saved under another
  perform pg_temp.pick('owner', pg_temp.v('c.d')); perform pg_temp.act('owner'); perform public.inventory_prepare_count(pg_temp.v('s.cnt')); perform pg_temp.pick('owner', pg_temp.v('c.z'));
  j := pg_temp.try(pg_temp.fill((select sql from _c where fn = 'inventory_save_count_draft'), 's')); insert into _r values (7, (j->>'ok')::boolean, 'the picker changed in the middle of a count: it still saves ' || coalesce(j->>'error', ''));
  -- the entry follows the store
  foreach q in array array['issue', 'waste'] loop
    j := pg_temp.try(pg_temp.fill((select sql from _c where fn = 'inventory_consume_at ' || q), 's')); insert into _r values (8, j#>>'{entries,0,1}' = pg_temp.v('c.d')::text and j#>>'{entries,1,5}' = pg_temp.v('c.d')::text, q || ' from a Swnw store with the other branch picked: the entry is Swnw''s');
    perform pg_temp.pick('owner', pg_temp.v('c.d')); k := pg_temp.try(pg_temp.fill((select sql from _c where fn = 'inventory_consume_at ' || q), 'z')); insert into _r values (8, k#>>'{entries,0,1}' = pg_temp.v('c.z')::text, q || ' from the other branch''s store with Swnw picked: the entry is the other branch''s');
    perform pg_temp.pick('owner', pg_temp.v('c.z'));
  end loop;
  for q in select x from unnest(array['s', 'z', 't', 'h']) x loop
    j := pg_temp.try(pg_temp.fill($c$pg_temp.buy({store})$c$, q)); insert into _r values (8, j#>>'{entries,0,1}' = pg_temp.v(q || '.branch')::text and j#>>'{entries,0,0}' = 'inventory_purchase', 'a purchase received in a store of ' || q || ': the entry is that branch''s ' || coalesce(j->>'error', ''));
    j := pg_temp.try(pg_temp.fill($c$pg_temp.adjust({store})$c$, q)); insert into _r values (8, j#>>'{entries,0,1}' = pg_temp.v(q || '.branch')::text and j#>>'{entries,0,0}' = 'inventory_count', 'a count difference in a store of ' || q || ': the entry is that branch''s');
  end loop;
  insert into _r values (8, coalesce(current_setting('clinic_finance.entry_branch', true), '') = '', 'and the setting is left empty');
  -- a person without a branch, a store without a branch
  insert into _r values (9, public.inventory_store_branch(pg_temp.v('c.cen')) = pg_temp.v('c.d') and public.inventory_store_branch(null) = pg_temp.v('c.d'), 'the central store = the main branch');
  perform pg_temp.act('none'); insert into _r values (9, public.inventory_location_can(pg_temp.v('s.store'), 'receive') and not public.inventory_location_can(pg_temp.v('z.store'), 'receive'), 'a person without a branch works in Swnw only, as today');
  perform pg_temp.act('zk'); insert into _r values (9, not public.inventory_location_can(pg_temp.v('c.cen'), 'view') and public.inventory_location_can(pg_temp.v('z.store'), 'storekeeper'), 'the other branch''s storekeeper: own store yes, the central store no');
  for w in select p.k from _w p loop for q in select x from unnest(array[null, 'c.d', 'c.z', 'c.t']) x loop
    perform pg_temp.pick(w, pg_temp.v(q)), pg_temp.act(w);
    if (public.inventory_branch_read(pg_temp.v('c.z')) is distinct from (public.branch_read_ids() is null or pg_temp.v('c.z') = any(public.branch_read_ids())))
       or (public.inventory_branch_read(null) is distinct from (public.branch_read_ids() is null or pg_temp.v('c.d') = any(public.branch_read_ids()))) then n1 := concat_ws(', ', n1, w); end if;
  end loop; perform pg_temp.pick(w, null); end loop;
  insert into _r values (9, n1 is null, 'reading follows public.branch_read_ids() for everybody, whatever is picked' || coalesce(' — not: ' || n1, ''));
  perform pg_temp.act('zh'); insert into _r values (9, not public.inventory_supply_can_request(pg_temp.v('s.store')), 'allowed by mistake to ask supplies from a store of another branch: refused');
  perform pg_temp.act('zx'); insert into _r values (9, not public.inventory_location_can(pg_temp.v('s.store'), 'storekeeper') and not public.inventory_supply_can_request(pg_temp.v('s.store')), 'assigned by mistake to a store of another branch: refused');
  perform pg_temp.act('zm'); update public.inventory_locations set active = false where id in (pg_temp.v('z.store'), pg_temp.v('z.store2'));
  begin perform public.inventory_workspace_snapshot(null); q := 'opened'; exception when others then get stacked diagnostics q = pg_exception_hint; end;
  insert into _r values (9, q = 'no_store_in_branch', 'a branch without stores: the screen is told so');
  update public.inventory_locations set active = true where id in (pg_temp.v('z.store'), pg_temp.v('z.store2'));
  perform pg_temp.act(null); insert into _r values (9, not public.inventory_location_can(pg_temp.v('s.store'), 'view') and not public.inventory_store_read(null) and not public.inventory_store_act(null), 'nobody signed in: nothing');
  insert into _r select 9, count(*) = 8 and not bool_or(has_function_privilege('anon', p.oid, 'execute')), 'the eight helpers are not for the public' from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('inventory_store_branch', 'inventory_store_act', 'inventory_store_read', 'inventory_branch_act', 'inventory_branch_read', 'inventory_read_stores', 'inventory_lot_seen', 'inventory_audit_seen');
end $p$;

-- >>> rollback 20261229620000_stores_entry_branch >>>
do $$ begin if to_regprocedure('clinic_finance.post_stock_entry(uuid,text,uuid,text,uuid,text,text,numeric)') is null then raise exception 'الملف غير مطبّق'; end if; end $$;
do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('clinic_finance.post_purchase()', 'b5be9c9281192307a434bdccd326a369', 'f44281dc3459be5d95eb2669bfb9d302'),
    ('clinic_finance.post_inventory_usage()', '403e77033bd36738e06977a08d7b5541', '9ca0c6793403a3357a3c021a6b357de8'),
    ('clinic_finance.post_waste()', '057b060b1b5833692d9abcc04c303f16', '0dae92aa7c44a3ae8814fe976cf6a536'),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 'd555771fdeb514712cfab366f9c8aff9', '63b59a98e8908457249709cd08cf70b9')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('clinic_finance.post_purchase()', 1, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_purchase'$x$,
        $x$perform clinic_finance.post('inventory_purchase'$x$),
      ('clinic_finance.post_inventory_usage()', 1, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_count'$x$,
        $x$perform clinic_finance.post('inventory_count'$x$),
      ('clinic_finance.post_inventory_usage()', 2, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_usage'$x$,
        $x$perform clinic_finance.post('inventory_usage'$x$),
      ('clinic_finance.post_waste()', 1, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_waste'$x$,
        $x$perform clinic_finance.post('inventory_waste'$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 1, 1, $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main
     and public.inventory_store_branch(id) = public.inventory_store_branch(central);$x$,
        $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main;$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 2, 1, $x$from public.inventory_locations l where l.active and l.is_main and public.inventory_store_branch(l.id) = public.inventory_store_branch(central)),$x$,
        $x$from public.inventory_locations l where l.active and l.is_main),$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
drop function clinic_finance.post_stock_entry(uuid, text, uuid, text, uuid, text, text, numeric);
-- <<< rollback 20261229620000_stores_entry_branch <<<
-- >>> rollback 20261229610000_stores_branch_side_doors >>>
do $$ begin if to_regprocedure('public.inventory_lot_seen(uuid,uuid[],boolean)') is null then raise exception 'الملف غير مطبّق'; end if; end $$;
drop policy inventory_branch_scope on public.inventory_requests;
drop policy inventory_branch_scope on public.inventory_lots;
drop policy inventory_branch_scope on public.inventory_alerts;
drop policy inventory_branch_scope on public.inventory_import_batches;
drop policy inventory_branch_scope on public.inventory_location_staff;
drop policy inventory_branch_scope on public.inventory_audit_events;
drop policy inventory_branch_scope on public.inventory_count_schedules;
drop policy inventory_branch_work on public.inventory_count_schedules;
do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_review_request_legacy_supply(uuid,boolean,text)', '8fe68ec1c5ced3aae5367d98f456c5bb', 'f72a0cd8f5e915c6590f123073853a22'),
    ('clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', '0798d4147a74b59cd515d9198be6bb2f', '6473b448027c41d518db93f8e05115b8'),
    ('public.inventory_supply_can_read(uuid)', '42d2ac23c53a866fb5b23bbe3930e08a', 'c773dd452ebf49114b40f4fc7b7683b2'),
    ('public.inventory_supply_can_request(uuid)', '0ce8c35afa5c6ccfd7032bd5a8c477fd', '7a0f0bd5eb805b30a36caa1741243c38'),
    ('public.inventory_supply_snapshot()', 'f1e8f738288e89ab91ba055cdfa1c192', '9e0dff2490a60a697d5a0b832a9db402'),
    ('clinic_finance.review_inbox_before_hr5a()', 'b4e3e7c4ce2e91ad7dd82fde75c2984e', '9af3733cd7e0b489ca6eab99c36611fb'),
    ('clinic_finance.review_inbox_before_entity_kinds()', '1fb58d7814a8ee115fb223534d8ec20f', '752bf10cb05fbde349f2435e58fb85e6'),
    ('public.inventory_resolve_alert(uuid)', '2cd71dc43b65a6d71e8eefeeea1d1670', '273b475d6ef10aa6b882d345d471c61f'),
    ('public.report_daily_flash(date,uuid)', 'e9b58af2be9dcd0b1596c1dc279afe63', '0b2d0018366cde637ec1d987f71a4fbc'),
    ('public.inventory_assign_location(uuid,uuid,text,boolean)', 'd60790624f0b89e5c41d700905938888', '01fbc185bbc06e706779740065b8c311'),
    ('public.inventory_rename_structure(uuid,text,text)', 'da4c4a806103a3a3ef3cc2c623488ccd', '20469d366e51b24bb1e9240019094631'),
    ('public.inventory_save_structure(text,uuid,uuid,boolean)', '232c32949aa171c02196b6543686081d', '3670a815ba643efde3b61dc97f73f3d3'),
    ('public.inventory_transfer_stock(uuid)', 'a62594d596da2ec1a2bd235c02bbcfd2', '7a52a72881c5b66bbef597ea99b58456'),
    ('clinic_finance.beauty_can_report()', '7f5607fb5ea2f944f237469ef03be18c', 'f221c8de5b5edd8133132fcc8146612c'),
    ('public.beauty_supplies_report(uuid,text)', '55883674b57fb819104956057cee86ef', '2b746c6b6ba1895da0d136082bb32879'),
    ('public.nursing_stores(text,jsonb)', '81d09bbf8184f5ee3ff2f95e07894084', 'cc3a83f564dfe9c9b873833ea72d1aeb'),
    ('clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', '3f1d7e2fe9905d01262da37a433a75df', 'ca978c5f4f326fe4ac14ee0c92173e3c'),
    ('public.report_locations(uuid)', '959cdfb95eb85a9e8a82e0f4f6d4f500', '40fbd958b0c5f7a0caf65573989b1abc'),
    ('public.clinic_finance_supplier_invoices(text,jsonb)', 'a53cecbe8f3b79b4df65cd0da2970ade', 'b3e33b723938a5f2ad8e5258f9810354'),
    ('public.clinic_finance_supplier_return(text,jsonb)', 'e0544902d3163b62269f9adf7af4f673', 'ff4ebb34a12466a08c6a74c7f857a64f'),
    ('public.clinic_finance_supplier_discount(text,jsonb)', '69509fe19b7db2cc6f1849935606afa2', '659ad9c63a4b3c7a4ff2b6d9b458e4a4'),
    ('public.clinic_reception_supply_sale(uuid,text,jsonb)', 'af9585f85ac3b8b43bd452f567163937', 'd2ca44f2d81bb4b5687d5cfd290f6886'),
    ('public.clinic_reception_store_stock(uuid,uuid[])', '6ede71f1c8278a284d3632c3a1f537c8', 'c7bdd907f10980905a19ea0c27a2801a'),
    ('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', '33ef37edbf594d2fe6812b687e954a34', '85c0a2d98a9145f3d29b263b869eba74'),
    ('clinic_reception.sync_native_links(uuid)', 'a22dbcf98d64699674d4147dfbc8b924', '0a0f3ad69f949a6e139162c7fe5d84ba'),
    ('clinic_reception.native_links_differ(uuid)', '69acb154992e388300410a90cc1ec667', 'a0d13b976c31080226faf0b10eccc7e3'),
    ('public.clinic_reception_masters(uuid)', '2d17e9ac74b4b487cec22dcc61e6c3b3', 'a8f7e9d6e9cf6c4383d3430c3e639e40'),
    ('clinic_reception.visit_usage_full(uuid,text,jsonb)', '8abbfa43391bd809812fcde210ce6a60', 'f5171b29aa1187baadcaff36c25d90d7')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_review_request_legacy_supply(uuid,boolean,text)', 1, 1, $x$  if exists(select 1 from public.inventory_requests r where r.id=p_id and not public.inventory_store_act(r.supply_location_id)) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
  update public.inventory_requests set
$x$,
        $x$  update public.inventory_requests set
$x$),
      ('clinic_finance.inventory_request_before_dates(text,text,text,jsonb)', 1, 1, $x$raise exception 'غير مسموح بطلب مستلزمات';end if;
 if not public.inventory_store_act(null) then raise exception 'طلبات الشراء والصرف متاحة حاليًا لمخزن الفرع الرئيسي فقط' using errcode='42501';end if;
$x$,
        $x$raise exception 'غير مسموح بطلب مستلزمات';end if;
$x$),
      ('public.inventory_supply_can_read(uuid)', 1, 1, $x$or (public.inventory_store_read(r.supply_location_id) and public.inventory_supply_can_manage(r.supply_location_id)))$x$,
        $x$or public.inventory_supply_can_manage(r.supply_location_id))$x$),
      ('public.inventory_supply_can_request(uuid)', 1, 1, $x$and l.active and l.id=p_location and public.inventory_store_act(l.id) and not$x$,
        $x$and l.active and l.id=p_location and not$x$),
      ('public.inventory_supply_snapshot()', 1, 1, $x$where l.active and public.inventory_store_read(l.id) and (public.inventory_supply_can_request(l.id)$x$,
        $x$where l.active and (public.inventory_supply_can_request(l.id)$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 1, 1, $x$where b.status = 'pending' and public.inventory_store_read(b.location_id) and public.inventory_location_can(b.location_id, 'manager');$x$,
        $x$where b.status = 'pending' and public.inventory_location_can(b.location_id, 'manager');$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 2, 1, $x$where s.status = 'submitted' and public.inventory_store_read(s.location_id) and public.inventory_location_can(s.location_id, 'manager');$x$,
        $x$where s.status = 'submitted' and public.inventory_location_can(s.location_id, 'manager');$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 3, 1, $x$where t.lane is not null and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id));$x$,
        $x$where t.lane is not null;$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 4, 1, $x$where not q.staff_supply and q.status = 'pending' and (select public.inventory_store_read(null));$x$,
        $x$where not q.staff_supply and q.status = 'pending';$x$),
      ('clinic_finance.review_inbox_before_hr5a()', 5, 1, $x$where q.staff_supply and q.status = 'pending' and public.inventory_store_read(q.supply_location_id) and case when$x$,
        $x$where q.staff_supply and q.status = 'pending' and case when$x$),
      ('clinic_finance.review_inbox_before_entity_kinds()', 1, 1, $x$and t.received_at > now() - interval '14 days' and public.inventory_store_act(t.source_id) and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id))
$x$,
        $x$and t.received_at > now() - interval '14 days'
$x$),
      ('clinic_finance.review_inbox_before_entity_kinds()', 2, 1, $x$       and (public.inventory_store_read(t.source_id) or public.inventory_store_read(t.destination_id)) and public.inventory_location_can(t.destination_id, 'receive');$x$,
        $x$       and public.inventory_location_can(t.destination_id, 'receive');$x$),
      ('public.inventory_resolve_alert(uuid)', 1, 1, $x$raise exception 'Not allowed'; end if;
  if not public.inventory_store_act(null) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
$x$,
        $x$raise exception 'Not allowed'; end if;
$x$),
      ('public.report_daily_flash(date,uuid)', 1, 1, $x$where alert_type = 'low_stock' and resolved_at is null and (p_branch is null or p_branch = public.default_branch_id())
                     and (public.my_admin_id() is null or public.inventory_store_act(null)))$x$,
        $x$where alert_type = 'low_stock' and resolved_at is null)$x$),
      ('public.inventory_assign_location(uuid,uuid,text,boolean)', 1, 1, $x$raise exception 'غير مسموح بتعديل المسؤوليات'; end if;
 if not public.inventory_store_act(p_location) then raise exception 'هذا المخزن خارج فروعك' using errcode='42501'; end if;
$x$,
        $x$raise exception 'غير مسموح بتعديل المسؤوليات'; end if;
$x$),
      ('public.inventory_rename_structure(uuid,text,text)', 1, 1, $x$ if (p_kind='branch' and not public.inventory_branch_act(p_id)) or (p_kind='location' and not public.inventory_store_act(p_id)) then raise exception 'هذا المكان خارج فروعك' using errcode='42501'; end if;
 if p_kind='branch' then
$x$,
        $x$ if p_kind='branch' then
$x$),
      ('public.inventory_save_structure(text,uuid,uuid,boolean)', 1, 1, $x$ if (not coalesce(p_new_branch,false) and not public.inventory_branch_act(p_branch)) or (p_copy_branch is not null and not public.inventory_branch_act(p_copy_branch)) then raise exception 'هذا الفرع خارج فروعك' using errcode='42501'; end if;
 if p_new_branch then
$x$,
        $x$ if p_new_branch then
$x$),
      ('public.inventory_transfer_stock(uuid)', 1, 1, $x$  if me is null or not public.inventory_store_act(p_source) or not (public.inventory_location_can(p_source, 'access')$x$,
        $x$  if me is null or not (public.inventory_location_can(p_source, 'view')$x$),
      ('clinic_finance.beauty_can_report()', 1, 1, $x$where id = public.my_admin_id() and active)
     and public.inventory_store_act(null)
$x$,
        $x$where id = public.my_admin_id() and active)
$x$),
      ('public.beauty_supplies_report(uuid,text)', 1, 1, $x$from public.inventory_movements m where m.item_id = p_item
                  and m.location_id in (select l.id from public.inventory_locations l where public.inventory_store_branch(l.id) = public.inventory_store_branch(null))
$x$,
        $x$from public.inventory_movements m where m.item_id = p_item
$x$),
      ('public.nursing_stores(text,jsonb)', 1, 2, $x$(br is null or public.inventory_store_branch(l.id) = any(br))$x$,
        $x$(br is null or l.branch_id is null or l.branch_id = any(br))$x$),
      ('clinic_reception.stores_ops(timestamp with time zone,timestamp with time zone,uuid[])', 1, 1, $x$(p_branches is null or public.inventory_store_branch(l.id) = any(p_branches))$x$,
        $x$(p_branches is null or l.branch_id is null or l.branch_id = any(p_branches))$x$),
      ('public.report_locations(uuid)', 1, 1, $x$   where (p_branch is null or l.branch_id = p_branch)
     -- no person = a scheduled report; a person reads only the stores of the branches they may act in, and with no branch asked for, the picked one
     and (public.my_admin_id() is null or (public.inventory_store_act(l.id) and (p_branch is not null or public.inventory_store_read(l.id))))
$x$,
        $x$   where p_branch is null or l.branch_id = p_branch
$x$),
      ('public.clinic_finance_supplier_invoices(text,jsonb)', 1, 1, $x$  me := clinic_finance.require_access('view');
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
  p := coalesce(p, '{}');
$x$,
        $x$  me := clinic_finance.require_access('view');
  p := coalesce(p, '{}');
$x$),
      ('public.clinic_finance_supplier_return(text,jsonb)', 1, 1, $x$  p := coalesce(p, '{}');
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
$x$,
        $x$  p := coalesce(p, '{}');
$x$),
      ('public.clinic_finance_supplier_discount(text,jsonb)', 1, 1, $x$  else raise exception 'إجراء غير معروف'; end if;
  if public.my_admin_id() is not null and not clinic_finance.supplier_opening_branch_ok() then raise exception 'الموردين تبع الفرع الرئيسي' using errcode = '42501'; end if;
$x$,
        $x$  else raise exception 'إجراء غير معروف'; end if;
$x$),
      ('public.clinic_reception_supply_sale(uuid,text,jsonb)', 1, 1, $x$raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$,
        $x$raise exception 'بيع المستلزمات في المساحة الفعلية بس'; end if;
$x$),
      ('public.clinic_reception_store_stock(uuid,uuid[])', 1, 1, $x$begin
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
  if p_items is null$x$,
        $x$begin
  if p_items is null$x$),
      ('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)', 1, 1, $x$raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$,
        $x$raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
$x$),
      ('clinic_reception.sync_native_links(uuid)', 1, 1, $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id)=clinic_finance.ws_branch(p_workspace) and not exists($x$,
        $x$from public.inventory_locations l where l.active and not exists($x$),
      ('clinic_reception.native_links_differ(uuid)', 1, 1, $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id) = clinic_finance.ws_branch(p_workspace) and not exists ($x$,
        $x$from public.inventory_locations l where l.active and not exists ($x$),
      ('public.clinic_reception_masters(uuid)', 1, 1, $x$from public.inventory_locations where active and public.inventory_store_branch(id)=clinic_finance.ws_branch(p_workspace))$x$,
        $x$from public.inventory_locations where active)$x$),
      ('public.clinic_reception_masters(uuid)', 2, 1, $x$raise exception 'راجع صلاحية الحسابات';end if;
 if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$,
        $x$raise exception 'راجع صلاحية الحسابات';end if;
$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 1, 1, $x$where item_id = i.id and lot_id is not null
                                 and location_id in (select sl.id from public.inventory_locations sl where public.inventory_store_branch(sl.id) = clinic_finance.ws_branch(p_workspace)) group by location_id$x$,
        $x$where item_id = i.id and lot_id is not null group by location_id$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 2, 1, $x$from public.inventory_locations l where l.active and public.inventory_store_branch(l.id) = clinic_finance.ws_branch(p_workspace)),$x$,
        $x$from public.inventory_locations l where l.active),$x$),
      ('clinic_reception.visit_usage_full(uuid,text,jsonb)', 3, 1, $x$    raise exception 'استخدم مساحة الاستقبال المتصلة';
  end if;
  if not public.inventory_branch_act(clinic_finance.ws_branch(p_workspace)) then raise exception 'مساحة الاستقبال هذه تخص فرعًا آخر' using errcode = '42501'; end if;
$x$,
        $x$    raise exception 'استخدم مساحة الاستقبال المتصلة';
  end if;
$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
drop function public.inventory_lot_seen(uuid, uuid[], boolean);
drop function public.inventory_audit_seen(uuid, uuid[], boolean);
-- <<< rollback 20261229610000_stores_branch_side_doors <<<
-- >>> rollback 20261229600000_stores_branch_gate >>>
do $$ begin
  if to_regprocedure('public.inventory_store_branch(uuid)') is null then raise exception 'الملف غير مطبّق'; end if;
  if to_regprocedure('public.inventory_lot_seen(uuid,uuid[],boolean)') is not null or to_regprocedure('clinic_finance.post_stock_entry(uuid,text,uuid,text,uuid,text,text,numeric)') is not null then raise exception 'ارجع عن 20261229620000 و20261229610000 أولًا'; end if;
end $$;
do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_location_can(uuid,text)', 'ec96054f304109e5b371dbc25eb0e4b9', 'a30deef94c8390ac48ce81ec6822b750'),
    ('public.inventory_my_access()', 'dab9545eaab5a77f5b332d3180f9e665', 'a76c2618f2d73822d3ef15006dd1957f'),
    ('public.inventory_prepare_count(uuid)', '9ee089736484ef5e191348b4afbdcbf4', 'a3d8fc94813bf8cad72ebf8623e0561e'),
    ('public.inventory_save_count_draft(uuid,jsonb,boolean)', '449a71583c17df1db5b8b80b8466e36f', 'f99c86342f79aaccf94820839e22e62f'),
    ('clinic_finance.inventory_snapshot_before_invoice(uuid)', '43750134d6fcf6bb6c3fb9b10ff6f9f8', '1930d47fe7af330a199f8cba5c39763a'),
    ('public.inventory_stores_overview()', 'aca03d33412dec6e6192e551d7744bc6', 'afca5bbb21a491e20173d8706ea13da2')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_location_can(uuid,text)', 1, 1, $x$ else false end) end
 -- the store's branch: reading follows the branch picker, an action only asks whether the person may act in that branch
 and case when p_action='view' then public.inventory_store_read(p_location) else public.inventory_store_act(p_location) end;$x$,
        $x$ else false end) end;$x$),
      ('public.inventory_location_can(uuid,text)', 2, 1, $x$case p_action when 'view' then true when 'access' then true when 'manage'$x$,
        $x$case p_action when 'view' then true when 'manage'$x$),
      ('public.inventory_location_can(uuid,text)', 3, 1, $x$then p_action in ('view','access','manage',$x$,
        $x$then p_action in ('view','manage',$x$),
      ('public.inventory_my_access()', 1, 1, $x$public.inventory_location_can(l.id,'access')$x$,
        $x$public.inventory_location_can(l.id,'view')$x$),
      ('public.inventory_prepare_count(uuid)', 1, 1, $x$not public.inventory_location_can(s.location_id,'access')$x$,
        $x$not public.inventory_location_can(s.location_id,'view')$x$),
      ('public.inventory_save_count_draft(uuid,jsonb,boolean)', 1, 1, $x$not public.inventory_location_can(s.location_id,'access')$x$,
        $x$not public.inventory_location_can(s.location_id,'view')$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 1, 1, $x$where (r.requester_id=me or (can_manage and public.inventory_store_branch(r.supply_location_id)=public.inventory_store_branch(v_loc))) order by r.requested_at$x$,
        $x$where (can_manage or r.requester_id=me) order by r.requested_at$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 2, 1, $x$from public.inventory_movements where location_id in (select l.id from public.inventory_locations l where public.inventory_location_can(l.id,'view')) group by$x$,
        $x$from public.inventory_movements where public.inventory_location_can(location_id,'view') group by$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 3, 1, $x$where a.active and public.inventory_store_act(s.location_id) and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$,
        $x$where a.active and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 4, 1, $x$where l.active and (public.inventory_location_can(l.id,'view') or (public.inventory_location_can(v_loc,'request') and public.inventory_store_act(l.id))))$x$,
        $x$where l.active and (public.inventory_location_can(l.id,'view') or public.inventory_location_can(v_loc,'request')))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 5, 1, $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب' using hint=case when public.inventory_is_manager() or public.inventory_my_access() then 'no_store_in_branch' else '' end; end if;$x$,
        $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب'; end if;$x$),
      ('public.inventory_stores_overview()', 1, 1, $x$where r.requester_id = me or ((case when r.supply_location_id is null then (select public.inventory_store_read(null)) else r.supply_location_id = any((select public.inventory_read_stores())::uuid[]) end) and exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage')))$x$,
        $x$where r.requester_id = me or exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage'))$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
drop function public.inventory_read_stores();
drop function public.inventory_store_read(uuid);
drop function public.inventory_branch_read(uuid);
drop function public.inventory_store_act(uuid);
drop function public.inventory_branch_act(uuid);
drop function public.inventory_store_branch(uuid);
-- <<< rollback 20261229600000_stores_branch_gate <<<
insert into _r select 11, not exists (
  (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f')
  union all
  (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the three rollbacks are exact: every function and grant is as it was';
insert into _r select 11, not exists ((select * from _pol except select tablename, policyname, cmd, qual, with_check from pg_policies) union all (select tablename, policyname, cmd, qual, with_check from pg_policies except select * from _pol)), 'and every policy';
insert into _t(k) values ('end');
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r
union all select 99, 'INFO', k || ': ' || round(extract(epoch from at - lag(at) over (order by at))) || ' s' from _t order by 1, 3;
rollback;
