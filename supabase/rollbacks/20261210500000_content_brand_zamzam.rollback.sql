-- Rollback for 20261210500000_content_brand_zamzam.sql. Refused while any content item is tagged 'zamzam'
-- (move or delete those items first — never silently retag them).
begin;
do $$ begin
  if exists (select 1 from public.content_items where brand = 'zamzam') then
    raise exception 'فيه مواد محتوى لصفحة زمزم — انقلها أو امسحها الأول قبل الرجوع';
  end if;
end $$;
drop trigger if exists content_items_zamzam_not_connected on public.content_items;
drop function if exists public.guard_zamzam_not_connected();
alter table public.content_items drop constraint if exists content_items_brand_check;
alter table public.content_items add constraint content_items_brand_check check (brand in ('sono', 'dr_dina'));
notify pgrst, 'reload schema';
commit;
