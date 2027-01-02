-- LIVE dry-run of the publishing and tasks files of the full check: 20270104412000 (jobs follow the item), 414000 (tasks), 416000 (role shares),
-- 418000 (targets), 420000 (sign-ins), and their rollbacks. ONE transaction ending in ROLLBACK: nothing is kept, nothing is posted. Invented people and items only.
-- Real rows are only counted or compared. The job tables are held for the seconds it runs: start it just after the publisher's minute. Run BEFORE any of the
-- five is applied; 20270104400000 may be on the server or not. Expected: 17 rows, all PASS.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _v(k text primary key, v uuid) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ select v from _v where k = p $f$;
create function pg_temp.say(p_step text, p_ok boolean, p_detail text default '') returns void language sql as $f$ insert into _r(step, ok, detail) values (p_step, coalesce(p_ok, false), left(p_detail, 300)) $f$;
-- one call as an invented person: the answer, or {"_error": "..."}
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; u text := pg_temp.v('u.' || p_who)::text; begin
  perform set_config('ssmpd.ro', '', true), set_config('ssmpd.ro_ws', '', true), set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true), set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 200)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claim.role', '', true);
  return coalesce(v, '{}'::jsonb); end $f$;
create function pg_temp.defs() returns table(sig text, d text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and n.nspname = 'public' and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e') $f$;
-- the switches (20270104400000): made here only when they are not on the server yet
do $sw$ begin if to_regclass('public.staff_rule_switches') is null then execute $file$
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('public.staff_rule_switches') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create table public.staff_rule_switches(
  id boolean primary key default true check (id),
  leave_cancel_whole boolean not null default false,
  request_withdraw boolean not null default false,
  leaver_collect_first boolean not null default false,
  leaver_lock_by_hr boolean not null default false,
  shift_past_days integer not null default 0 check (shift_past_days between 0 and 31),
  no_past_schedule boolean not null default false);
insert into public.staff_rule_switches default values;
alter table public.staff_rule_switches enable row level security;
revoke all on public.staff_rule_switches from public, anon, authenticated;
create function public.staff_rules() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select to_jsonb(s) - 'id' from public.staff_rule_switches s
$$;
revoke all on function public.staff_rules() from public, anon;
grant execute on function public.staff_rules() to authenticated;
-- grant-decision: public.staff_rules
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
$file$; end if; end $sw$;
create temp table _defs on commit drop as select * from pg_temp.defs();
create temp table _jobs on commit drop as select 'tiktok' p, id, status, to_jsonb(j) - 'status' - 'updated_at' - 'error_message' d from public.tiktok_publish_jobs j union all select 'youtube', id, status, to_jsonb(j) - 'status' - 'updated_at' - 'error_message' from public.youtube_publish_jobs j union all select 'meta', id, status, to_jsonb(j) from public.meta_publish_jobs j;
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
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.task_set_status(uuid,text,text)') is null or md5(pg_get_functiondef('public.task_set_status(uuid,text,text)'::regprocedure)) <> 'ae26f33cb407bc99c6f9da998a37c811' then raise exception 'نص الدالة public.task_set_status على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.task_review(uuid,boolean,text)') is null or md5(pg_get_functiondef('public.task_review(uuid,boolean,text)'::regprocedure)) <> 'e99b73b72aac62f95918d50f1857c04c' then raise exception 'نص الدالة public.task_review على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.task_submit_work(uuid,uuid,text,text,text,jsonb)') is null or md5(pg_get_functiondef('public.task_submit_work(uuid,uuid,text,text,text,jsonb)'::regprocedure)) <> 'e2ba0745aae4c9971c1a9ec395a5b1b5' then raise exception 'نص الدالة public.task_submit_work على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.task_set_status
-- grant-decision: public.task_review
-- grant-decision: public.task_submit_work
CREATE OR REPLACE FUNCTION public.task_set_status(p_task_id uuid, p_status text, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_task public.tasks%rowtype; v_actor uuid:=public.my_admin_id();
begin
  if p_status = 'cancelled' then perform public.task_cancel(p_task_id, p_note); return; end if;
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';end if;
  select * into v_task from public.tasks where id=p_task_id for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.assignee_id<>v_actor then
    raise exception 'Only the assignee can update this task';
  end if;
  if v_task.status = 'cancelled' then raise exception 'المهمة ملغاة — اطلب من مدير المشروع يفتحها تاني'; end if;
  if p_status not in ('in_progress','review','blocked') then raise exception 'Invalid employee status'; end if;
  if length(trim(coalesce(p_note,'')))=0 then raise exception 'Write a short work update first'; end if;
  update public.tasks set status=p_status, return_note=null, updated_at=now() where id=p_task_id;
  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
    values(p_task_id,v_actor,trim(p_note),v_task.status,p_status);
  insert into public.task_notifications(recipient_id,task_id,kind,message)
    select recipients.admin_id,p_task_id,case when p_status='review' then 'review' else 'status' end,
           case when p_status='review' then 'المهمة جاهزة للمراجعة: ' else 'تم تحديث حالة المهمة: ' end||v_task.title
    from (
      select p.manager_id as admin_id from public.task_projects p where p.id=v_task.project_id
      union
      select m.admin_id from public.task_project_members m where m.project_id=v_task.project_id and m.role_name='manager'
    ) recipients where recipients.admin_id<>v_actor
    on conflict (recipient_id,task_id,kind,reference_date) do update set message=excluded.message,created_at=now(),read_at=null
      where excluded.kind='review';   -- handed in again the same day: tell the manager again
end $function$;
CREATE OR REPLACE FUNCTION public.task_review(p_task_id uuid, p_approve boolean, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_task public.tasks%rowtype;
  v_status text;
  v_note text := trim(coalesce(p_note,''));
  v_direct boolean;
begin
  if not public.finance_module_allowed('tasks','update') then
    raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';
  end if;

  select * into v_task
  from public.tasks
  where id=p_task_id
  for update;

  if not found or not public.task_can_manage_project(v_task.project_id) then
    raise exception 'Not allowed to review this task';
  end if;

  v_direct := p_approve and v_task.status in ('todo','in_progress','blocked');

  if not (
    v_task.status='review'
    or (p_approve and v_task.status='revision')
    or v_direct
    or (not p_approve and v_task.status='revision')
  ) then
    raise exception 'المهمة مش مستنية مراجعة (حالتها الحالية: %)', v_task.status;
  end if;

  if v_direct and length(v_note)=0 then
    raise exception 'اكتب سبب الاعتماد المباشر (الموظف ماسلّمش المهمة رسميًا)';
  end if;

  if not p_approve and length(v_note)=0 then
    raise exception 'A return note is required';
  end if;

  if not p_approve
     and v_task.status='revision'
     and v_note=trim(coalesce(v_task.return_note,'')) then
    return;
  end if;

  v_status := case when p_approve then 'done' else 'revision' end;

  update public.tasks
  set status=v_status,
      return_note=case when p_approve then null else v_note end,
      completed_at=case when p_approve then now() else null end,
      updated_at=now()
  where id=p_task_id;

  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
  values(
    p_task_id,
    public.my_admin_id(),
    case
      when v_direct then 'اعتماد مباشر من المدير: '||v_note
      when p_approve then coalesce(nullif(v_note,''),'تم اعتماد المهمة')
      when v_task.status='revision' then 'تحديث طلب التعديل: '||v_note
      else 'إعادة للتعديل: '||v_note
    end,
    v_task.status,
    v_status
  );

  if not p_approve and v_task.status='revision' then
    insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(v_task.assignee_id,p_task_id,'returned','تم تحديث طلب التعديل: '||v_task.title)
    on conflict (recipient_id,task_id,kind,reference_date)
    do update set
      message=excluded.message,
      created_at=now(),
      read_at=null;
  else
    insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(
      v_task.assignee_id,
      p_task_id,
      case when p_approve then 'status' else 'returned' end,
      case when p_approve then 'تم اعتماد المهمة: ' else 'أُعيدت المهمة للتعديل: ' end||v_task.title
    )
    on conflict (recipient_id,task_id,kind,reference_date)
    do update set message=excluded.message,created_at=now(),read_at=null;   -- a second return the same day: tell the employee again
  end if;
end
$function$;
CREATE OR REPLACE FUNCTION public.task_submit_work(p_task_id uuid, p_request_id uuid, p_status text, p_body text, p_link text, p_attachments jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=public.my_admin_id();task public.tasks%rowtype;prior public.task_work_results%rowtype;item jsonb;result_id uuid;
 body text:=trim(coalesce(p_body,''));link text:=trim(coalesce(p_link,''));atts jsonb:=coalesce(p_attachments,'[]'::jsonb);summary text;
begin
 if auth.uid() is null or actor is null or not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية تحديث المهام';end if;
 select * into task from public.tasks where id=p_task_id for update;
 if not found or task.assignee_id is distinct from actor or not public.task_can_access(p_task_id) then raise exception 'المهمة غير مسندة إليك';end if;
 if p_request_id is null or p_status is null or p_status not in ('in_progress','review') then raise exception 'طلب التسليم غير صالح';end if;
 -- Retry a committed result without repeating updates, notifications, files, or first-delivery timing.
 select * into prior from public.task_work_results where author_id=actor and request_id=p_request_id;
 if found then
  if prior.task_id<>p_task_id or prior.status<>p_status or prior.body<>body or prior.link<>link or prior.attachments<>atts then raise exception 'مفتاح التسليم مستخدم لنتيجة أخرى';end if;
  return prior.id;
 end if;
 if task.status in ('done','review') then raise exception 'المهمة مكتملة أو بانتظار المراجعة';end if;
 if length(body)>50000 or length(link)>2000 or jsonb_typeof(atts)<>'array' or jsonb_array_length(atts)>10 then raise exception 'راجع طول النص والرابط وعدد الملفات';end if;
 if body='' and link='' and jsonb_array_length(atts)=0 then raise exception 'اكتب شغلك أو أضف ملفًا أو رابطًا';end if;
 if link<>'' and link !~ '^https?://[^[:space:]]+$' then raise exception 'رابط الشغل غير صالح';end if;
 for item in select * from jsonb_array_elements(atts) loop
  if jsonb_typeof(item)<>'object' or coalesce(item->>'url','') !~ '^https://(drive|docs)[.]google[.]com/[^[:space:]]+$'
     or length(trim(coalesce(item->>'name','')))=0 or length(item->>'name')>200
     or coalesce(item->>'size','') !~ '^[0-9]{1,8}$' or (item->>'size')::bigint>10485760 then
   raise exception 'بيانات المرفق غير صالحة';
  end if;
 end loop;
 if p_status='review' and exists(select 1 from public.tasks where parent_task_id=p_task_id and status not in ('done','cancelled')) then raise exception 'سلّم المراحل وانتظر اعتمادها قبل تسليم المهمة الرئيسية';end if;
 insert into public.task_work_results(task_id,author_id,request_id,body,link,attachments,status)
 values(p_task_id,actor,p_request_id,body,link,atts,p_status) returning id into result_id;
 summary:=case when p_status='review' then 'تسليم الشغل للمدير' else 'حفظ تقدم العمل' end||E'\n'||left(coalesce(nullif(body,''),'تم إرفاق نتيجة العمل'),1600)
  ||case when link<>'' then E'\nرابط الشغل داخل نتائج المهمة.' else '' end
  ||case when jsonb_array_length(atts)>0 then E'\nالمرفقات داخل نتائج المهمة: '||jsonb_array_length(atts)::text else '' end;
 perform public.task_set_status(p_task_id,p_status,summary);
 return result_id;
end$function$;

create function public.task_can_restore_project(p_project_id uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (
    select 1 from public.task_projects p
    where p.id = p_project_id and p.archived_at is not null and public.finance_module_allowed('tasks','view')
      and (public.has_role('super_admin') or public.has_role('general_manager') or p.manager_id = public.my_admin_id()
           or exists (select 1 from public.task_project_members m where m.project_id=p.id and m.admin_id=public.my_admin_id() and m.role_name='manager')));
$$;
create function public.task_archived_projects()
 returns table(id uuid, title text, description text, created_by uuid, manager_id uuid, created_at timestamptz, can_manage boolean, members jsonb, archived_at timestamptz, task_count integer)
language sql stable security definer set search_path to 'public' as $$
 select p.id,p.title,p.description,p.created_by,p.manager_id,p.created_at,true,
   coalesce((select jsonb_agg(jsonb_build_object('id',m.admin_id,'name',coalesce(nullif(a.name,''),a.email),'role',m.role_name) order by coalesce(nullif(a.name,''),a.email))
             from public.task_project_members m join public.admins a on a.id=m.admin_id where m.project_id=p.id),'[]'::jsonb),
   p.archived_at,(select count(*)::int from public.tasks t where t.project_id=p.id)
 from public.task_projects p
 where p.archived_at is not null and public.task_can_restore_project(p.id) order by p.archived_at desc;
$$;
create function public.task_restore_project(p_project_id uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.finance_module_allowed('tasks','update') or not public.task_can_restore_project(p_project_id) then raise exception 'المشروع مش مؤرشف، أو إرجاعه لمدير المشروع بس'; end if;
  update public.task_projects set archived_at=null,updated_at=now() where id=p_project_id;
end $$;
revoke all on function public.task_can_restore_project(uuid) from public, anon, authenticated;
revoke all on function public.task_archived_projects() from public, anon;
revoke all on function public.task_restore_project(uuid) from public, anon;
grant execute on function public.task_archived_projects() to authenticated;
grant execute on function public.task_restore_project(uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.performance_set_role_allocations(uuid,jsonb)') is null or md5(pg_get_functiondef('public.performance_set_role_allocations(uuid,jsonb)'::regprocedure)) <> 'ba2d5abde510869f7a2b9599d4917b3a' then raise exception 'نص الدالة public.performance_set_role_allocations على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.performance_set_role_allocations
CREATE OR REPLACE FUNCTION public.performance_set_role_allocations(p_admin uuid, p_allocations jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare x jsonb;total numeric:=0;r text;pct numeric;
begin
  if public.my_admin_id() is null or not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'غير مصرح' using errcode='42501';end if;
  if not exists(select 1 from public.admins where id=p_admin and active) then raise exception 'الموظف غير متاح';end if;
  if coalesce(jsonb_typeof(p_allocations),'null')<>'array' then raise exception 'التوزيع غير صالح';end if;
  if jsonb_array_length(p_allocations)=0 then delete from public.performance_role_allocations where admin_id=p_admin;return;end if;
  for x in select * from jsonb_array_elements(p_allocations) loop
    r:=trim(x->>'role');pct:=(x->>'allocation_pct')::numeric;
    if pct<=0 or pct>100 or not exists(select 1 from public.admins a where a.id=p_admin and a.role=r union all select 1 from public.admin_extra_roles e where e.admin_id=p_admin and e.role=r) then raise exception 'الدور أو النسبة غير صالحين';end if;
    total:=total+pct;
  end loop;
  if abs(total-100)>0.01 then raise exception 'مجموع نسب الأدوار لازم يساوي 100%%';end if;
  delete from public.performance_role_allocations where admin_id=p_admin;
  insert into public.performance_role_allocations(admin_id,role,allocation_pct,set_by)
  select p_admin,trim(e.v->>'role'),(e.v->>'allocation_pct')::numeric,public.my_admin_id() from jsonb_array_elements(p_allocations) e(v);
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
drop index public.report_targets_uq;
create unique index report_targets_uq on public.report_targets (coalesce(month, '0001-01-01'::date), coalesce(branch_id::text, ''), coalesce(admin_id::text, ''), coalesce(role, ''), metric, coalesce(campaign_code, ''), period, status) where status <> 'rejected';
-- grant-decision: public.report_targets_admin. Changed line by line, so the file fits before or after 20270103520000 (branch lock of the reports): both known texts are checked.
do $patch$ declare d text := pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure); e record; h text; begin
  if md5(d) not in ('6f4fc0438613d87d695201ed09fb4078', 'fd2ac975709a4ada09d5d9d206aac7eb') then raise exception 'نص الدالة public.report_targets_admin على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  for e in select * from (values
      ($a$    select to_jsonb(t) into v_before from public.report_targets t
$a$, $b$    -- a proposal replaces a waiting proposal only; the approved target stays in force until the owner approves another (20270104418000)
    select jsonb_agg(to_jsonb(t) order by t.status) into v_before from public.report_targets t
$b$),
      ($a$coalesce(v_campaign, '') and t.status <> 'rejected' and t.period = v_period;$a$, $b$coalesce(v_campaign, '') and (t.status = 'pending' or t.status = 'approved' and v_appr) and t.period = v_period;$b$),
      ($a$where id = (v_before->>'id')::uuid;$a$, $b$where id in (select (e->>'id')::uuid from jsonb_array_elements(v_before) e);$b$),
      ($a$v_me, coalesce(v_before, '{}'::jsonb), p_payload);$a$, $b$v_me, coalesce(case when jsonb_array_length(v_before) = 1 then v_before->0 else v_before end, '{}'::jsonb), p_payload);$b$),
      ($a$    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
$a$, $b$    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
    if p_action = 'approve' then
      update public.report_targets o set status = 'rejected', note = left(o.note || ' (اتستبدل)', 300) from public.report_targets n
       where n.id = (p_payload->>'id')::uuid and n.status = 'pending' and o.status = 'approved' and o.metric = n.metric and o.period = n.period
         and o.month is not distinct from n.month and o.branch_id is not distinct from n.branch_id and o.admin_id is not distinct from n.admin_id
         and o.role is not distinct from n.role and o.campaign_code is not distinct from n.campaign_code;
    end if;
$b$)) x(a, b) loop
    if (length(d) - length(replace(d, e.a, ''))) <> length(e.a) then raise exception 'سطر التعديل غير موجود مرة واحدة — لم يُطبَّق أي شيء'; end if;
    d := replace(d, e.a, e.b);
  end loop;
  execute d;
  h := md5(pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure));
  if h not in ('24bf6f3ff5fb8332a40bcff6621c3f2f', '7afd1fa0c622895282392cdb559a3d7b') then raise exception 'نص الدالة بعد التعديل مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', h; end if;
end $patch$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'login_sessions' and policyname = 'own read session') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create policy "own read session" on public.login_sessions for select to authenticated using (admin_id = (select public.my_admin_id()));
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create temp table _after on commit drop as select 'tiktok' p, id, status, to_jsonb(j) - 'status' - 'updated_at' - 'error_message' d from public.tiktok_publish_jobs j union all select 'youtube', id, status, to_jsonb(j) - 'status' - 'updated_at' - 'error_message' from public.youtube_publish_jobs j union all select 'meta', id, status, to_jsonb(j) from public.meta_publish_jobs j;
select pg_temp.say('the file only cancels waiting TikTok and YouTube jobs; nothing else of any job changes', count(*) = (select count(*) from _after) and coalesce(bool_and(a.d = b.d and (a.status = b.status or b.status = 'pending' and a.status = 'cancelled' and a.p <> 'meta')), true),
  count(*) filter (where a.status <> b.status) || ' cancelled of ' || count(*)) from _jobs b join _after a using (p, id);
create function pg_temp.item(p_stage text, p_hours int) returns uuid language plpgsql as $f$ declare i uuid; begin
  execute 'set local session_replication_role = replica';
  insert into public.content_items(title, body, stage, content_format, brand, created_by, scheduled_publish_at) values ('مادة تجربة وهمية', 'نص', p_stage, 'link_post', 'sono', pg_temp.v('a.writer'), now() + make_interval(hours => p_hours)) returning id into i;
  execute 'set local session_replication_role = origin'; return i; end $f$;
create function pg_temp.job(p text, c uuid, p_status text default 'pending', p_hours int default 5) returns uuid language plpgsql as $f$ declare i uuid; begin
  if p = 'meta' then insert into public.meta_publish_jobs(content_id, brand, scheduled_at, publish_facebook, status) values (c, 'sono', now() + make_interval(hours => p_hours), true, p_status) returning id into i;
  elsif p = 'tiktok' then insert into public.tiktok_publish_jobs(content_id, brand, scheduled_at, privacy_level, status) values (c, 'sono', now() + make_interval(hours => p_hours), 'SELF_ONLY', p_status) returning id into i;
  else insert into public.youtube_publish_jobs(content_id, brand, scheduled_at, title, status) values (c, 'sono', now() + make_interval(hours => p_hours), 'تجربة', p_status) returning id into i; end if; return i; end $f$;
create function pg_temp.st(c uuid) returns text language sql as $f$ select (select string_agg(status, ',' order by status) from public.meta_publish_jobs where content_id = c) || ' | ' || (select string_agg(status, ',' order by status) from public.tiktok_publish_jobs where content_id = c) || ' | ' || (select string_agg(status, ',' order by status) from public.youtube_publish_jobs where content_id = c) $f$;
create function pg_temp.edit(c uuid) returns jsonb language sql as $f$ select pg_temp.as_('writer', format('with q as (update public.content_items set body = %L where id = %L returning 1) select to_jsonb(count(*)) from q', 'نص جديد', c)) $f$;
create function pg_temp.full_(p_yt text default 'pending') returns uuid language plpgsql as $f$ declare c uuid := pg_temp.item('scheduled', 5); begin perform pg_temp.job('meta', c), pg_temp.job('tiktok', c), pg_temp.job('youtube', c, p_yt); return c; end $f$;
do $t$
declare x record; u uuid; a uuid; j jsonb; k jsonb; s text; at text := 'people'; c uuid; c2 uuid; i1 uuid; pr uuid; t1 uuid; t2 uuid; t3 uuid; td date := (now() at time zone 'Africa/Cairo')::date; ids uuid[]; n int;
begin
begin
  for x in select * from (values ('boss', 'super_admin', 'مالك تجربة وهمي'), ('writer', 'general_manager', 'مدير تجربة وهمي'), ('doer', 'reception', 'موظف تجربة أول'), ('guest', 'reception', 'موظف تجربة ثان')) q(k, r, nm) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pub-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'pub-' || left(u::text, 8) || '@invalid.test', x.nm, x.r, true) returning id into a;
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;

  at := 'edit'; c := pg_temp.full_(); j := pg_temp.edit(c);
  perform pg_temp.say('an edit takes the three waiting jobs with it', pg_temp.st(c) = 'cancelled | cancelled | cancelled' and (select stage from public.content_items where id = c) = 'final_approval', coalesce(j->>'_error', pg_temp.st(c)));
  c := pg_temp.full_('published'); j := pg_temp.edit(c);
  perform pg_temp.say('YouTube is out and Facebook waits: the edit stops, so nothing goes out twice', j ? '_error' and pg_temp.st(c) = 'pending | pending | published', coalesce(j->>'_error', 'accepted'));
  c := pg_temp.full_('processing'); j := pg_temp.edit(c);
  perform pg_temp.say('a job that has started stops the edit', j ? '_error' and pg_temp.st(c) = 'pending | pending | processing', coalesce(j->>'_error', 'accepted'));
  at := 'one job'; c := pg_temp.full_(); perform pg_temp.job('tiktok', c), pg_temp.job('youtube', c);
  perform pg_temp.say('a new job takes the place of the waiting one', pg_temp.st(c) = 'pending | cancelled,pending | cancelled,pending', pg_temp.st(c));
  update public.youtube_publish_jobs set status = 'processing' where content_id = c and status = 'pending';
  begin perform pg_temp.job('youtube', c); s := 'accepted'; exception when others then s := sqlerrm; end;
  perform pg_temp.say('a running job is not doubled', s like '%يوتيوب%', s);
  c := pg_temp.full_(); update public.tiktok_publish_jobs set status = 'processing', last_attempt_at = now() - interval '3 hours' where content_id = c; perform pg_temp.job('tiktok', c); s := pg_temp.st(c);
  perform pg_temp.say('a job cut off hours ago does not lock the item', s = 'pending | failed,pending | pending', s);
  at := 'claim'; c := pg_temp.item('final_approval', -1); c2 := pg_temp.item('scheduled', -1);
  for x in select unnest(array[c, c2]) i loop perform pg_temp.job('tiktok', x.i, 'pending', -20000), pg_temp.job('youtube', x.i, 'pending', -20000); end loop;   -- the oldest, so they come first
  select array_agg(content_id) into ids from (select content_id from public.claim_due_tiktok_publish_jobs(2) union all select content_id from public.claim_due_youtube_publish_jobs(2)) q;
  perform pg_temp.say('a due job of an item back in approval is not taken; the scheduled one is', not c = any(ids) and (select count(*) from unnest(ids) i where i = c2) = 2, cardinality(ids) || ' taken');
  at := 'past'; c := pg_temp.item('ready_to_publish', 0); s := format('with q as (update public.content_items set stage = %L, scheduled_publish_at = now() - interval %L where id = %L returning 1) select to_jsonb(count(*)) from q', 'scheduled', '2 days', c);
  begin j := pg_temp.as_('writer', s); raise exception using errcode = 'ZZ001'; exception when sqlstate 'ZZ001' then null; end;
  update public.staff_rule_switches set no_past_schedule = true; k := pg_temp.as_('writer', s); update public.staff_rule_switches set no_past_schedule = false;
  perform pg_temp.say('a schedule in the past: accepted as today, refused only when the switch is on', j = '1' and k->>'_error' like '%الميعاد ده فات%', coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'accepted'));

  at := 'tasks'; insert into public.task_projects(title, created_by, manager_id) values ('مشروع تجربة وهمي', pg_temp.v('a.writer'), pg_temp.v('a.writer')) returning id into pr;
  insert into public.task_project_members(project_id, admin_id, role_name) values (pr, pg_temp.v('a.doer'), 'contributor') on conflict do nothing;
  insert into public.tasks(project_id, title, assignee_id, created_by) values (pr, 'مهمة تجربة', pg_temp.v('a.doer'), pg_temp.v('a.writer')) returning id into t1;
  insert into public.tasks(project_id, title, assignee_id, created_by, parent_task_id) values (pr, 'خطوة أولى', pg_temp.v('a.doer'), pg_temp.v('a.writer'), t1) returning id into t2;
  insert into public.tasks(project_id, title, assignee_id, created_by, parent_task_id) values (pr, 'خطوة ثانية', pg_temp.v('a.doer'), pg_temp.v('a.writer'), t1) returning id into t3;
  s := 'select to_jsonb(public.task_submit_work(%L, %L, %L, %L, %L, %L))'; j := pg_temp.as_('doer', format(s, t1, gen_random_uuid(), 'review', 'شغل', '', '[]'));
  update public.tasks set status = 'done' where id = t2; update public.tasks set status = 'cancelled' where id = t3; k := pg_temp.as_('doer', format(s, t1, gen_random_uuid(), 'review', 'شغل', '', '[]'));
  perform pg_temp.say('an open step stops the delivery; a cancelled one does not', j ? '_error' and not k ? '_error' and (select status from public.tasks where id = t1) = 'review', coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'delivered'));
  j := pg_temp.as_('writer', format('select to_jsonb(public.task_review(%L, false, %L)::text)', t1, 'عدّل أول')); update public.task_notifications set read_at = now() where task_id = t1;
  perform pg_temp.as_('doer', format(s, t1, gen_random_uuid(), 'review', 'شغل تاني', '', '[]')); k := pg_temp.as_('writer', format('select to_jsonb(public.task_review(%L, false, %L)::text)', t1, 'عدّل تاني'));
  select count(*) filter (where kind = 'returned' and recipient_id = pg_temp.v('a.doer') and read_at is null) + 10 * count(*) filter (where kind = 'review' and recipient_id = pg_temp.v('a.writer') and read_at is null) into n from public.task_notifications where task_id = t1;
  perform pg_temp.say('the second round of the same day is told to both sides again', n = 11, coalesce(j->>'_error', k->>'_error', 'unread: ' || n));
  at := 'archive'; update public.task_projects set archived_at = now() where id = pr; j := pg_temp.as_('guest', format('select to_jsonb(public.task_restore_project(%L)::text)', pr));
  k := pg_temp.as_('writer', format('select to_jsonb(count(*)) from public.task_archived_projects() where id = %L', pr)); perform pg_temp.as_('writer', format('select to_jsonb(public.task_restore_project(%L)::text)', pr));
  perform pg_temp.say('an archived project is listed for its manager and comes back; a stranger cannot', j ? '_error' and k = '1' and (select archived_at is null from public.task_projects where id = pr), coalesce(j->>'_error', 'accepted') || ' / ' || k::text);

  at := 'shares'; j := pg_temp.as_('boss', format('select to_jsonb(public.performance_set_role_allocations(%L, %L)::text)', pg_temp.v('a.doer'), '[{"role":"reception","allocation_pct":100}]'));
  perform pg_temp.say('the role shares of an employee are saved', not j ? '_error' and (select count(*) from public.performance_role_allocations where admin_id = pg_temp.v('a.doer')) = 1, coalesce(j->>'_error', 'saved'));

  at := 'targets'; insert into public.report_target_approvers(admin_id) values (pg_temp.v('a.boss')); s := 'select public.report_targets_admin(%L, %L)';
  j := jsonb_build_object('month', '2031-03-01', 'metric', 'new_leads', 'admin_id', pg_temp.v('a.doer'));
  perform pg_temp.as_('boss', format(s, 'set', j || '{"target":100}')); k := pg_temp.as_('writer', format(s, 'set', j || '{"target":20}'));
  select string_agg(target::int || ' ' || status, ', ' order by target desc) into s from public.report_targets where admin_id = pg_temp.v('a.doer') and status <> 'rejected';
  perform pg_temp.say('a proposal waits beside the approved target', s = '100 approved, 20 pending', coalesce(k->>'_error', s));
  select id into i1 from public.report_targets where admin_id = pg_temp.v('a.doer') and status = 'pending'; k := pg_temp.as_('boss', format('select public.report_targets_admin(%L, %L)', 'approve', jsonb_build_object('id', i1, 'month', '2031-03-01')));
  select string_agg(target::int || ' ' || status, ', ' order by target desc) into s from public.report_targets where admin_id = pg_temp.v('a.doer') and status <> 'rejected';
  perform pg_temp.say('the owner''s yes puts it in the place of the old one', s = '20 approved', coalesce(k->>'_error', s));

  at := 'login'; j := pg_temp.as_('doer', format('with q as (insert into public.login_sessions(admin_id) values (%L) returning id) select to_jsonb(count(*)) from q', pg_temp.v('a.doer'))); k := pg_temp.as_('guest', 'select to_jsonb(count(*)) from public.login_sessions');
  perform pg_temp.say('a sign-in is recorded and read back by its own person only', j = '1' and k = '0', coalesce(j->>'_error', j::text) || ' / ' || coalesce(k->>'_error', k::text));
exception when others then get stacked diagnostics s = pg_exception_context; perform pg_temp.say('STOPPED at ' || at, false, sqlerrm || ' | ' || left(s, 160)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop policy "own read session" on public.login_sessions;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
update public.report_targets p set status = 'rejected', note = left(p.note || ' (رجوع التحديث)', 300) from public.report_targets a
 where p.status = 'pending' and a.status = 'approved' and a.metric = p.metric and a.period = p.period and a.month is not distinct from p.month and a.branch_id is not distinct from p.branch_id
   and a.admin_id is not distinct from p.admin_id and a.role is not distinct from p.role and a.campaign_code is not distinct from p.campaign_code;
drop index public.report_targets_uq;
create unique index report_targets_uq on public.report_targets (coalesce(month, '0001-01-01'::date), coalesce(branch_id::text, ''), coalesce(admin_id::text, ''), coalesce(role, ''), metric, coalesce(campaign_code, ''), period) where status <> 'rejected';
-- grant-decision: public.report_targets_admin
do $patch$ declare d text := pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure); e record; h text; begin
  if md5(d) not in ('24bf6f3ff5fb8332a40bcff6621c3f2f', '7afd1fa0c622895282392cdb559a3d7b') then raise exception 'نص الدالة public.report_targets_admin على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  for e in select * from (values
      ($a$    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
    if p_action = 'approve' then
      update public.report_targets o set status = 'rejected', note = left(o.note || ' (اتستبدل)', 300) from public.report_targets n
       where n.id = (p_payload->>'id')::uuid and n.status = 'pending' and o.status = 'approved' and o.metric = n.metric and o.period = n.period
         and o.month is not distinct from n.month and o.branch_id is not distinct from n.branch_id and o.admin_id is not distinct from n.admin_id
         and o.role is not distinct from n.role and o.campaign_code is not distinct from n.campaign_code;
    end if;
$a$, $b$    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
$b$),
      ($a$v_me, coalesce(case when jsonb_array_length(v_before) = 1 then v_before->0 else v_before end, '{}'::jsonb), p_payload);$a$, $b$v_me, coalesce(v_before, '{}'::jsonb), p_payload);$b$),
      ($a$where id in (select (e->>'id')::uuid from jsonb_array_elements(v_before) e);$a$, $b$where id = (v_before->>'id')::uuid;$b$),
      ($a$coalesce(v_campaign, '') and (t.status = 'pending' or t.status = 'approved' and v_appr) and t.period = v_period;$a$, $b$coalesce(v_campaign, '') and t.status <> 'rejected' and t.period = v_period;$b$),
      ($a$    -- a proposal replaces a waiting proposal only; the approved target stays in force until the owner approves another (20270104418000)
    select jsonb_agg(to_jsonb(t) order by t.status) into v_before from public.report_targets t
$a$, $b$    select to_jsonb(t) into v_before from public.report_targets t
$b$)) x(a, b) loop
    if (length(d) - length(replace(d, e.a, ''))) <> length(e.a) then raise exception 'سطر التعديل غير موجود مرة واحدة — لم يُرجَع أي شيء'; end if;
    d := replace(d, e.a, e.b);
  end loop;
  execute d;
  h := md5(pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure));
  if h not in ('6f4fc0438613d87d695201ed09fb4078', 'fd2ac975709a4ada09d5d9d206aac7eb') then raise exception 'نص الدالة بعد التعديل مختلف عن المتوقع (%) — لم يُرجَع أي شيء', h; end if;
end $patch$;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.performance_set_role_allocations(uuid,jsonb)') is null or md5(pg_get_functiondef('public.performance_set_role_allocations(uuid,jsonb)'::regprocedure)) <> 'd23fe34f2810ca47e748aec76ca449ae' then raise exception 'نص الدالة public.performance_set_role_allocations على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.performance_set_role_allocations
CREATE OR REPLACE FUNCTION public.performance_set_role_allocations(p_admin uuid, p_allocations jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare x jsonb;total numeric:=0;r text;pct numeric;
begin
  if public.my_admin_id() is null or not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'غير مصرح' using errcode='42501';end if;
  if not exists(select 1 from public.admins where id=p_admin and active) then raise exception 'الموظف غير متاح';end if;
  if coalesce(jsonb_typeof(p_allocations),'null')<>'array' then raise exception 'التوزيع غير صالح';end if;
  if jsonb_array_length(p_allocations)=0 then delete from public.performance_role_allocations where admin_id=p_admin;return;end if;
  for x in select * from jsonb_array_elements(p_allocations) loop
    r:=trim(x->>'role');pct:=(x->>'allocation_pct')::numeric;
    if pct<=0 or pct>100 or not exists(select 1 from public.admins a where a.id=p_admin and a.role=r union all select 1 from public.admin_extra_roles e where e.admin_id=p_admin and e.role=r) then raise exception 'الدور أو النسبة غير صالحين';end if;
    total:=total+pct;
  end loop;
  if abs(total-100)>0.01 then raise exception 'مجموع نسب الأدوار لازم يساوي 100%%';end if;
  delete from public.performance_role_allocations where admin_id=p_admin;
  insert into public.performance_role_allocations(admin_id,role,allocation_pct,set_by)
  select p_admin,x->>'role',(x->>'allocation_pct')::numeric,public.my_admin_id() from jsonb_array_elements(p_allocations) x;
end $function$;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.task_set_status(uuid,text,text)') is null or md5(pg_get_functiondef('public.task_set_status(uuid,text,text)'::regprocedure)) <> 'ddbbbd3f609bd4a62af93c93b79a3cc8' then raise exception 'نص الدالة public.task_set_status على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.task_review(uuid,boolean,text)') is null or md5(pg_get_functiondef('public.task_review(uuid,boolean,text)'::regprocedure)) <> '739a0e3181e59b309b3cc6eea3ad043e' then raise exception 'نص الدالة public.task_review على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.task_submit_work(uuid,uuid,text,text,text,jsonb)') is null or md5(pg_get_functiondef('public.task_submit_work(uuid,uuid,text,text,text,jsonb)'::regprocedure)) <> '9aaa872e5724873ccf241984b68804af' then raise exception 'نص الدالة public.task_submit_work على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.task_set_status
-- grant-decision: public.task_review
-- grant-decision: public.task_submit_work
CREATE OR REPLACE FUNCTION public.task_set_status(p_task_id uuid, p_status text, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_task public.tasks%rowtype; v_actor uuid:=public.my_admin_id();
begin
  if p_status = 'cancelled' then perform public.task_cancel(p_task_id, p_note); return; end if;
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';end if;
  select * into v_task from public.tasks where id=p_task_id for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.assignee_id<>v_actor then
    raise exception 'Only the assignee can update this task';
  end if;
  if v_task.status = 'cancelled' then raise exception 'المهمة ملغاة — اطلب من مدير المشروع يفتحها تاني'; end if;
  if p_status not in ('in_progress','review','blocked') then raise exception 'Invalid employee status'; end if;
  if length(trim(coalesce(p_note,'')))=0 then raise exception 'Write a short work update first'; end if;
  update public.tasks set status=p_status, return_note=null, updated_at=now() where id=p_task_id;
  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
    values(p_task_id,v_actor,trim(p_note),v_task.status,p_status);
  insert into public.task_notifications(recipient_id,task_id,kind,message)
    select recipients.admin_id,p_task_id,case when p_status='review' then 'review' else 'status' end,
           case when p_status='review' then 'المهمة جاهزة للمراجعة: ' else 'تم تحديث حالة المهمة: ' end||v_task.title
    from (
      select p.manager_id as admin_id from public.task_projects p where p.id=v_task.project_id
      union
      select m.admin_id from public.task_project_members m where m.project_id=v_task.project_id and m.role_name='manager'
    ) recipients where recipients.admin_id<>v_actor
    on conflict do nothing;
end $function$;
CREATE OR REPLACE FUNCTION public.task_review(p_task_id uuid, p_approve boolean, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_task public.tasks%rowtype;
  v_status text;
  v_note text := trim(coalesce(p_note,''));
  v_direct boolean;
begin
  if not public.finance_module_allowed('tasks','update') then
    raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';
  end if;

  select * into v_task
  from public.tasks
  where id=p_task_id
  for update;

  if not found or not public.task_can_manage_project(v_task.project_id) then
    raise exception 'Not allowed to review this task';
  end if;

  v_direct := p_approve and v_task.status in ('todo','in_progress','blocked');

  if not (
    v_task.status='review'
    or (p_approve and v_task.status='revision')
    or v_direct
    or (not p_approve and v_task.status='revision')
  ) then
    raise exception 'المهمة مش مستنية مراجعة (حالتها الحالية: %)', v_task.status;
  end if;

  if v_direct and length(v_note)=0 then
    raise exception 'اكتب سبب الاعتماد المباشر (الموظف ماسلّمش المهمة رسميًا)';
  end if;

  if not p_approve and length(v_note)=0 then
    raise exception 'A return note is required';
  end if;

  if not p_approve
     and v_task.status='revision'
     and v_note=trim(coalesce(v_task.return_note,'')) then
    return;
  end if;

  v_status := case when p_approve then 'done' else 'revision' end;

  update public.tasks
  set status=v_status,
      return_note=case when p_approve then null else v_note end,
      completed_at=case when p_approve then now() else null end,
      updated_at=now()
  where id=p_task_id;

  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
  values(
    p_task_id,
    public.my_admin_id(),
    case
      when v_direct then 'اعتماد مباشر من المدير: '||v_note
      when p_approve then coalesce(nullif(v_note,''),'تم اعتماد المهمة')
      when v_task.status='revision' then 'تحديث طلب التعديل: '||v_note
      else 'إعادة للتعديل: '||v_note
    end,
    v_task.status,
    v_status
  );

  if not p_approve and v_task.status='revision' then
    insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(v_task.assignee_id,p_task_id,'returned','تم تحديث طلب التعديل: '||v_task.title)
    on conflict (recipient_id,task_id,kind,reference_date)
    do update set
      message=excluded.message,
      created_at=now(),
      read_at=null;
  else
    insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(
      v_task.assignee_id,
      p_task_id,
      case when p_approve then 'status' else 'returned' end,
      case when p_approve then 'تم اعتماد المهمة: ' else 'أُعيدت المهمة للتعديل: ' end||v_task.title
    )
    on conflict do nothing;
  end if;
end
$function$;
CREATE OR REPLACE FUNCTION public.task_submit_work(p_task_id uuid, p_request_id uuid, p_status text, p_body text, p_link text, p_attachments jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=public.my_admin_id();task public.tasks%rowtype;prior public.task_work_results%rowtype;item jsonb;result_id uuid;
 body text:=trim(coalesce(p_body,''));link text:=trim(coalesce(p_link,''));atts jsonb:=coalesce(p_attachments,'[]'::jsonb);summary text;
begin
 if auth.uid() is null or actor is null or not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية تحديث المهام';end if;
 select * into task from public.tasks where id=p_task_id for update;
 if not found or task.assignee_id is distinct from actor or not public.task_can_access(p_task_id) then raise exception 'المهمة غير مسندة إليك';end if;
 if p_request_id is null or p_status is null or p_status not in ('in_progress','review') then raise exception 'طلب التسليم غير صالح';end if;
 -- Retry a committed result without repeating updates, notifications, files, or first-delivery timing.
 select * into prior from public.task_work_results where author_id=actor and request_id=p_request_id;
 if found then
  if prior.task_id<>p_task_id or prior.status<>p_status or prior.body<>body or prior.link<>link or prior.attachments<>atts then raise exception 'مفتاح التسليم مستخدم لنتيجة أخرى';end if;
  return prior.id;
 end if;
 if task.status in ('done','review') then raise exception 'المهمة مكتملة أو بانتظار المراجعة';end if;
 if length(body)>50000 or length(link)>2000 or jsonb_typeof(atts)<>'array' or jsonb_array_length(atts)>10 then raise exception 'راجع طول النص والرابط وعدد الملفات';end if;
 if body='' and link='' and jsonb_array_length(atts)=0 then raise exception 'اكتب شغلك أو أضف ملفًا أو رابطًا';end if;
 if link<>'' and link !~ '^https?://[^[:space:]]+$' then raise exception 'رابط الشغل غير صالح';end if;
 for item in select * from jsonb_array_elements(atts) loop
  if jsonb_typeof(item)<>'object' or coalesce(item->>'url','') !~ '^https://(drive|docs)[.]google[.]com/[^[:space:]]+$'
     or length(trim(coalesce(item->>'name','')))=0 or length(item->>'name')>200
     or coalesce(item->>'size','') !~ '^[0-9]{1,8}$' or (item->>'size')::bigint>10485760 then
   raise exception 'بيانات المرفق غير صالحة';
  end if;
 end loop;
 if p_status='review' and exists(select 1 from public.tasks where parent_task_id=p_task_id and status<>'done') then raise exception 'سلّم المراحل وانتظر اعتمادها قبل تسليم المهمة الرئيسية';end if;
 insert into public.task_work_results(task_id,author_id,request_id,body,link,attachments,status)
 values(p_task_id,actor,p_request_id,body,link,atts,p_status) returning id into result_id;
 summary:=case when p_status='review' then 'تسليم الشغل للمدير' else 'حفظ تقدم العمل' end||E'\n'||left(coalesce(nullif(body,''),'تم إرفاق نتيجة العمل'),1600)
  ||case when link<>'' then E'\nرابط الشغل داخل نتائج المهمة.' else '' end
  ||case when jsonb_array_length(atts)>0 then E'\nالمرفقات داخل نتائج المهمة: '||jsonb_array_length(atts)::text else '' end;
 perform public.task_set_status(p_task_id,p_status,summary);
 return result_id;
end$function$;
drop function public.task_restore_project(uuid);
drop function public.task_archived_projects();
drop function public.task_can_restore_project(uuid);
-- <<< rollback <<<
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
select pg_temp.say('the rollbacks give back every function and grant, letter for letter', not exists ((select * from _defs except select * from pg_temp.defs()) union all (select * from pg_temp.defs() except select * from _defs)), (select count(*) || ' functions' from _defs));
select lpad(n::text, 2, '0') as n, case when ok then 'PASS' else 'FAIL' end as result, step, detail from _r order by _r.n;
rollback;
