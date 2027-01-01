-- «تعديل سعر سريع»: use the center price list in force TODAY (Cairo), not «the only active one».
-- Why: clinic_prices.quick_center_list() (20261216100000) counts every ACTIVE center list whatever its dates and refuses when it finds
-- more than one. A center list approved ahead of its start date (the normal way to hand over between two lists without a gap) is also
-- active, so from that approval on every quick price edit would be refused, and it would stay refused after the old list ends (an
-- expired list keeps status 'active').
-- Change: one condition, today between valid_from and valid_to. Still exactly one list, else refused. Reception already picks by date
-- (clinic_prices.resolve). An edit still changes only the list in force today: a list approved for later is NOT changed by it.
-- No data change; grants kept. Rollback: supabase/rollbacks/20261223020000_price_quick_list_by_date.rollback.sql
-- Live dry-run: tests/price-quick-list-by-date-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare m text; begin
  if to_regprocedure('clinic_prices.quick_center_list()') is null then raise exception '«تعديل سعر سريع» (20261216100000) لازم يتطبق الأول'; end if;
  select md5(prosrc) into m from pg_proc where oid = 'clinic_prices.quick_center_list()'::regprocedure;
  if m = 'e4b58940a6d9bbc6562ddcf1c91b766b' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if m <> '75335cd46846ae26c863a36c30a2ad67' then raise exception 'quick_center_list اتغيّرت عن النسخة المتوقعة (md5 %)', m; end if;
end $$;

create or replace function clinic_prices.quick_center_list() returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare n int; l uuid;
begin
  select count(*), min(id::text)::uuid into n, l from clinic_prices.lists
   where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null
     and (now() at time zone 'Africa/Cairo')::date between valid_from and valid_to;
  if n <> 1 then raise exception 'لازم قائمة أسعار مركز نشطة وسارية النهارده واحدة بالظبط (لقيت %)', n; end if;
  return l;
end $$;
revoke all on function clinic_prices.quick_center_list() from public, anon, authenticated;
-- <<< body <<<
commit;
