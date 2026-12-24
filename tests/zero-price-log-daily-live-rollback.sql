-- LIVE dry-run of 20261224090000_zero_price_log_daily (ends in ROLLBACK): a repeated sync_stock adds no log row, prices stay the same. Counts only.
-- It locks the stock items for about a second: run it when reception is quiet.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table zl_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table zl_ctx on commit drop as select w.id ws, (select a.id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.id limit 1) me from clinic_reception.workspaces w where w.mode = 'live';
select set_config('request.jwt.claims', jsonb_build_object('sub', a.user_id, 'role', 'authenticated')::text, true) is not null, set_config('request.jwt.claim.sub', a.user_id::text, true) is not null, set_config('test.admin', a.id::text, true) is not null from zl_ctx c join public.admins a on a.id = c.me;
create temp table zl_runs(step text, logs int, prices text) on commit drop;
create function pg_temp.zl_run(p_step text) returns void language plpgsql as $f$ declare b int; begin
  select count(*) into b from clinic_reception.price_zero_events; perform clinic_reception.sync_stock((select ws from zl_ctx));
  insert into zl_runs values (p_step, (select count(*) from clinic_reception.price_zero_events) - b, (select md5(string_agg(t::text, '|' order by t::text)) from (select i.id, i.sale_price, i.highest_cost, v.current_sale_price from clinic_reception.items i left join public.inventory_items v on v.id = i.inventory_item_id) t)); end $f$;
select pg_temp.zl_run('before');
-- migration body, verbatim: supabase/migrations/20261224090000_zero_price_log_daily.sql
-- >>> body >>>
create function clinic_reception.price_zero_event_once() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare day0 timestamptz := (coalesce(new.at, now()) at time zone 'Africa/Cairo')::date::timestamp at time zone 'Africa/Cairo';
begin
  if exists (select 1 from clinic_reception.price_zero_events e
              where e.inventory_item_id is not distinct from new.inventory_item_id and e.at >= day0 and e.at < day0 + interval '1 day'
                and e.source = new.source and e.reception_item_id is not distinct from new.reception_item_id
                and e.kept_price = new.kept_price and e.attempted_price is not distinct from new.attempted_price) then return null; end if;
  return new;
end $$;
revoke all on function clinic_reception.price_zero_event_once() from public, anon, authenticated;
create trigger price_zero_event_once before insert on clinic_reception.price_zero_events for each row execute function clinic_reception.price_zero_event_once();
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.zl_run('after'); select pg_temp.zl_run('after again');
insert into zl_out select 1, 'one sync logged the items before; after, the same items the same day add nothing', max(logs) filter (where step = 'before') > 0 and max(logs) filter (where step <> 'before') = 0, 'log rows per sync: ' || string_agg(step || ' ' || logs, ' · ') from zl_runs;
insert into zl_out select 2, 'the prices are the same', count(distinct prices) = 1, null from zl_runs;
-- a different price is a new fact: still logged, once
with x as (select inventory_item_id, reception_item_id, source, kept_price from clinic_reception.price_zero_events order by id desc limit 1), i as (
  insert into clinic_reception.price_zero_events(source, inventory_item_id, reception_item_id, kept_price, attempted_price) select source, inventory_item_id, reception_item_id, kept_price + 1, 0 from x returning 1)
insert into zl_out select 3, 'another kept price is still logged', count(*) = 1, null from i;
-- >>> rollback >>>
drop trigger price_zero_event_once on clinic_reception.price_zero_events;
drop function clinic_reception.price_zero_event_once();
-- <<< rollback <<<
select pg_temp.zl_run('rolled back');
insert into zl_out select 4, 'the rollback logs every attempt again', (select logs from zl_runs where step = 'rolled back') = (select logs from zl_runs where step = 'before'), null;
insert into zl_out values (5, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s');
select n, chk, ok, detail from zl_out order by n;
rollback;
