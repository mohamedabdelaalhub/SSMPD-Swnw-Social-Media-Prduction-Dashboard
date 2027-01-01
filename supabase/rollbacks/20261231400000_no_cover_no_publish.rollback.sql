-- Rollback of 20261231400000_no_cover_no_publish: removes the «no cover, no publish» trigger and the website cover trigger,
-- and puts back can_write_reel_cover() and claude_alerts_data() exactly as they were. No data is touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'content_items_design_cover_before_publish' and tgrelid = 'public.content_items'::regclass) then
    raise exception '20261231400000 مش متطبّق'; end if;
end $$;
drop trigger content_items_design_cover_before_publish on public.content_items;
drop function public.guard_cover_before_publish();
drop trigger content_items_website_cover_changed on public.content_items;
drop function public.website_cover_changed();
-- grant-decision: public.can_write_reel_cover
create or replace function public.can_write_reel_cover(p_content_id uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
 select public.my_admin_id() is not null and exists(
  select 1 from public.content_items c where c.id=p_content_id and c.content_format='video'
  and c.brand in ('sono','dr_dina') and c.stage not in ('published','scheduled')
  and (public.can_manage_all_content() or
   (public.has_role('page_manager') and c.created_by=public.my_admin_id()) or
   (public.has_role('designer') and (c.assigned_designer=public.my_admin_id() or c.created_by=public.my_admin_id())) or
   public.has_role('approver')));
$$;
-- grant-decision: public.claude_alerts_data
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
        and coalesce(j.last_attempt_at, j.updated_at) >= now() - interval '2 hours' - m)
  );
end $$;
commit;
