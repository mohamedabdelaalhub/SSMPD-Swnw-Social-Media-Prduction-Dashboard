-- LIVE measurement + dry-run of 20261224050000_stock_sync_differences (ends in ROLLBACK): how long sync_stock takes alone, where the time goes, and that the new body
-- leaves exactly the same stock and prices as the old one. Quantities and counts only.
-- sync_stock locks the stock items, so finishing a visit or a stock entry waits while this runs (seconds): run it when reception is quiet.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table ss_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table ss_ctx on commit drop as select w.id ws, (select a.id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.id limit 1) me from clinic_reception.workspaces w where w.mode = 'live';
select set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true) is not null, set_config('request.jwt.claim.sub', a.user_id::text, true) is not null, set_config('test.admin', a.id::text, true) is not null from ss_ctx c join public.admins a on a.id = c.me;
create temp table ss_old on commit drop as select md5(pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure)) d, (select string_agg(x::text, ' ' order by x::text) from pg_proc p, unnest(p.proacl) x where p.oid = 'clinic_reception.sync_stock(uuid)'::regprocedure) a;
create temp table ss_ms(step text, ms numeric) on commit drop;
create function pg_temp.ss_time(p_step text) returns void language plpgsql as $f$ declare t0 timestamptz := clock_timestamp(); begin perform clinic_reception.sync_stock((select ws from ss_ctx)); insert into ss_ms values (p_step, extract(epoch from clock_timestamp() - t0) * 1000); end $f$;
-- 1. alone, as it is today: the first call may have real differences to write, the next two have none
select pg_temp.ss_time('old, first'); select pg_temp.ss_time('old'); select pg_temp.ss_time('old');
-- the lock and the price line alone (the rest of the call is the two loops)
do $do$ declare t0 timestamptz; w uuid := (select ws from ss_ctx); a numeric; b numeric; n int; begin
  t0 := clock_timestamp(); perform i.id from public.inventory_items i join clinic_reception.items rx on rx.inventory_item_id=i.id where rx.workspace_id=w order by i.id for update of i; a := extract(epoch from clock_timestamp() - t0) * 1000;
  t0 := clock_timestamp();
  update clinic_reception.items rx set highest_cost=greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0)),sale_price=round(greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0))*(1+rx.markup/100),2) where rx.workspace_id=w and rx.inventory_item_id is not null;
  get diagnostics n = row_count; b := extract(epoch from clock_timestamp() - t0) * 1000;
  insert into ss_out values (5, 'INFO parts of one call', true, 'lock ' || round(a) || ' ms · price line ' || round(b) || ' ms over ' || n || ' items (every item is rewritten on every call) · the loops are the rest');
end $do$;
insert into ss_out select 6, 'INFO sizes', true, (select count(*) from clinic_reception.items i where i.workspace_id = c.ws and i.inventory_item_id is not null) || ' items, ' || (select count(*) from public.inventory_lots) || ' lots, ' || (select count(*) from clinic_reception.locations l where l.workspace_id = c.ws and l.inventory_location_id is not null) || ' stores, ' || (select count(*) from clinic_reception.movements m where m.workspace_id = c.ws) || ' reception movements' from ss_ctx c;
-- 2. the same result from the same disturbed start: 6 lot balances and 3 costs are put wrong (inside this transaction), each body has to put them right
create function pg_temp.ss_state() returns jsonb language sql volatile as $f$ select jsonb_build_object(
  'balances', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select item_id, location_id, lot_id, sum(quantity) from clinic_reception.movements group by 1, 2, 3) t),
  'rows', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) || ' ' || count(*) from (select item_id, location_id, lot_id, kind, quantity, unit_cost, source_id, actor_id from clinic_reception.movements where created_at = now()) t),
  'lots', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select id, item_id, number, expiry_date, unit_cost, inventory_lot_id, received_at, inventory_unlotted from clinic_reception.lots) t),
  'prices', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select id, highest_cost, sale_price from clinic_reception.items) t),
  'store prices', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select id, current_sale_price, markup_percent from public.inventory_items) t),
  'store movements', (select count(*) || ' ' || coalesce(sum(quantity_delta), 0) from public.inventory_movements)) $f$;
insert into clinic_reception.movements(workspace_id, item_id, location_id, lot_id, kind, quantity, unit_cost, source_id, actor_id)
  select c.ws, t.item_id, t.location_id, t.lot_id, 'count', 7, 0, null, c.me from ss_ctx c, lateral (select * from (select m.item_id, m.location_id, m.lot_id, row_number() over (partition by l.inventory_unlotted order by m.lot_id, m.location_id) rn
    from (select distinct item_id, location_id, lot_id from clinic_reception.movements where workspace_id = c.ws) m join clinic_reception.lots l on l.id = m.lot_id and (l.inventory_unlotted or l.inventory_lot_id is not null)
    join clinic_reception.items i on i.id = m.item_id and i.inventory_item_id is not null join clinic_reception.locations o on o.id = m.location_id and o.inventory_location_id is not null) q where rn <= 3) t;
update clinic_reception.items i set highest_cost = 0 where i.id in (select x.id from clinic_reception.items x join ss_ctx c on c.ws = x.workspace_id where x.inventory_item_id is not null and x.highest_cost > 0 order by x.id limit 3);
create temp table ss_state on commit drop as select 'start' step, pg_temp.ss_state() j;
-- the old body, then back to the disturbed start
do $do$ declare j jsonb; begin
  begin perform clinic_reception.sync_stock((select ws from ss_ctx)); j := pg_temp.ss_state(); raise exception 'undo' using errcode = 'ZZ001'; exception when sqlstate 'ZZ001' then null; end;
  insert into ss_state values ('old', j), ('undone', pg_temp.ss_state());
end $do$;
-- migration body, verbatim: supabase/migrations/20261224050000_stock_sync_differences.sql
-- >>> body >>>
create table clinic_reception.stock_sync_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.stock_sync_saved_defs enable row level security;
revoke all on clinic_reception.stock_sync_saved_defs from public, anon, authenticated;
do $do$
declare d text := pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure); n int; r record;
begin
  insert into clinic_reception.stock_sync_saved_defs(name, def) values ('clinic_reception.sync_stock(uuid)', d);
  for r in select * from (values ($a$ for x in select rx.id item_id,loc.id location_id,l.id inventory_lot_id,l.lot_number,l.expiry_date,l.unit_cost,l.received_at,coalesce(sum(m.quantity_delta),0) quantity from clinic_reception.items rx join public.inventory_lots l on l.item_id=rx.inventory_item_id cross join clinic_reception.locations loc left join public.inventory_movements m on m.lot_id=l.id and m.location_id=loc.inventory_location_id where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null group by rx.id,loc.id,l.id loop$a$, $b$ -- only the lots that differ (or are not here yet): the balances of both sides are read once, not once per lot and store (20261224050000)
 for x in select q.* from (select rx.id item_id,loc.id location_id,l.id inventory_lot_id,l.lot_number,l.expiry_date,l.unit_cost,l.received_at,coalesce(sum(m.quantity_delta),0) quantity from clinic_reception.items rx join public.inventory_lots l on l.item_id=rx.inventory_item_id cross join clinic_reception.locations loc left join public.inventory_movements m on m.lot_id=l.id and m.location_id=loc.inventory_location_id where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null group by rx.id,loc.id,l.id) q
           left join clinic_reception.lots rl on rl.workspace_id=p_workspace and rl.inventory_lot_id=q.inventory_lot_id
           left join (select h0.lot_id,h0.location_id,sum(h0.quantity) quantity from clinic_reception.movements h0 where h0.workspace_id=p_workspace group by h0.lot_id,h0.location_id) h on h.lot_id=rl.id and h.location_id=q.location_id
          where rl.id is null or coalesce(h.quantity,0)<>q.quantity loop$b$),
    ($a$ for x in select rx.id item_id,loc.id location_id,coalesce(sum(m.quantity_delta),0) quantity,
            coalesce((select round(sum(m2.quantity_delta*m2.unit_cost)/nullif(sum(m2.quantity_delta),0),4) from public.inventory_movements m2
                       where m2.item_id=rx.inventory_item_id and m2.lot_id is null and m2.quantity_delta>0),0) unit_cost
           from clinic_reception.items rx cross join clinic_reception.locations loc
           join public.inventory_movements m on m.item_id=rx.inventory_item_id and m.lot_id is null and m.location_id=loc.inventory_location_id
          where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null
          group by rx.id,rx.inventory_item_id,loc.id loop$a$, $b$ for x in select q.item_id,q.location_id,q.quantity,
            coalesce((select round(sum(m2.quantity_delta*m2.unit_cost)/nullif(sum(m2.quantity_delta),0),4) from public.inventory_movements m2
                       where m2.item_id=q.inventory_item_id and m2.lot_id is null and m2.quantity_delta>0),0) unit_cost
           from (select rx.id item_id,rx.inventory_item_id,loc.id location_id,coalesce(sum(m.quantity_delta),0) quantity
                   from clinic_reception.items rx cross join clinic_reception.locations loc
                   join public.inventory_movements m on m.item_id=rx.inventory_item_id and m.lot_id is null and m.location_id=loc.inventory_location_id
                  where rx.workspace_id=p_workspace and loc.workspace_id=p_workspace and loc.inventory_location_id is not null
                  group by rx.id,rx.inventory_item_id,loc.id) q
           left join clinic_reception.lots rl on rl.id=md5(p_workspace::text||':'||q.item_id::text||':unlotted')::uuid
           left join (select h0.lot_id,h0.location_id,sum(h0.quantity) quantity from clinic_reception.movements h0 where h0.workspace_id=p_workspace group by h0.lot_id,h0.location_id) h on h.lot_id=rl.id and h.location_id=q.location_id
          where rl.id is null or coalesce(h.quantity,0)<>q.quantity loop$b$)) v(a, b) loop
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل في sync_stock لقيتها % مرة — راجع', n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
  update clinic_reception.stock_sync_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = s.name::regprocedure);
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.ss_time('new, first'); insert into ss_state values ('new', pg_temp.ss_state()); select pg_temp.ss_time('new'); select pg_temp.ss_time('new'); insert into ss_state values ('new again', pg_temp.ss_state());
insert into ss_out select 1, 'the new body leaves exactly what the old one leaves', o.j = n.j and u.j = s.j and o.j->>'balances' <> s.j->>'balances', 'stock rows written (md5, count): ' || (n.j->>'rows') || coalesce(' · DIFFERENT: ' || (select string_agg(k, ', ') from jsonb_object_keys(o.j) k where o.j->k is distinct from n.j->k), '') from ss_state o, ss_state n, ss_state s, ss_state u where o.step = 'old' and n.step = 'new' and s.step = 'start' and u.step = 'undone';
insert into ss_out select 2, 'a second and third call write nothing', a.j = n.j, null from ss_state a, ss_state n where a.step = 'new again' and n.step = 'new';
insert into ss_out select 3, 'the same rights', o.a is not distinct from (select string_agg(x::text, ' ' order by x::text) from pg_proc p, unnest(p.proacl) x where p.oid = 'clinic_reception.sync_stock(uuid)'::regprocedure), null from ss_old o;
insert into ss_out select 0, 'INFO sync_stock alone', true, string_agg(step || ' ' || round(ms) || ' ms', ' · ' order by ord) from (select step, ms, row_number() over () ord from ss_ms) t;
-- >>> rollback >>>
do $$ declare r record; begin
  select * into r from clinic_reception.stock_sync_saved_defs;
  if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception 'sync_stock اتغيّرت بعد الملف ده — ارجع في الأحدث الأول'; end if;
  execute r.def;
end $$;
drop table clinic_reception.stock_sync_saved_defs;
-- <<< rollback <<<
insert into ss_out select 4, 'the rollback puts it back byte for byte', o.d = md5(pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure)), null from ss_old o;
insert into ss_out values (7, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s');
select n, chk, ok, detail from ss_out order by n;
rollback;
