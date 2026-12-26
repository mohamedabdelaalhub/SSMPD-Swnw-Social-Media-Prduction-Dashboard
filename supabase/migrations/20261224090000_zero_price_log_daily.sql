-- «price came out 0» log (clinic_reception.price_zero_events, 20261220090000): the same 5 items were logged on every «تنفيذ» / «تحصيل» — 626 rows since
-- 20 December, 285 in the last 24 hours. Now the same fact (item, source, kept price, attempted price) is logged once per Cairo day; a different price on
-- the same day, another item, or the next day is logged as before. Only the log changes: the price rule and its triggers are not touched. Old rows stay.
-- Rollback: supabase/rollbacks/20261224090000_zero_price_log_daily.rollback.sql — live dry-run: tests/zero-price-log-daily-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('clinic_reception.price_zero_event_once()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.price_zero_events') is null then raise exception 'سجل الأسعار الصفرية مش موجود'; end if;
end $$;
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
commit;
