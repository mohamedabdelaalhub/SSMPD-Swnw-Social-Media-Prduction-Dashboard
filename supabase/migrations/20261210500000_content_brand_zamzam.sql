-- «صفحة زمزم في إدارة المحتوى» (owner 2026-12-10, screenshot of «إدارة المحتوى» with زمزم picked showing Sono items:
-- «الحاجات دي كلها المفروض ما تظهرش في زمزم. وإدارة المحتوى عايزين نعمل حسابات زمزم»).
--   1) content_items.brand also accepts 'zamzam' (مستشفى زمزم التخصصي — شبرا الخيمة). 'sono' and 'dr_dina' are unchanged.
--   2) No publishing for Zamzam until its Facebook page / Instagram account are connected: a Zamzam item can never reach
--      'scheduled' or 'published' (trigger below). The Meta publishing queue already refuses it: meta_publish_jobs.brand only
--      accepts sono / dr_dina, and so do the TikTok tables. Connecting the page later = a new migration that drops this trigger and
--      adds 'zamzam' to those publishing tables. Nothing else is touched; no row changes.
-- Rollback: supabase/rollbacks/20261210500000_content_brand_zamzam.rollback.sql (refused while a Zamzam item exists).
begin;

do $$ begin
  if to_regprocedure('public.guard_zamzam_not_connected()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.content_items drop constraint if exists content_items_brand_check;
alter table public.content_items add constraint content_items_brand_check check (brand in ('sono', 'dr_dina', 'zamzam'));

create function public.guard_zamzam_not_connected() returns trigger
language plpgsql set search_path = pg_catalog, public as $$
begin
  if new.brand = 'zamzam' and new.stage in ('scheduled', 'published')
     and (tg_op = 'INSERT' or old.stage is distinct from new.stage or old.brand is distinct from new.brand) then
    raise exception 'صفحة زمزم على فيسبوك وإنستجرام لسه مش متوصلة — مفيش جدولة ولا نشر لمواد زمزم لحد ما تتوصل'
      using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function public.guard_zamzam_not_connected() from public, anon, authenticated;

create trigger content_items_zamzam_not_connected before insert or update of stage, brand on public.content_items
  for each row execute function public.guard_zamzam_not_connected();

notify pgrst, 'reload schema';
commit;
