-- TikTok and YouTube jobs follow the item, one waiting job each, and no schedule in the past (check of the content area, faults H-F01, H-F03, H-F02).
-- Before: editing a scheduled video cancelled its Facebook job only: TikTok and YouTube posted the old text at the old time while the item waited for
--   approval, and after a second approval the video went up twice (those two tables had no «one active job» rule). Staff could schedule 11 days ago.
-- Now:
--   1. guard_prepublication_revision(): the edit cancels the three waiting jobs, and is refused when any of the three has started or is already out
--      (YouTube out while Facebook still waits: a second approval would have sent the same video to YouTube again).
--   2. claim_due_*: a due TikTok / YouTube job is taken only while its item is ready, scheduled or published (one already sent is still followed).
--   3. one waiting or running job per item on both tables, like Facebook; a new one replaces an older one that has not started.
--   4. a signed-in person cannot schedule an item more than 15 minutes in the past, only when staff_rule_switches.no_past_schedule is on (OFF as today:
--      such an item is posted at once, and the review window says so). Claude's own runs (service role) are not touched.
--   5. a job left «processing» for more than two hours was cut off (nothing picks a TikTok one up again): it becomes «failed» at the next edit or the next
--      schedule of its item, so it never locks the item.
-- Data: only jobs still waiting that would post a wrong or a second copy are cancelled (see below). Nothing published is touched.
-- Rollback: supabase/rollbacks/20270104412000_publish_jobs_follow_item.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.guard_prepublication_revision()') is null or md5(pg_get_functiondef('public.guard_prepublication_revision()'::regprocedure)) <> '61d2acbf6ce4c15198b4186d04461bc7' then raise exception 'نص الدالة public.guard_prepublication_revision على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.claim_due_tiktok_publish_jobs(integer)') is null or md5(pg_get_functiondef('public.claim_due_tiktok_publish_jobs(integer)'::regprocedure)) <> 'b22a0596c0b86770d3cdf92ba5c2103c' then raise exception 'نص الدالة public.claim_due_tiktok_publish_jobs على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.claim_due_youtube_publish_jobs(integer)') is null or md5(pg_get_functiondef('public.claim_due_youtube_publish_jobs(integer)'::regprocedure)) <> 'e40da0e553f37f3d385af6ad1b165edf' then raise exception 'نص الدالة public.claim_due_youtube_publish_jobs على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- jobs already waiting that would post a wrong or a second copy: the item went back to approval, or a newer job of the same item waits. They are cancelled, not deleted.
update public.tiktok_publish_jobs j set status = 'cancelled', error_message = 'اتلغى: المادة رجعت للاعتماد أو فيه مهمة أحدث لها', updated_at = now()
 where j.status = 'pending' and j.mode = 'direct' and j.publish_id is null
   and (not exists (select 1 from public.content_items c where c.id = j.content_id and c.stage in ('ready_to_publish', 'scheduled', 'published'))
        or exists (select 1 from public.tiktok_publish_jobs n where n.content_id = j.content_id and n.id <> j.id and n.mode = 'direct' and n.status in ('pending', 'processing')
                    and (n.status = 'processing' or n.publish_id is not null or (n.created_at, n.id) > (j.created_at, j.id))));
update public.youtube_publish_jobs j set status = 'cancelled', error_message = 'اتلغى: المادة رجعت للاعتماد أو فيه مهمة أحدث لها', updated_at = now()
 where j.status = 'pending' and j.upload_url is null
   and (not exists (select 1 from public.content_items c where c.id = j.content_id and c.stage in ('ready_to_publish', 'scheduled', 'published'))
        or exists (select 1 from public.youtube_publish_jobs n where n.content_id = j.content_id and n.id <> j.id and n.status in ('pending', 'processing')
                    and (n.status = 'processing' or n.upload_url is not null or (n.created_at, n.id) > (j.created_at, j.id))));

-- a job that stopped in the middle more than two hours ago is not running any more
create function public.publish_jobs_cut_off(p_content uuid) returns void
language sql security definer set search_path to 'public' as $function$
  update public.tiktok_publish_jobs set status = 'failed', error_message = 'وقف قبل ما يكمل. راجع الصفحة قبل ما تنشره تاني', updated_at = now()
   where content_id = p_content and mode = 'direct' and status = 'processing' and last_attempt_at < now() - interval '2 hours';
  update public.youtube_publish_jobs set status = 'failed', error_message = 'وقف قبل ما يكمل. راجع القناة قبل ما تنشره تاني', updated_at = now()
   where content_id = p_content and status = 'processing' and last_attempt_at < now() - interval '2 hours';
$function$;
revoke all on function public.publish_jobs_cut_off(uuid) from public, anon, authenticated;
-- one waiting job per item: a new TikTok / YouTube job takes the place of an older one that has not started; one that has started is not doubled
create function public.publish_job_supersede() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
declare busy boolean;
begin
  if new.status is distinct from 'pending' then return new; end if;
  perform 1 from public.content_items where id = new.content_id for update;
  perform public.publish_jobs_cut_off(new.content_id);
  if tg_table_name = 'tiktok_publish_jobs' then
    if new.mode is distinct from 'direct' then return new; end if;
    select exists (select 1 from public.tiktok_publish_jobs j where j.content_id = new.content_id and j.mode = 'direct' and (j.status = 'processing' or j.status = 'pending' and j.publish_id is not null)) into busy;
  else
    select exists (select 1 from public.youtube_publish_jobs j where j.content_id = new.content_id and (j.status = 'processing' or j.status = 'pending' and j.upload_url is not null)) into busy;
  end if;
  if busy then raise exception 'الفيديو ده بيتنشر على % دلوقتي. حدّث الصفحة وشوف حالته', case tg_table_name when 'tiktok_publish_jobs' then 'تيك توك' else 'يوتيوب' end; end if;
  if tg_table_name = 'tiktok_publish_jobs' then
    update public.tiktok_publish_jobs set status = 'cancelled', updated_at = now() where content_id = new.content_id and mode = 'direct' and status = 'pending';
  else
    update public.youtube_publish_jobs set status = 'cancelled', updated_at = now() where content_id = new.content_id and status = 'pending';
  end if;
  return new;
end $function$;
revoke all on function public.publish_job_supersede() from public, anon, authenticated;
create trigger publish_job_supersede before insert on public.tiktok_publish_jobs for each row execute function public.publish_job_supersede();
create trigger publish_job_supersede before insert on public.youtube_publish_jobs for each row execute function public.publish_job_supersede();
create unique index tiktok_publish_jobs_one_active_per_content on public.tiktok_publish_jobs(content_id) where mode = 'direct' and status in ('pending', 'processing');
create unique index youtube_publish_jobs_one_active_per_content on public.youtube_publish_jobs(content_id) where status in ('pending', 'processing');

-- staff cannot schedule into the past (the new time of an already scheduled item was checked before, the first one was not)
create function public.guard_schedule_time() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
begin
  if new.stage = 'scheduled' and new.scheduled_publish_at < now() - interval '15 minutes' and coalesce(auth.role(), '') <> 'service_role'
     and (tg_op = 'INSERT' or old.stage is distinct from 'scheduled' or new.scheduled_publish_at is distinct from old.scheduled_publish_at)
     and (select s.no_past_schedule from public.staff_rule_switches s) then
    raise exception 'الميعاد ده فات (%). اختار ميعاد جاي، أو انشر دلوقتي', to_char(new.scheduled_publish_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI');
  end if;
  return new;
end $function$;
revoke all on function public.guard_schedule_time() from public, anon, authenticated;
create trigger content_items_schedule_time before insert or update of stage, scheduled_publish_at on public.content_items for each row execute function public.guard_schedule_time();
-- grant-decision: public.guard_prepublication_revision
-- grant-decision: public.claim_due_tiktok_publish_jobs
-- grant-decision: public.claim_due_youtube_publish_jobs
CREATE OR REPLACE FUNCTION public.guard_prepublication_revision()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare changed boolean; website_status text;
begin
 changed=(new.title,new.brand,new.specialty,new.body,new.caption_text,new.hook_text,new.cta_text,new.cta_type,new.script_text,new.design_file_url,new.content_format,new.content_angle,new.topic_service,new.advertising_objective,new.hypothesis_reason,new.video_template,new.target_duration_min_seconds,new.target_duration_max_seconds)
 is distinct from (old.title,old.brand,old.specialty,old.body,old.caption_text,old.hook_text,old.cta_text,old.cta_type,old.script_text,old.design_file_url,old.content_format,old.content_angle,old.topic_service,old.advertising_objective,old.hypothesis_reason,old.video_template,old.target_duration_min_seconds,old.target_duration_max_seconds);
 if old.stage not in ('ready_to_publish','scheduled') or not(changed or new.stage='final_approval') then return new; end if;
 if public.my_admin_id() is null or not(public.can_manage_all_content() or public.has_role('approver') or old.created_by=public.my_admin_id()) then raise exception 'غير مسموح بتعديل هذه المادة'; end if;
 -- Lock the same rows that the publisher claims, before changing the approved content.
 perform 1 from public.meta_publish_jobs where content_id=old.id for update;
 if exists(select 1 from public.meta_publish_jobs where content_id=old.id and status in ('processing','published','partial')) then raise exception 'النشر بدأ أو تم جزئيًا. حدّث الحالة قبل التعديل'; end if;
 if to_regclass('public.website_publications') is not null then
  execute 'select website_publish_status from public.website_publications where content_id=$1 for update' into website_status using old.id;
  if website_status='processing' then raise exception 'إرسال الموقع بدأ. حدّث الحالة قبل التعديل'; end if;
 end if;
 -- TikTok and YouTube go with it. A TikTok job waits again while its sent video is processed (publish_id), a YouTube one while it uploads (upload_url).
 perform 1 from public.tiktok_publish_jobs where content_id=old.id for update;
 perform 1 from public.youtube_publish_jobs where content_id=old.id for update;
 perform public.publish_jobs_cut_off(old.id);
 if exists(select 1 from public.tiktok_publish_jobs where content_id=old.id and mode='direct' and (status in ('processing','published','partial') or status='pending' and publish_id is not null))
  or exists(select 1 from public.youtube_publish_jobs where content_id=old.id and (status in ('processing','published') or status='pending' and upload_url is not null)) then
  raise exception 'النشر على تيك توك أو يوتيوب بدأ أو تم. حدّث الحالة قبل التعديل'; end if;
 update public.tiktok_publish_jobs set status='cancelled',updated_at=now() where content_id=old.id and mode='direct' and status='pending';
 update public.youtube_publish_jobs set status='cancelled',updated_at=now() where content_id=old.id and status='pending';
 update public.meta_publish_jobs set status='cancelled' where content_id=old.id and status='pending';
 new.stage='final_approval';new.scheduled_publish_at=null;new.scheduled_by=null;
 return new;
end $function$;
CREATE OR REPLACE FUNCTION public.claim_due_tiktok_publish_jobs(p_limit integer DEFAULT 5)
 RETURNS SETOF tiktok_publish_jobs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
 return query
 update public.tiktok_publish_jobs j
 set status='processing', attempts=j.attempts+1, last_attempt_at=now(), updated_at=now()
 where j.id in (
   select q.id from public.tiktok_publish_jobs q
   where q.status='pending' and q.scheduled_at<=now()
     -- an item that went back to approval is not posted; a draft for the TikTok inbox, or a video already sent, is still followed
     and (q.mode='inbox' or q.publish_id is not null or exists (select 1 from public.content_items c where c.id=q.content_id and c.stage in ('ready_to_publish','scheduled','published')))
   order by q.scheduled_at asc
   limit p_limit for update skip locked
 )
 returning j.*;
end $function$;
CREATE OR REPLACE FUNCTION public.claim_due_youtube_publish_jobs(p_limit integer DEFAULT 2)
 RETURNS SETOF youtube_publish_jobs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  return query
  update public.youtube_publish_jobs j
     set status = 'processing', attempts = j.attempts + 1, last_attempt_at = now(), updated_at = now()
   where j.id in (
     select q.id from public.youtube_publish_jobs q
      where (q.status = 'pending' and q.scheduled_at <= now()
             -- an item that went back to approval is not posted; an upload already started is still followed
             and (q.upload_url is not null or exists (select 1 from public.content_items c where c.id = q.content_id and c.stage in ('ready_to_publish', 'scheduled', 'published'))))
         or (q.status = 'processing' and q.last_attempt_at < now() - interval '30 minutes' and q.attempts < 6)
      order by q.scheduled_at asc
      limit p_limit for update skip locked)
  returning j.*;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
