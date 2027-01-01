-- Rollback of 20261223020000_price_quick_list_by_date: the exact 20261216100000 body.
begin;
set local lock_timeout = '5s';
create or replace function clinic_prices.quick_center_list() returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare n int; l uuid;
begin
  select count(*), min(id::text)::uuid into n, l from clinic_prices.lists
   where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null;
  if n <> 1 then raise exception 'لازم قائمة أسعار مركز نشطة واحدة بالظبط (لقيت %)', n; end if;
  return l;
end $$;
revoke all on function clinic_prices.quick_center_list() from public, anon, authenticated;
commit;
