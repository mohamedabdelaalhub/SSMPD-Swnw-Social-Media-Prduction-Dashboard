-- Rollback of 20270104412000_publish_jobs_follow_item. Jobs cancelled by it stay cancelled.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.guard_prepublication_revision()') is null or md5(pg_get_functiondef('public.guard_prepublication_revision()'::regprocedure)) <> '92b9398a3a7fd13cebdd60d73fe381bd' then raise exception 'نص الدالة public.guard_prepublication_revision على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.claim_due_tiktok_publish_jobs(integer)') is null or md5(pg_get_functiondef('public.claim_due_tiktok_publish_jobs(integer)'::regprocedure)) <> 'e068df4319f6fc37b492a9751930f926' then raise exception 'نص الدالة public.claim_due_tiktok_publish_jobs على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.claim_due_youtube_publish_jobs(integer)') is null or md5(pg_get_functiondef('public.claim_due_youtube_publish_jobs(integer)'::regprocedure)) <> '2a069c97b75544700aa353164969b794' then raise exception 'نص الدالة public.claim_due_youtube_publish_jobs على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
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
   select id from public.tiktok_publish_jobs
   where status='pending' and scheduled_at<=now()
   order by scheduled_at asc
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
     select id from public.youtube_publish_jobs
      where (status = 'pending' and scheduled_at <= now())
         or (status = 'processing' and last_attempt_at < now() - interval '30 minutes' and attempts < 6)
      order by scheduled_at asc
      limit p_limit for update skip locked)
  returning j.*;
end $function$;
drop trigger content_items_schedule_time on public.content_items;
drop function public.guard_schedule_time();
drop index public.tiktok_publish_jobs_one_active_per_content;
drop index public.youtube_publish_jobs_one_active_per_content;
drop trigger publish_job_supersede on public.tiktok_publish_jobs;
drop trigger publish_job_supersede on public.youtube_publish_jobs;
drop function public.publish_job_supersede();
drop function public.publish_jobs_cut_off(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
