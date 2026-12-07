-- «مفيش تصميم — مفيش نشر» (owner 2026-12-07, main chat 7: permanent fix after the 2026-12-06 incident).
-- The nightly Claude run moved an image_post («الشتا ومفيش شمس؟ واقي الشمس لسه ضروري») from in_design to final_approval →
-- ready_to_publish → scheduled in 4 seconds with design_file_url NULL; the publisher then posted the text alone on Facebook.
--
-- New BEFORE INSERT/UPDATE trigger on content_items (guard_content_transition() is NOT touched — rule 11, it stays as it is):
-- an item whose format needs media cannot move FORWARD into final_approval / ready_to_publish / scheduled / published
-- unless it carries the same media the publisher (supabase/functions/meta-publish-process) reads:
--   image_post → design_file_url            (publisher: imageUrl)
--   video      → design_file_url            (publisher: videoUrl)
--   carousel   → 2+ slide URLs in carousel_slides (publisher: carouselUrls, needs 2–10)
-- link_post and items with no format (NULL) are text/link posts and are left alone.
-- Backward moves stay open (scheduled → ready_to_publish «إلغاء الجدولة», ready_to_publish/scheduled → final_approval
-- «تعديل قبل النشر», anything → needs_revision), so an item already stuck without a design can always be pulled back.
-- Applies to every caller, the service role and database jobs included (claude_autoschedule_approved, the publisher).
begin;
do $$ begin
  if to_regclass('public.content_items') is null then raise exception 'جدول content_items مش موجود'; end if;
  if exists (select 1 from pg_trigger where tgname = 'content_items_design_before_publish' and tgrelid = 'public.content_items'::regclass) then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create or replace function public.guard_design_before_publish()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
declare
  rank_new int;
  rank_old int := 0;
  slides int := 0;
begin
  if new.content_format is null or new.content_format not in ('image_post', 'carousel', 'video') then return new; end if;
  rank_new := case new.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
  if rank_new = 0 then return new; end if;
  if tg_op = 'UPDATE' then
    rank_old := case old.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
    -- same stage or a step back: allowed, unless the format itself just changed to one that needs a design
    if rank_new <= rank_old and new.content_format is not distinct from old.content_format then return new; end if;
  end if;
  if new.content_format = 'carousel' then
    if jsonb_typeof(new.carousel_slides) = 'array' then
      select count(*) into slides from jsonb_array_elements(new.carousel_slides) e
       where jsonb_typeof(e) = 'string' and nullif(btrim(e #>> '{}'), '') is not null;
    end if;
    if slides >= 2 then return new; end if;
  elsif nullif(btrim(coalesce(new.design_file_url, '')), '') is not null then
    return new;
  end if;
  raise exception 'مفيش تصميم مرفوع — ارفع التصميم الأول'
    using errcode = 'P0001',
          detail = 'no_design_no_publish: ' || new.content_format || ' → ' || new.stage;
end $function$;
revoke all on function public.guard_design_before_publish() from public, anon, authenticated;

create trigger content_items_design_before_publish
  before insert or update of stage, content_format on public.content_items
  for each row execute function public.guard_design_before_publish();

comment on function public.guard_design_before_publish() is
  'No design, no publish (owner 2026-12-07): image_post/video need design_file_url, carousel needs 2+ carousel_slides before moving forward into final_approval/ready_to_publish/scheduled/published.';
commit;
