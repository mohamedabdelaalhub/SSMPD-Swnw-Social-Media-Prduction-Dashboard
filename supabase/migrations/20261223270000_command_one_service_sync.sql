-- A booking syncs only the service it books (owner 2026-12-23 «طب وليه بيعدي على 1400 خدمة؟ طب ما يقرب الخدمة اللي احنا مختارينها فقط»).
-- Before: 'book', 'order_add', 'package_sell' and 'quote' each re-priced every service, package and contract, under the workspace lock.
-- Now:  book / order_add → the chosen service · package_sell → the package and its services · quote (contract price) → its service, and the
--   full sync only when something changed / a new day / the line is not today's live contract price. collect and execute never ran it and still do not.
-- The price charged is still the live one: the same body prices one service or all of them. The screen's own full sync (20261223240000) shows new,
--   stopped and re-priced services at the next opening, as before; it also refreshes the contracts' prices of the other services.
-- Rollback: supabase/rollbacks/20261223270000_command_one_service_sync.rollback.sql — live dry-run: tests/command-one-service-sync-live-rollback.sql
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $$ begin
  if to_regclass('clinic_reception.one_service_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.read_no_wait_saved_defs') is null then raise exception 'طبّق 20261223240000 الأول'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.one_service_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.one_service_saved_defs enable row level security;
revoke all on clinic_reception.one_service_saved_defs from public, anon, authenticated;

-- 1. ONE body for both: the live catalogue sync, with an optional list of priced services and packages (null = everything, exactly as before).
--    The price, supplies, versions and refusals of a service come from the same lines in both cases.
do $do$
declare fn constant regprocedure := 'clinic_reception.sync_catalog_before_supervisor(uuid)'::regprocedure; d text := pg_get_functiondef(fn); n int; i int;
  h constant text := 'FUNCTION clinic_reception.sync_catalog_before_supervisor(p_workspace uuid)';
  p constant text[] := array[
    $a0$ perform clinic_reception.sync_native_links(p_workspace);
$a0$, $b0$ if p_services is null then perform clinic_reception.sync_native_links(p_workspace);end if;
$b0$,
    $a1$delete from clinic_reception.catalog_issues where workspace_id=p_workspace;$a1$, $b1$delete from clinic_reception.catalog_issues where workspace_id=p_workspace and (p_services is null or source_id=any(p_services||p_packages));$b1$,
    $a2$update clinic_reception.services r set active=false where r.workspace_id=p_workspace and r.active and $a2$, $b2$update clinic_reception.services r set active=false where r.workspace_id=p_workspace and r.active and (p_services is null or r.pricing_service_id=any(p_services)) and $b2$,
    $a3$select * from public.pricing_services where active and booking_enabled order by id$a3$, $b3$select * from public.pricing_services where active and booking_enabled and (p_services is null or id=any(p_services)) order by id$b3$,
    $a4$update clinic_reception.entity_contracts r set status='rejected' where r.workspace_id=p_workspace and r.status<>'rejected' and $a4$, $b4$update clinic_reception.entity_contracts r set status='rejected' where p_services is null and r.workspace_id=p_workspace and r.status<>'rejected' and $b4$,
    $a5$where c.status='active' and cardinality(c.booking_service_ids)>0 and $a5$, $b5$where p_services is null and c.status='active' and cardinality(c.booking_service_ids)>0 and $b5$,
    $a6$update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and r.active and $a6$, $b6$update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and r.active and (p_services is null or r.pricing_package_id=any(p_packages)) and $b6$,
    $a7$select * from public.pricing_packages where active and booking_enabled order by id$a7$, $b7$select * from public.pricing_packages where active and booking_enabled and (p_services is null or id=any(p_packages)) order by id$b7$];
begin
  insert into clinic_reception.one_service_saved_defs(name, def) values (fn::text, d);
  if (length(d) - length(replace(d, h, ''))) / length(h) <> 1 then raise exception 'رأس دالة المزامنة اتغيّر'; end if;
  d := replace(d, h, 'FUNCTION clinic_reception.sync_catalog_scoped(p_workspace uuid, p_services uuid[], p_packages uuid[])');
  for i in 1 .. array_length(p, 1) / 2 loop
    n := (length(d) - length(replace(d, p[2 * i - 1], ''))) / length(p[2 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في sync_catalog لقيتها % مرة', i, n; end if;
    d := replace(d, p[2 * i - 1], p[2 * i]);
  end loop;
  execute d;
end $do$;
revoke all on function clinic_reception.sync_catalog_scoped(uuid, uuid[], uuid[]) from public, anon, authenticated;
create or replace function clinic_reception.sync_catalog_before_supervisor(p_workspace uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform clinic_reception.sync_catalog_scoped(p_workspace, null, null); end $$;
revoke all on function clinic_reception.sync_catalog_before_supervisor(uuid) from public, anon, authenticated;

-- 2. what a command syncs: only what it touches. The caller already holds the workspace row and has run the mirror.
create function clinic_reception.sync_catalog_for_command(p_workspace uuid, p_action text, p_payload jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare svc uuid[]; pkg uuid; cur bigint; ln record; d date := clinic_reception.today();
begin
  if public.ro_is_sup_user() and clinic_reception.ws_is_live(p_workspace) then return; end if;
  if p_action in ('book', 'order_add') then
    select array[s.pricing_service_id] into svc from clinic_reception.services s
     where s.workspace_id = p_workspace and s.id = nullif(p_payload->>'service_id', '')::uuid and s.pricing_service_id is not null;
    if svc is not null then perform clinic_reception.sync_catalog_scoped(p_workspace, svc, '{}'); end if;   -- else the command itself refuses it, or it is «تتحدد عند الحضور»
  elsif p_action = 'package_sell' then
    select t.pricing_package_id into pkg from clinic_reception.package_templates t where t.workspace_id = p_workspace and t.id = nullif(p_payload->>'template_id', '')::uuid;
    if pkg is not null then
      select coalesce(array_agg(distinct (l->>'service_id')::uuid), '{}') into svc from public.pricing_packages p, jsonb_array_elements(coalesce(p.services_included, '[]'::jsonb)) l
       where p.id = pkg and nullif(l->>'service_id', '') is not null;
      perform clinic_reception.sync_catalog_scoped(p_workspace, svc, array[pkg]);
    end if;
  else
    -- a contract price («quote»): one refused service rejects its whole contract, so the contract part stays the full sync — but only when an
    -- input changed (the counter of 20261212970000), on a new day, or when this very line is not the live price of its service under its contract
    select array[s.pricing_service_id] into svc from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id
     where o.workspace_id = p_workspace and o.id = nullif(p_payload->>'order_id', '')::uuid and s.pricing_service_id is not null;
    if svc is not null then perform clinic_reception.sync_catalog_scoped(p_workspace, svc, '{}'); end if;
    select last_value into cur from clinic_reception.catalog_input_epoch;
    if exists (select 1 from clinic_reception.catalog_read_syncs m where m.workspace_id = p_workspace and m.day = d and m.epoch = cur) then
      select c.external_contract_id, c.source_terms->'pricing' pricing, s.pricing_service_id, s.price into ln
        from clinic_reception.entity_contracts c join clinic_reception.services s on s.workspace_id = c.workspace_id and s.code = c.service_code and s.active
       where c.workspace_id = p_workspace and c.id = nullif(p_payload->>'contract_id', '')::uuid and c.status = 'active' and c.external_contract_id is not null;
      if found then
        begin
          if ln.pricing = clinic_prices.resolve(ln.pricing_service_id, ln.price, d, ln.external_contract_id) then return; end if;
        exception when raise_exception then null;   -- the list refuses it now: the full sync below records why
        end;
      end if;
    end if;
    perform clinic_reception.sync_catalog(p_workspace);
    insert into clinic_reception.catalog_read_syncs(workspace_id, day, epoch, synced_at) values (p_workspace, d, cur, clock_timestamp())
      on conflict (workspace_id) do update set day = excluded.day, epoch = excluded.epoch, synced_at = excluded.synced_at;
  end if;
end $$;
revoke all on function clinic_reception.sync_catalog_for_command(uuid, text, jsonb) from public, anon, authenticated;

-- 3. the command calls it (found by its line, exactly one function)
do $do$
declare f regprocedure; n int; d text; a constant text := $a$if p_action in ('book','order_add','package_sell','quote') then perform clinic_reception.sync_catalog(p_workspace);end if;$a$;
begin
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_reception', 'public', 'ro_inner') and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'سطر المزامنة في الأمر لقيته في % دالة', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'سطر المزامنة متكرر في %', f; end if;
  insert into clinic_reception.one_service_saved_defs(name, def) values (f::text, d);
  execute replace(d, a, $b$if p_action in ('book','order_add','package_sell','quote') then perform clinic_reception.sync_catalog_for_command(p_workspace,p_action,p_payload);end if;$b$);
  update clinic_reception.one_service_saved_defs s set new_md5 = (select md5(prosrc) from pg_proc where oid = s.name::regprocedure);
end $do$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
