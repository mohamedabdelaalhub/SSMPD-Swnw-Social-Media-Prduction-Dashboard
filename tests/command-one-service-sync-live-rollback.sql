-- LIVE dry-run of 20261223270000 (ends in ROLLBACK; nothing stays). The body is the migration's, byte for byte.
-- It locks no live row and writes no live row: both sync texts — the one before this file and the new one — run on TEMPORARY COPIES of the
-- reception catalogue, for today and for 2027-01-16. Every priced service and package is synced ALONE by the new text and compared with one full
-- sync by the old text; then the contract price of every active contract line. Counts and prices only, no names.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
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
create temp table chk_out(n int, chk text, ok boolean, detail text) on commit drop;
create function pg_temp.px(a uuid, b numeric, c date, k uuid) returns jsonb language plpgsql stable as $f$
begin return clinic_prices.resolve(a, b, c, k); exception when raise_exception then return jsonb_build_object('refused', sqlerrm); end $f$;
create temp table res(d date, who text, kind text, k text, v jsonb) on commit drop;
do $do$
declare started timestamptz := clock_timestamp(); t text; tabs constant text[] := array['services', 'package_templates', 'template_lines', 'entity_contracts', 'entities', 'catalog_issues'];
  old_def text := (select def from clinic_reception.one_service_saved_defs where name like '%sync_catalog_before_supervisor%');
  new_def text := pg_get_functiondef('clinic_reception.sync_catalog_scoped(uuid,uuid[],uuid[])'::regprocedure);
  ws uuid := (select id from clinic_reception.workspaces where mode = 'live'); dd date; who text; r record; t0 timestamptz; ms jsonb := '{}'; n int; one numeric[] := '{}';
begin
  foreach t in array tabs loop
    execute format('create temp table %I (like clinic_reception.%I including defaults including indexes including generated) on commit drop', t, t);
    old_def := regexp_replace(old_def, 'clinic_reception\.' || t || '\M', 'pg_temp.' || t, 'g'); new_def := regexp_replace(new_def, 'clinic_reception\.' || t || '\M', 'pg_temp.' || t, 'g');
  end loop;
  -- the copies need no workspace lock and no mirror; the day comes from a setting
  old_def := replace(replace(replace(old_def, 'perform 1 from clinic_reception.workspaces where id=p_workspace for update;', 'null;'), 'perform clinic_reception.sync_native_links(p_workspace);', 'null;'), 'clinic_reception.today()', 'current_setting(''t.day'')::date');
  new_def := replace(replace(replace(new_def, 'perform 1 from clinic_reception.workspaces where id=p_workspace for update;', 'null;'), 'perform clinic_reception.sync_native_links(p_workspace);', 'null;'), 'clinic_reception.today()', 'current_setting(''t.day'')::date');
  if old_def ~* 'for update' or new_def ~* 'for update' or old_def ~ 'sync_native_links' or new_def ~ 'sync_native_links' then raise exception 'النسخة التجريبية لسه بتقفل — وقف'; end if;
  execute replace(old_def, 'clinic_reception.sync_catalog_before_supervisor(', 'pg_temp.run_old('); execute replace(new_def, 'clinic_reception.sync_catalog_scoped(', 'pg_temp.run_new(');
  foreach dd in array array[clinic_reception.today(), date '2027-01-16'] loop
    perform set_config('t.day', dd::text, true);
    foreach who in array array['old_full', 'new_full', 'new_one'] loop
      foreach t in array tabs loop
        execute format('truncate pg_temp.%I', t);
        select string_agg(quote_ident(a.attname), ',' order by a.attnum) into r from pg_attribute a where a.attrelid = ('clinic_reception.' || t)::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '';
        execute format('insert into pg_temp.%I(%s) overriding system value select %s from clinic_reception.%I', t, r.string_agg, r.string_agg, t) || case when t = 'template_lines' then '' else ' where workspace_id = $1' end using ws;
      end loop;
      analyze services; analyze entity_contracts; analyze package_templates; analyze template_lines;
      t0 := clock_timestamp();
      if who = 'old_full' then execute 'select pg_temp.run_old($1)' using ws;
      elsif who = 'new_full' then execute 'select pg_temp.run_new($1, null, null)' using ws;
      else
        for r in select id from public.pricing_services union select pricing_service_id from clinic_reception.services where workspace_id = ws and pricing_service_id is not null loop
          t0 := clock_timestamp(); execute 'select pg_temp.run_new($1, $2, ''{}'')' using ws, array[r.id]; one := one || (extract(epoch from clock_timestamp() - t0) * 1000)::numeric;
        end loop;
        for r in select p.id, (select coalesce(array_agg(distinct (l->>'service_id')::uuid), '{}') from jsonb_array_elements(coalesce(p.services_included, '[]')) l where nullif(l->>'service_id', '') is not null) sv
                   from public.pricing_packages p loop execute 'select pg_temp.run_new($1, $2, array[$3])' using ws, r.sv, r.id; end loop;
      end if;
      if who <> 'new_one' then ms := ms || jsonb_build_object(who || ' ' || dd, round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric)); end if;
      -- what a booking charges: the active row of each priced service (its id is new in every run, so it is left out)
      insert into res select dd, who, 'service', s.pricing_service_id::text, to_jsonb(s) - 'id' - 'created_at' from pg_temp.services s where s.active and s.pricing_service_id is not null;
      insert into res select dd, who, 'package', p.pricing_package_id::text, (to_jsonb(p) - 'id' - 'created_at' - 'source_fingerprint') || jsonb_build_object('lines',
          (select jsonb_agg(jsonb_build_array(l.visit_no, s.code, l.quantity, l.standalone_price) order by l.visit_no, s.code, l.quantity) from pg_temp.template_lines l join pg_temp.services s on s.id = l.service_id where l.template_id = p.id))
        from pg_temp.package_templates p where p.active and p.pricing_package_id is not null;
      insert into res select dd, who, 'issue', i.kind || ' ' || i.source_id, to_jsonb(i.detail) from pg_temp.catalog_issues i where i.kind <> 'contracts';
      if who <> 'new_one' then
        insert into res select dd, who, 'contract', c.external_contract_id || ' ' || c.service_code || ' ' || row_number() over (partition by c.external_contract_id, c.service_code order by c.price, c.reference), jsonb_build_array(c.price, c.coverage, c.valid_from, c.valid_to, c.source_terms)
          from pg_temp.entity_contracts c where c.status = 'active' and c.external_contract_id is not null;
      end if;
      -- the price of every (contract, covered service) from this run's own cash price
      if who <> 'new_full' then
      insert into res select dd, who, 'contract price', c.id || ' ' || s.pricing_service_id, pg_temp.px(s.pricing_service_id, s.price, dd, c.id)
        from public.contracting_entity_contracts c join pg_temp.services s on s.active and s.pricing_service_id = any(c.booking_service_ids) where c.status = 'active' and dd between c.start_date and coalesce(c.end_date, '9999-12-31');
      end if;
      -- the quote's shortcut: is every line the full sync wrote recognised as today's live contract price?
      if who = 'new_full' then
        select count(*) filter (where c.source_terms->'pricing' = pg_temp.px(s.pricing_service_id, s.price, dd, c.external_contract_id)) || ' of ' || count(*) into t
          from pg_temp.entity_contracts c join pg_temp.services s on s.code = c.service_code and s.active where c.status = 'active' and c.external_contract_id is not null and c.source_fingerprint is not null;
        insert into chk_out values (20, 'contract lines the quote accepts without a full sync, ' || dd, split_part(t, ' of ', 1) = split_part(t, ' of ', 2), t);
      end if;
    end loop;
  end loop;
  insert into chk_out select 1, 'same function text for the full sync and for one service; the old text is saved', count(*) = 2, count(*)::text from clinic_reception.one_service_saved_defs where new_md5 is not null;
  insert into chk_out
    select 10, x.kind || ' ' || x.d || ': ' || x.w || ' = the full sync before', count(*) filter (where a.v is distinct from b.v) = 0, count(b.v) || ' before, ' || count(a.v) || ' after, ' || count(*) filter (where a.v is distinct from b.v) || ' different'
      from (select distinct r1.d, r1.kind, r1.k, w.w from res r1 cross join (values ('new_full'), ('new_one')) w(w) where not (r1.kind = 'contract' and w.w = 'new_one') and not (r1.kind = 'contract price' and w.w = 'new_full')) x
      left join res a on a.d = x.d and a.kind = x.kind and a.k = x.k and a.who = x.w left join res b on b.d = x.d and b.kind = x.kind and b.k = x.k and b.who = 'old_full'
     group by x.kind, x.d, x.w;
  insert into chk_out select 30, 'time', true, 'full ms ' || ms::text || ' · one service ms: median ' || round(percentile_cont(0.5) within group (order by u)::numeric, 1) || ', slowest ' || round(max(u), 1) || ' · whole run ' || round(extract(epoch from clock_timestamp() - started)::numeric, 1) || ' s' from unnest(one) u;
end $do$;
select n, chk, ok, detail from chk_out order by n, chk;
rollback;
