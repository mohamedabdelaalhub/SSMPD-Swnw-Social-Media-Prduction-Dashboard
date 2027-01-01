-- «مفيش غلاف — مفيش نشر» (owner 2026-12-31: «مش عايز فيديو ينزل تاني بدون كفر، عايزين نصلح سبب المشكلة»).
-- The nightly Claude run of 2026-12-30 designed the cover of a Dr. Dina reel, its upload failed (gateway sign-in), and the run
-- still moved the reel to final_approval → ready_to_publish → scheduled. Two retries were then refused by storage, because a
-- cover cannot be uploaded once the item is scheduled. Nothing in the database, the publisher or the website asked for a cover.
--
-- 1. New BEFORE INSERT/UPDATE trigger on content_items, same shape as guard_design_before_publish (2026-12-07), for every
--    caller (staff, Claude, the service role, the scheduler): a video cannot move FORWARD into final_approval /
--    ready_to_publish / scheduled / published without cover_settings.cover_image_url, and a cover it has cannot be removed
--    while it is in one of those stages (replacing it is fine). Stepping back stays open. The trigger name sorts after
--    content_items_design_before_publish, so a video with neither still says «مفيش تصميم» first.
-- 2. can_write_reel_cover(): a scheduled / published video that has NO cover can now receive one (that is how it is repaired).
--    One that already has a cover stays closed, as before.
-- 3. A cover added or changed on a video that is on the website sends it to the website again (new trigger, website_enqueue /
--    website_content_changed are not touched).
-- 4. claude_alerts_data() also lists Claude videos waiting without a cover, so the hourly check reports them.
-- guard_content_transition() is NOT touched (rule 11). No data is changed.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('public.content_items') is null then raise exception 'جدول content_items مش موجود'; end if;
  if exists (select 1 from pg_trigger where tgname = 'content_items_design_cover_before_publish' and tgrelid = 'public.content_items'::regclass) then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select left(md5(p.prosrc), 10) from pg_proc p where p.oid = to_regprocedure('public.claude_alerts_data(integer)')) is distinct from '345ff74686' then
    raise exception 'the live definition of claude_alerts_data is not the one this migration was written from'; end if;
end $$;

create or replace function public.guard_cover_before_publish()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
declare
  rank_new int;
  rank_old int := 0;
begin
  if new.content_format is distinct from 'video' then return new; end if;
  if nullif(btrim(coalesce(new.cover_settings ->> 'cover_image_url', '')), '') is not null then return new; end if;
  rank_new := case new.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
  if rank_new = 0 then return new; end if;
  if tg_op = 'UPDATE' then
    if nullif(btrim(coalesce(old.cover_settings ->> 'cover_image_url', '')), '') is not null then
      raise exception 'غلاف الفيديو ماينفعش يتشال بعد الاعتماد — ارفع غلاف بداله'
        using errcode = 'P0001', detail = 'no_cover_no_publish: cover removed at ' || new.stage;
    end if;
    rank_old := case old.stage when 'final_approval' then 1 when 'ready_to_publish' then 2 when 'scheduled' then 3 when 'published' then 4 else 0 end;
    -- same stage or a step back: allowed, unless the format itself just changed to video
    if rank_new <= rank_old and new.content_format is not distinct from old.content_format then return new; end if;
  end if;
  raise exception 'مفيش غلاف للفيديو — ارفع الغلاف الأول'
    using errcode = 'P0001', detail = 'no_cover_no_publish: video → ' || new.stage;
end $function$;
revoke all on function public.guard_cover_before_publish() from public, anon, authenticated;

create trigger content_items_design_cover_before_publish
  before insert or update of stage, content_format, cover_settings on public.content_items
  for each row execute function public.guard_cover_before_publish();

comment on function public.guard_cover_before_publish() is
  'No cover, no publish (owner 2026-12-31): a video needs cover_settings.cover_image_url before moving forward into final_approval/ready_to_publish/scheduled/published, and keeps it there.';

create or replace function public.can_write_reel_cover(p_content_id uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
 select public.my_admin_id() is not null and exists(
  select 1 from public.content_items c where c.id=p_content_id and c.content_format='video'
  and c.brand in ('sono','dr_dina')
  and (c.stage not in ('published','scheduled') or nullif(btrim(coalesce(c.cover_settings->>'cover_image_url','')),'') is null)
  and (public.can_manage_all_content() or
   (public.has_role('page_manager') and c.created_by=public.my_admin_id()) or
   (public.has_role('designer') and (c.assigned_designer=public.my_admin_id() or c.created_by=public.my_admin_id())) or
   public.has_role('approver')));
$$;

create or replace function public.website_cover_changed()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if new.content_format = 'video' and new.stage in ('ready_to_publish', 'scheduled', 'published')
     and nullif(btrim(coalesce(new.cover_settings ->> 'cover_image_url', '')), '') is not null
     and (new.cover_settings ->> 'cover_image_url') is distinct from (old.cover_settings ->> 'cover_image_url')
     and coalesce(current_setting('ssmpd.media_archive', true), '') <> '1' then
    -- same payload, new poster: the worker reads the cover from the item when it sends it
    update public.website_publications w
       set revision = w.revision + 1, attempts = 0, next_attempt_at = now(), last_error = null, updated_at = now(),
           website_publish_status = case when w.website_publish_status = 'processing' then 'processing' else 'queued' end
     where w.content_id = new.id and w.action = 'upsert';
  end if;
  return new;
end $function$;
revoke all on function public.website_cover_changed() from public, anon, authenticated;

create trigger content_items_website_cover_changed
  after update of cover_settings on public.content_items
  for each row execute function public.website_cover_changed();

-- same definition as 20261224000000 (create or replace keeps its grants) + 'videos_missing_cover'
-- grant-decision: public.claude_alerts_data
-- grant-decision: public.can_write_reel_cover
create or replace function public.claude_alerts_data(p_minutes integer default 65)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare m interval := make_interval(mins => greatest(5, least(coalesce(p_minutes, 65), 1440)));
begin
  perform public.require_staff_caller();
  return jsonb_build_object(
    'since_minutes', extract(epoch from m) / 60,
    'meta_failed', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, left(coalesce(c.title, ''), 70) as title
          from public.meta_publish_jobs j left join public.content_items c on c.id = j.content_id
         where j.status not in ('pending', 'processing', 'published', 'cancelled') and j.updated_at > now() - m limit 10) x),
    'tiktok_failed', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, left(coalesce(j.error_message, ''), 140) as error from public.tiktok_publish_jobs j
         where j.status in ('failed', 'partial') and j.updated_at > now() - m limit 10) x),
    'new_comment_alerts', (select coalesce(jsonb_agg(x), '[]') from (
        select sc.id, sc.brand, sc.category, left(sc.message, 160) as message from public.social_comments sc
         where sc.alert and sc.alert_resolved_at is null and sc.updated_at > now() - m limit 5) x),
    'new_message_alerts', (select count(*) from public.social_messages sm where sm.alert and sm.alert_resolved_at is null and sm.updated_at > now() - m),
    'newly_stuck_publishing', (select count(*) from public.meta_publish_jobs j where j.status = 'processing'
        and coalesce(j.last_attempt_at, j.updated_at) < now() - interval '2 hours'
        and coalesce(j.last_attempt_at, j.updated_at) >= now() - interval '2 hours' - m),
    -- «مفيش غلاف — ماتنشرش» (2026-12-31): a video made by Claude that has its file but no cover, untouched for 30 minutes.
    'videos_missing_cover', (select coalesce(jsonb_agg(x), '[]') from (
        select c.id, c.brand, c.stage, left(coalesce(c.title, ''), 70) as title from public.content_items c
         where c.content_format = 'video' and c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'
           and c.stage in ('in_design', 'final_approval', 'ready_to_publish', 'scheduled')
           and nullif(btrim(coalesce(c.design_file_url, '')), '') is not null
           and nullif(btrim(coalesce(c.cover_settings ->> 'cover_image_url', '')), '') is null
           and c.updated_at < now() - interval '30 minutes' and c.updated_at >= now() - interval '30 minutes' - m
         order by c.updated_at limit 10) x)
  );
end $$;
commit;
