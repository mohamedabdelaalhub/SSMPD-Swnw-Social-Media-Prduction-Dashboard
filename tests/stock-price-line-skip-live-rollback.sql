-- LIVE dry-run of 20261224080000_stock_price_line_skip (ends in ROLLBACK): the new line leaves the same costs, prices and price logs as the old one, and how many rows each writes.
-- Counts only. It locks the stock items for a second or two: run it when reception is quiet.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table pl_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table pl_ctx on commit drop as select w.id ws, (select a.id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.id limit 1) me from clinic_reception.workspaces w where w.mode = 'live';
select set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true) is not null, set_config('request.jwt.claim.sub', a.user_id::text, true) is not null, set_config('test.admin', a.id::text, true) is not null from pl_ctx c join public.admins a on a.id = c.me;
create temp table pl_old on commit drop as select md5(pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure)) d, (select string_agg(x::text, ' ' order by x::text) from pg_proc p, unnest(p.proacl) x where p.oid = 'clinic_reception.sync_stock(uuid)'::regprocedure) a;
create function pg_temp.pl_state() returns jsonb language sql volatile as $f$ select jsonb_build_object(
  'items', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from clinic_reception.items t), 'store items', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select id, current_sale_price, markup_percent from public.inventory_items) t),
  'balances', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select item_id, location_id, lot_id, sum(quantity) from clinic_reception.movements group by 1, 2, 3) t),
  'zero log', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select source, inventory_item_id, reception_item_id, kept_price, attempted_price, actor_id, count(*) from clinic_reception.price_zero_events group by 1, 2, 3, 4, 5, 6) t),
  'ceiling log', (select md5(coalesce(string_agg(t::text, '|' order by t::text), '')) from (select source, inventory_item_id, reception_item_id, from_price, to_price, ceiling, count(*) from clinic_reception.price_round_events group by 1, 2, 3, 4, 5, 6) t)) $f$;
create temp table pl_runs(step text, j jsonb, wrote int, ms numeric, marks bigint) on commit drop;
-- one call of sync_stock: the state after it, the item rows it wrote, its time; undone when asked
create function pg_temp.pl_run(p_step text, p_undo boolean) returns void language plpgsql as $f$ declare j jsonb; k int; m numeric; t0 timestamptz; w uuid := (select ws from pl_ctx); e bigint; begin
  begin
    create temp table pl_c on commit drop as select id, ctid c from clinic_reception.items;
    e := (select last_value from clinic_reception.catalog_input_epoch);
    t0 := clock_timestamp(); perform clinic_reception.sync_stock(w); m := extract(epoch from clock_timestamp() - t0) * 1000;
    -- the catalogue mark is counted at commit: make it count now, then put it back
    set constraints clinic_reception.catalog_input_changed, public.catalog_input_changed immediate; e := (select last_value from clinic_reception.catalog_input_epoch) - e;
    set constraints clinic_reception.catalog_input_changed, public.catalog_input_changed deferred;
    select count(*) into k from clinic_reception.items i join pl_c p on p.id = i.id where p.c <> i.ctid; j := pg_temp.pl_state(); drop table pl_c;
    if p_undo then raise exception 'undo' using errcode = 'ZZ001'; end if;
  exception when sqlstate 'ZZ001' then null; end;
  insert into pl_runs values (p_step, j, k, m, e); end $f$;
-- A: as the data is now. B: from a disturbed start: 5 costs and 8 prices put wrong inside this transaction
select pg_temp.pl_run('settle', false); select pg_temp.pl_run('old A', true);
create function pg_temp.pl_disturb() returns void language sql as $f$
  update clinic_reception.items set highest_cost = 0 where id in (select x.id from clinic_reception.items x join pl_ctx c on c.ws = x.workspace_id where x.inventory_item_id is not null and x.highest_cost > 0 order by x.id limit 5);
  update clinic_reception.items set sale_price = sale_price + 3 where id in (select x.id from clinic_reception.items x join pl_ctx c on c.ws = x.workspace_id where x.inventory_item_id is not null order by x.id desc limit 8) $f$;
create function pg_temp.pl_b(p_step text) returns void language plpgsql as $f$ declare r record; j jsonb; k int; m numeric; s jsonb; begin
  begin perform pg_temp.pl_disturb(); s := pg_temp.pl_state(); perform pg_temp.pl_run('x', false); select * into r from pl_runs where step = 'x'; j := r.j; k := r.wrote; m := r.ms; raise exception 'undo' using errcode = 'ZZ001'; exception when sqlstate 'ZZ001' then null; end;
  insert into pl_runs values (p_step, j, k, m, r.marks), (p_step || ' start', s, null, null, null); end $f$;
select pg_temp.pl_b('old B');
-- migration body, verbatim: supabase/migrations/20261224080000_stock_price_line_skip.sql
-- >>> body >>>
create table clinic_reception.price_line_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.price_line_saved_defs enable row level security;
revoke all on clinic_reception.price_line_saved_defs from public, anon, authenticated;
do $do$
declare d text := pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure); n int; other text;
  a text := $a$where rx.workspace_id=p_workspace and rx.inventory_item_id is not null;$a$;
  b text := $b$where rx.workspace_id=p_workspace and rx.inventory_item_id is not null
  -- only the items whose row would really change (20261224080000): the row the price triggers would leave (fixed price, then whole pound, then ceiling)
  -- is compared with the stored one. A billable item whose price comes out as 0 is still written, because its trigger keeps the old price and logs it
  and not exists (select 1 from public.inventory_items i
    cross join lateral (select greatest(rx.highest_cost,coalesce((select max(l2.unit_cost) from public.inventory_lots l2 where l2.item_id=rx.inventory_item_id),0)) cost) c
    cross join lateral (select (case when i.pricing_kind='fixed' and i.fixed_sale_price is not null then i.fixed_sale_price else round(c.cost*(1+rx.markup/100),2) end)::numeric(14,2) price) t
    where i.id=rx.inventory_item_id and c.cost::numeric(14,4)=rx.highest_cost
      and case when t.price>0 then rx.sale_price=ceil(t.price) and (t.price=ceil(t.price) or i.max_sale_price is null or ceil(t.price)<=i.max_sale_price)
               else not coalesce(rx.patient_billable,false) and rx.sale_price=t.price end);$b$;
begin
  -- the skip is right only for the triggers it was written from; and the catalogue mark must still listen to the link columns only, never to the price
  if exists (select 1 from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and t.tgname = 'catalog_input_changed'
              and (cardinality(t.tgattr::int2[]) = 0 or exists (select 1 from unnest(t.tgattr::int2[]) k join pg_attribute x on x.attrelid = t.tgrelid and x.attnum = k and x.attname in ('sale_price', 'highest_cost')))) then
    raise exception 'علامة تغيير الكتالوج بقت بتسمع للأسعار — راجع'; end if;
  select string_agg(t.tgname, ', ') into other from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and not t.tgisinternal and t.tgenabled <> 'D' and (t.tgtype & 16) <> 0
    and t.tgname not in ('zz_reception_fixed_price', 'zzzz_reception_price_keep', 'zzzzz_reception_price_round', 'reception_item_price_bridge', 'items_billable_from_inventory', '_ro_wall', 'catalog_input_changed');
  if other is not null then raise exception 'على جدول الأصناف trigger مش محسوب هنا: %', other; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'سطر الأسعار في sync_stock لقيته % مرة — راجع', n; end if;
  insert into clinic_reception.price_line_saved_defs(name, def) values ('clinic_reception.sync_stock(uuid)', d);
  execute replace(d, a, b);
  update clinic_reception.price_line_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = s.name::regprocedure);
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.pl_run('new A', true); select pg_temp.pl_b('new B');
insert into pl_out select 1, 'as the data is now: the same costs, prices, balances and logs', o.j = n.j and n.wrote < o.wrote, 'item rows written ' || o.wrote || ' -> ' || n.wrote || ' · ' || round(o.ms) || ' -> ' || round(n.ms) || ' ms' || coalesce(' · DIFFERENT: ' || (select string_agg(k, ', ') from jsonb_object_keys(o.j) k where o.j->k is distinct from n.j->k), '') from pl_runs o, pl_runs n where o.step = 'old A' and n.step = 'new A';
insert into pl_out select 2, 'from wrong costs and prices: both put them right the same way', o.j = n.j and o.j->>'items' <> s.j->>'items' and so.j = s.j, 'item rows written ' || o.wrote || ' -> ' || n.wrote || coalesce(' · DIFFERENT: ' || (select string_agg(k, ', ') from jsonb_object_keys(o.j) k where o.j->k is distinct from n.j->k), '') from pl_runs o, pl_runs n, pl_runs s, pl_runs so where o.step = 'old B' and n.step = 'new B' and s.step = 'new B start' and so.step = 'old B start';
insert into pl_out select 3, 'the same rights', o.a is not distinct from (select string_agg(x::text, ' ' order by x::text) from pg_proc p, unnest(p.proacl) x where p.oid = 'clinic_reception.sync_stock(uuid)'::regprocedure), null from pl_old o;
insert into pl_out select 8, 'INFO does one sync_stock call mark the catalogue as changed? (somebody else saving a price at that moment would count too)', true, 'nothing changed: old ' || max(marks) filter (where step = 'old A') || ', new ' || max(marks) filter (where step = 'new A') || ' · wrong prices put right: old ' || max(marks) filter (where step = 'old B') || ', new ' || max(marks) filter (where step = 'new B')
  || ' · the mark on this table listens to: ' || (select coalesce(string_agg(x.attname, ', ' order by x.attnum), 'every column') from pg_trigger t cross join lateral unnest(t.tgattr::int2[]) k join pg_attribute x on x.attrelid = t.tgrelid and x.attnum = k where t.tgrelid = 'clinic_reception.items'::regclass and t.tgname = 'catalog_input_changed') from pl_runs;
insert into pl_out select 5, 'INFO still written on every call, to keep their logs', true, count(*) filter (where i.patient_billable and i.highest_cost * (1 + i.markup / 100) < 0.005 and not (coalesce(v.pricing_kind = 'fixed', false) and coalesce(v.fixed_sale_price, 0) > 0)) || ' billable items whose price comes out 0 · log rows today: zero ' || (select count(*) from clinic_reception.price_zero_events) || ', ceiling ' || (select count(*) from clinic_reception.price_round_events)
  from clinic_reception.items i join pl_ctx c on c.ws = i.workspace_id join public.inventory_items v on v.id = i.inventory_item_id;
insert into pl_out select 6, 'INFO triggers on the reception items', true, string_agg(t.tgname, ', ' order by t.tgname) from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and not t.tgisinternal;
-- >>> rollback >>>
do $$ declare r record; begin
  select * into r from clinic_reception.price_line_saved_defs;
  if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception 'sync_stock اتغيّرت بعد الملف ده — ارجع في الأحدث الأول'; end if;
  execute r.def;
end $$;
drop table clinic_reception.price_line_saved_defs;
-- <<< rollback <<<
insert into pl_out select 4, 'the rollback puts it back byte for byte', o.d = md5(pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure)), null from pl_old o;
insert into pl_out values (7, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s');
select n, chk, ok, detail from pl_out order by n;
rollback;
