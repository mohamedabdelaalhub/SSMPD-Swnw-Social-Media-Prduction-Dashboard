-- Live dry-run of 20261223240000_snapshot_read_no_wait — ONE short transaction ending in ROLLBACK: nothing is kept.
-- It never waits for the workspace row (SKIP LOCKED) and never builds the reception snapshot. If the mirror has something to copy, it holds
-- the row only for the copy itself (well under a second) and the rollback right after it. Prints counts and times only.
begin;
set local lock_timeout = '1s';
set local statement_timeout = '10s';
create temp table nw_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table nw_ctx on commit drop as select w.id ws, (select last_value from clinic_reception.catalog_input_epoch) epoch_now,
    (select epoch from clinic_reception.catalog_read_syncs s where s.workspace_id = w.id) epoch_last from clinic_reception.workspaces w
  where w.mode = 'live' and clinic_reception.ws_is_live(w.id) order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id and a.starts_at > now() - interval '7 days') desc limit 1;
create temp table nw_grants on commit drop as select p.oid, coalesce(p.proacl::text, '') acl, p.prosecdef, p.proconfig::text cfg from pg_proc p
  where p.oid in ('clinic_reception.sync_catalog_for_read_before_supervisor(uuid)'::regprocedure, 'clinic_reception.sync_catalog_before_supervisor(uuid)'::regprocedure);
-- >>> body >>>
create table clinic_reception.read_no_wait_saved_defs(name text primary key, def text not null);
alter table clinic_reception.read_no_wait_saved_defs enable row level security;
revoke all on clinic_reception.read_no_wait_saved_defs from public, anon, authenticated;

-- 1. does the mirror (clinic_reception.sync_native_links) have anything to write? The same conditions as its own statements, read only, no
--    lock; the cash of the shifts last. An item with a fixed price is compared with what its triggers store (whole pound, ceiling, never 0).
create function clinic_reception.native_links_differ(p_workspace uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from clinic_reception.workspaces where id = p_workspace and mode = 'live') then return false; end if;
  if exists (select 1 from clinic_reception.patients r join public.patients p on p.id = r.patient_id where r.workspace_id = p_workspace
      and (r.file_no, r.name, r.phone, r.gender) is distinct from (p.patient_code, p.full_name,
        case when nullif(btrim(coalesce(p.phone, '')), '') is null and nullif(btrim(coalesce(r.phone, '')), '') is not null then r.phone else coalesce(p.phone, '') end, p.gender)) then return true; end if;
  if exists (select 1 from clinic_reception.items r join public.inventory_items i on i.id = r.inventory_item_id where r.workspace_id = p_workspace
      and ((r.name, r.unit, r.markup, r.track_expiry) is distinct from (i.name, i.base_unit, i.markup_percent, i.track_lots)
        or (i.pricing_kind = 'fixed' and i.fixed_sale_price > 0
            and r.sale_price is distinct from round(clinic_reception.round_item_price(i.fixed_sale_price, nullif(to_jsonb(i)->>'max_sale_price', '')::numeric), 2)))) then return true; end if;
  if exists (select 1 from public.inventory_items i where i.active and not exists (select 1 from clinic_reception.items m where m.workspace_id = p_workspace and m.inventory_item_id = i.id))
    or exists (select 1 from public.inventory_locations l where l.active and not exists (select 1 from clinic_reception.locations r where r.workspace_id = p_workspace and r.inventory_location_id = l.id))
    or exists (select 1 from public.inventory_suppliers s where s.active and not exists (select 1 from clinic_reception.suppliers r where r.workspace_id = p_workspace and r.inventory_supplier_id = s.id))
    or exists (select 1 from clinic_finance.registers r where not exists (select 1 from clinic_reception.registers m where m.workspace_id = p_workspace and m.finance_register_id = r.id))
    or exists (select 1 from clinic_reception.registers m join clinic_finance.registers r on r.id = m.finance_register_id where m.workspace_id = p_workspace
                and (m.name, m.direction) is distinct from (r.name, r.operation_mode))
    or exists (select 1 from clinic_finance.shifts f join clinic_reception.registers r on r.finance_register_id = f.register_id and r.workspace_id = p_workspace
                where not exists (select 1 from clinic_reception.shifts m where m.workspace_id = p_workspace and m.finance_shift_id = f.id))
    or exists (select 1 from clinic_reception.shifts m join clinic_finance.shifts f on f.id = m.finance_shift_id where m.workspace_id = p_workspace
                and (m.status, m.closed_at, m.counted, m.reviewed_by, m.review_note) is distinct from (f.status, f.closed_at, f.counted, f.reviewed_by, f.review_note)) then return true; end if;
  return exists (select 1 from clinic_reception.shifts m join clinic_finance.shifts f on f.id = m.finance_shift_id cross join lateral (select clinic_finance.shift_cash(f.id) cash offset 0) c
                  where m.workspace_id = p_workspace and (m.expected, m.difference) is distinct from (c.cash, f.counted - c.cash));
end $$;
revoke all on function clinic_reception.native_links_differ(uuid) from public, anon, authenticated;

-- 2. the read: nothing differs → no lock; something differs → the lock only if it is free
do $do$
declare fn constant regprocedure := 'clinic_reception.sync_catalog_for_read_before_supervisor(uuid)'::regprocedure; m text;
begin
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> '4c0889b79668ea722c28e2f50276d13c' then raise exception 'sync_catalog_for_read_before_supervisor اتغيّرت عن النسخة المتوقعة (md5 %)', m; end if;
  insert into clinic_reception.read_no_wait_saved_defs values (fn::text, pg_get_functiondef(fn));
end $do$;
create or replace function clinic_reception.sync_catalog_for_read_before_supervisor(p_workspace uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare cur bigint; d date := clinic_reception.today(); m clinic_reception.catalog_read_syncs%rowtype; fresh boolean;
begin
  select last_value into cur from clinic_reception.catalog_input_epoch;
  select * into m from clinic_reception.catalog_read_syncs where workspace_id = p_workspace;
  fresh := found and m.day = d and m.epoch = cur and m.synced_at > clock_timestamp() - interval '5 minutes';
  -- nothing to copy: no lock, no write
  if fresh and not clinic_reception.native_links_differ(p_workspace) then return; end if;
  -- something to copy: only if the workspace is free. A read never waits — busy means the data as last mirrored
  perform 1 from clinic_reception.workspaces where id = p_workspace for update skip locked;
  if not found then return; end if;
  if fresh then
    perform clinic_reception.sync_native_links(p_workspace);
    return;
  end if;
  perform clinic_reception.sync_catalog(p_workspace);
  insert into clinic_reception.catalog_read_syncs(workspace_id, day, epoch, synced_at) values (p_workspace, d, cur, clock_timestamp())
    on conflict (workspace_id) do update set day = excluded.day, epoch = excluded.epoch, synced_at = excluded.synced_at;
end $$;
revoke all on function clinic_reception.sync_catalog_for_read_before_supervisor(uuid) from public, anon, authenticated;

-- 3. the catalogue sync no longer rewrites rows that are already off: same rows at the end, and the «nothing changed» counter stays still
do $do$
declare fn constant regprocedure := 'clinic_reception.sync_catalog_before_supervisor(uuid)'::regprocedure; d text := pg_get_functiondef(fn); i int; n int;
  a constant text[] := array[
    'update clinic_reception.services r set active=false where r.workspace_id=p_workspace and ',
    'update clinic_reception.services set active=false where workspace_id=p_workspace and pricing_service_id=x.id;',
    'update clinic_reception.entity_contracts r set status=''rejected'' where r.workspace_id=p_workspace and ',
    'update clinic_reception.entity_contracts set status=''rejected'' where workspace_id=p_workspace and external_contract_id=x.id;',
    'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and ',
    'update clinic_reception.package_templates set active=false where workspace_id=p_workspace and pricing_package_id=x.id;'];
  b constant text[] := array[
    'update clinic_reception.services r set active=false where r.workspace_id=p_workspace and r.active and ',
    'update clinic_reception.services set active=false where workspace_id=p_workspace and pricing_service_id=x.id and active;',
    'update clinic_reception.entity_contracts r set status=''rejected'' where r.workspace_id=p_workspace and r.status<>''rejected'' and ',
    'update clinic_reception.entity_contracts set status=''rejected'' where workspace_id=p_workspace and external_contract_id=x.id and status<>''rejected'';',
    'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and r.active and ',
    'update clinic_reception.package_templates set active=false where workspace_id=p_workspace and pricing_package_id=x.id and active;'];
  want constant int[] := array[1, 1, 1, 1, 1, 2];   -- the last one: a new version of a package, and a package with a setup error
begin
  for i in 1 .. 6 loop
    n := (length(d) - length(replace(d, a[i], ''))) / length(a[i]);
    if n <> want[i] then raise exception 'نقطة التعديل % في sync_catalog لقيتها % مرة (المتوقع %)', i, n, want[i]; end if;
  end loop;
  insert into clinic_reception.read_no_wait_saved_defs values (fn::text, d);
  for i in 1 .. 6 loop d := replace(d, a[i], b[i]); end loop;
  execute d;
end $do$;
-- <<< body <<<
do $do$
declare w uuid; t0 timestamptz; ms1 numeric; ms2 numeric; dif boolean; dif2 boolean; free boolean; def text := pg_get_functiondef('clinic_reception.sync_catalog_before_supervisor(uuid)'::regprocedure); a int; b int;
begin
  select ws into w from nw_ctx;
  insert into nw_res(chk, ok, detail) select '01 INFO the catalogue skip before this change: counter at the last read sync / now', true, epoch_last || ' / ' || epoch_now from nw_ctx;
  insert into nw_res(chk, ok, detail) values ('02 sync_catalog: the 7 «switch off» writes touch only rows that are on',
    (length(def) - length(replace(def, 'and r.active and ', ''))) / 17 = 2 and position('r.status<>''rejected'' and ' in def) > 0 and position('pricing_service_id=x.id and active;' in def) > 0
      and (length(def) - length(replace(def, 'pricing_package_id=x.id and active;', ''))) / 35 = 2 and position('external_contract_id=x.id and status<>''rejected'';' in def) > 0, 'text');
  insert into nw_res(chk, ok, detail) select '03 INFO rows already off that every sync was rewriting', true, 'services ' || (select count(*) from clinic_reception.services r where r.workspace_id = w and not r.active
      and not coalesce(r.placeholder, false) and (r.pricing_service_id is null or not exists (select 1 from public.pricing_services s where s.id = r.pricing_service_id and s.active and s.booking_enabled)))
    || ' · templates ' || (select count(*) from clinic_reception.package_templates r where r.workspace_id = w and not r.active
      and (r.pricing_package_id is null or not exists (select 1 from public.pricing_packages p where p.id = r.pricing_package_id and p.active and p.booking_enabled)));
  t0 := clock_timestamp(); dif := clinic_reception.native_links_differ(w); ms1 := extract(epoch from clock_timestamp() - t0) * 1000;
  insert into nw_res(chk, ok, detail) values ('04 the no-lock comparison runs in under 1 s', ms1 < 1000, round(ms1) || ' ms · something to copy now: ' || dif);
  -- is the row free right now? (told, not required: reception may be working). The mirror copy runs only when it is free
  begin perform 1 from clinic_reception.workspaces where id = w for update nowait; free := true; exception when lock_not_available then free := false; end;
  if free then
    t0 := clock_timestamp(); perform clinic_reception.sync_native_links(w); ms2 := extract(epoch from clock_timestamp() - t0) * 1000;
    dif2 := clinic_reception.native_links_differ(w);
    insert into nw_res(chk, ok, detail) values ('05 after a mirror copy the comparison says «nothing to copy» (else every opening would still lock)', not dif2, round(ms2) || ' ms copy');
  else insert into nw_res(chk, ok, detail) values ('05 workspace busy now — run again', false, 'busy'); end if;
end $do$;
insert into nw_res(chk, ok, detail) select '06 grants, security definer and search_path unchanged', bool_and((g.acl, g.prosecdef, g.cfg) is not distinct from (coalesce(p.proacl::text, ''), p.prosecdef, p.proconfig::text)), count(*) || ' functions'
  from nw_grants g join pg_proc p on p.oid = g.oid;
insert into nw_res(chk, ok, detail) select '07 the new function is private', not has_function_privilege('authenticated', 'clinic_reception.native_links_differ(uuid)', 'execute')
  and not has_function_privilege('anon', 'clinic_reception.native_links_differ(uuid)', 'execute'), 'grants';
insert into nw_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' rows' from nw_res;
select n, chk, ok, detail from nw_res order by n;
rollback;
