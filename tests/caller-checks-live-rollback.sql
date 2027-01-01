-- LIVE DRY-RUN of 20261224000000_caller_checks.sql — everything ROLLS BACK. As postgres. No names, no amounts printed. Every row must be ok = true
-- (row «sweep» is for reading: stable functions that still answer an account with no staff row; compare with the portal functions).
begin;
create temp table _c(name text, q text) on commit drop;
insert into _c values
  ('leads_activity_manager', $q$select public.leads_activity_manager()$q$),
  ('leads_activity_report', $q$select public.leads_activity_report()$q$),
  ('leads_activity_feed', $q$select public.leads_activity_feed(null::uuid,null::date,null::date,5)$q$),
  ('staff_kpis', $q$select count(*) from public.staff_kpis(now()-interval '30 days',now())$q$),
  ('meta_job_retry', $q$select public.meta_job_retry(gen_random_uuid())$q$),
  ('ai_clip_cancel', $q$select public.ai_clip_cancel(gen_random_uuid())$q$),
  ('ai_clip_request', $q$select public.ai_clip_request(gen_random_uuid()) is not null$q$),
  ('claude_alerts_data', $q$select public.claude_alerts_data(65)$q$),
  ('claude_daily_brief_data', $q$select public.claude_daily_brief_data()$q$),
  ('weekly_marketing_report_data', $q$select public.weekly_marketing_report_data(7)$q$),
  ('content_performance', $q$select count(*) from public.content_performance(60)$q$),
  ('automation_recent_media', $q$select count(*) from public.automation_recent_media('sono',5)$q$),
  ('ads_limits_status', $q$select count(*) from public.ads_limits_status()$q$),
  ('ads_actual_limits_status', $q$select count(*) from public.ads_actual_limits_status()$q$),
  ('operations_agent_brief', $q$select public.operations_agent_brief(gen_random_uuid())$q$),
  ('refresh_overdue_followups', $q$select public.refresh_overdue_followups()$q$);
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _who(who text, uid uuid) on commit drop;
insert into _who select role, (array_agg(user_id order by id))[1] from public.admins where active and user_id is not null group by role;
insert into _who values ('no-staff', gen_random_uuid());
-- run one call as a signed-in account and undo whatever it did; returns a hash of the answer, or the refusal
create function pg_temp.probe(p_uid uuid, p_q text) returns text language plpgsql as $f$
declare v text;
begin
  begin
    perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    execute 'select md5(coalesce((' || p_q || ')::text, ''<null>''))' into v;
    raise exception using errcode = 'P0099', message = v;
  exception when sqlstate 'P0099' then return 'ok:' || sqlerrm;
    when others then return 'err:' || sqlstate || ':' || md5(sqlerrm);
  end;
end $f$;
create temp table _before on commit drop as select c.name, w.who, pg_temp.probe(w.uid, c.q) a from _c c cross join _who w where w.who <> 'no-staff';
set local lock_timeout = '5s';
-- >>> body >>>
do $$ declare x text[]; begin
  foreach x slice 1 in array array[
    array['public.leads_activity_report(date,date)','db80b4306c'],
    array['public.leads_activity_feed(uuid,date,date,integer)','9db6d03776'],
    array['public.staff_kpis(timestamptz,timestamptz)','11caed717f'],
    array['public.meta_job_retry(uuid)','21ebd9c5dc'],
    array['public.ai_clip_cancel(uuid)','7e763e1870'],
    array['public.ai_clip_request(uuid,text)','074a4525d3'],
    array['public.claude_alerts_data(integer)','89a1275b60'],
    array['public.claude_daily_brief_data()','ea614a4a75'],
    array['public.weekly_marketing_report_data(integer)','9e70611169'],
    array['public.content_performance(integer)','7867cd0991'],
    array['public.automation_recent_media(text,integer)','fee0668b51'],
    array['public.ads_limits_status()','05d1dcf775'],
    array['public.ads_actual_limits_status()','3f69a2db8e'],
    array['public.operations_agent_brief(uuid)','f2d2fded76'],
    array['public.refresh_overdue_followups()','d36c79e3d7'],
    array['public.leads_activity_manager()','1ff4e5fb84']
  ] loop
    if (select left(md5(p.prosrc), 10) from pg_proc p where p.oid = to_regprocedure(x[1])) is distinct from x[2] then
      raise exception 'the live definition of % is not the one this migration was written from', x[1];
    end if;
  end loop;
end $$;

-- a request from a browser / app key is a client; cron, direct SQL and service_role are the server
create or replace function public.is_server_caller() returns boolean language sql stable set search_path = pg_catalog, public as $$
  select coalesce(auth.role(), '') not in ('authenticated', 'anon') $$;

create or replace function public.require_staff_caller() returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.is_server_caller() then return; end if;
  if exists (select 1 from public.admins a where a.user_id = auth.uid() and a.active) then return; end if;
  raise exception 'غير مصرح' using errcode = '42501';
end $$;
revoke all on function public.is_server_caller() from public, anon;
revoke all on function public.require_staff_caller() from public, anon;
grant execute on function public.is_server_caller() to authenticated, service_role;
grant execute on function public.require_staff_caller() to authenticated, service_role;

set local check_function_bodies = off;

create or replace function public.leads_activity_manager() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(public.is_super() or public.my_role() = 'general_manager'
      or exists (select 1 from public.admin_extra_roles x where x.admin_id = public.my_admin_id() and x.role in ('super_admin', 'general_manager')), false) or public.is_server_caller() $$;

create or replace function public.leads_activity_report(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f timestamptz; t timestamptz;
begin
  perform public.require_staff_caller();
  if not public.leads_activity_manager() then raise exception 'تقرير حركة الليدز للمدير العام والسوبر أدمن بس' using errcode = '42501'; end if;
  f := coalesce(p_from, ((now() at time zone 'Africa/Cairo')::date - 30))::timestamp at time zone 'Africa/Cairo';
  t := (coalesce(p_to, (now() at time zone 'Africa/Cairo')::date) + 1)::timestamp at time zone 'Africa/Cairo';
  return jsonb_build_object('from', f, 'to', t, 'rows', coalesce((
    select jsonb_agg(r order by (r->>'total')::int desc) from (
      select jsonb_build_object('admin_id', e.admin_id,
        'name', coalesce((select coalesce(nullif(btrim(to_jsonb(a)->>'name'), ''), to_jsonb(a)->>'email') from public.admins a where a.id = e.admin_id), 'غير معروف / تلقائي'),
        'has_grant', coalesce((select a.has_leads_archive_access from public.admins a where a.id = e.admin_id), false),
        'status', count(*) filter (where e.action = 'status'), 'booking', count(*) filter (where e.action = 'booking'),
        'attempt', count(*) filter (where e.action = 'attempt'), 'field_edit', count(*) filter (where e.action = 'field_edit'),
        'assignment', count(*) filter (where e.action = 'assignment'), 'invoice', count(*) filter (where e.action = 'invoice'),
        'complete_missing_data', count(*) filter (where e.action = 'complete_missing_data'),
        'delete', count(*) filter (where e.action = 'delete'), 'export', count(*) filter (where e.action = 'export'),
        'total', count(*), 'last_at', max(e.at)) r
      from public.leads_activity_events(f, t) e group by e.admin_id) x), '[]'::jsonb));
end $$;

create or replace function public.leads_activity_feed(p_admin uuid, p_from date default null, p_to date default null, p_limit integer default 200) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f timestamptz; t timestamptz;
begin
  perform public.require_staff_caller();
  if not public.leads_activity_manager() then raise exception 'تقرير حركة الليدز للمدير العام والسوبر أدمن بس' using errcode = '42501'; end if;
  f := coalesce(p_from, ((now() at time zone 'Africa/Cairo')::date - 30))::timestamp at time zone 'Africa/Cairo';
  t := (coalesce(p_to, (now() at time zone 'Africa/Cairo')::date) + 1)::timestamp at time zone 'Africa/Cairo';
  return coalesce((select jsonb_agg(jsonb_build_object('at', e.at, 'action', e.action, 'lead_id', e.lead_id, 'detail', e.detail,
      'customer_name', (select l.customer_name from public.leads l where l.id = e.lead_id)) order by e.at desc)
    from (select * from public.leads_activity_events(f, t) x where x.admin_id is not distinct from p_admin and public.lead_row_in_scope(x.lead_id) order by x.at desc
          limit least(greatest(coalesce(p_limit, 200), 1), 1000)) e), '[]'::jsonb);
end $$;

CREATE OR REPLACE FUNCTION public.staff_kpis(p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS TABLE(admin_id uuid, admin_name text, admin_role text, kpi text, value numeric, sample integer, target numeric, weight numeric, score numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_days numeric;
begin
  perform public.require_staff_caller();
  if not public.is_server_caller() and coalesce(public.my_role(), '') not in ('super_admin','general_manager') then raise exception 'غير مصرح'; end if;
  v_days := greatest(1, extract(epoch from (p_to - p_from)) / 86400.0);
  return query
  with ci as (
    select c.id, c.created_by, c.assigned_designer, c.created_at,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='initial_approval') as t_init,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='in_design') as t_design,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='final_approval') as t_final,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='ready_to_publish') as t_ready,
      exists(select 1 from public.activity_log a where a.content_id = c.id and a.to_stage = 'needs_revision') as had_rev
    from public.content_items c
  ),
  decisions as (
    select a.actor_id, a.created_at, a.from_stage, a.action,
           a.created_at - lag(a.created_at) over (partition by a.content_id order by a.created_at) as gap
    from public.activity_log a
  ),
  perf as (
    select c.created_by, cp.published_at,
           cp.engagement::numeric / nullif(avg(cp.engagement) over (partition by cp.brand), 0) as ratio
    from public.content_performance(120) cp join public.content_items c on c.id = cp.content_id
  ),
  fc as (
    select distinct on (l.id) l.id, l.received_at, s.changed_by, s.changed_at
    from public.leads l join public.lead_status_log s on s.lead_id = l.id and s.changed_at >= l.received_at
    where l.received_at >= p_from and l.received_at < p_to and s.changed_by is not null
    order by l.id, s.changed_at
  ),
  m(who, k, val, n) as (
    select created_by, 'content_created', count(*)::numeric, count(*)::int from ci where created_at >= p_from and created_at < p_to and created_by is not null group by created_by
    union all select created_by, 'first_pass_rate', 100*avg((not had_rev)::int), count(*)::int from ci where created_at >= p_from and created_at < p_to and t_ready is not null and created_by is not null group by created_by
    union all select created_by, 'idea_to_approval_hours', avg(extract(epoch from (t_ready - t_init))/3600), count(*)::int from ci where t_init >= p_from and t_init < p_to and t_ready >= t_init and created_by is not null group by created_by
    union all select created_by, 'post_engagement_ratio', avg(ratio), count(*)::int from perf where published_at >= p_from and published_at < p_to and ratio is not null and created_by is not null group by created_by
    union all select assigned_designer, 'designs_delivered', count(*)::numeric, count(*)::int from ci where t_final >= p_from and t_final < p_to and assigned_designer is not null group by assigned_designer
    union all select assigned_designer, 'design_turnaround_hours', avg(extract(epoch from (t_final - t_design))/3600), count(*)::int from ci where t_final >= p_from and t_final < p_to and t_design is not null and t_final >= t_design and assigned_designer is not null group by assigned_designer
    union all select assigned_designer, 'design_first_pass_rate', 100*avg((not had_rev)::int), count(*)::int from ci where t_final >= p_from and t_final < p_to and assigned_designer is not null group by assigned_designer
    union all select actor_id, 'approval_response_hours', avg(extract(epoch from gap)/3600), count(*)::int from decisions where gap is not null and created_at >= p_from and created_at < p_to and from_stage in ('initial_approval','final_approval') and (action in ('اعتماد نهائي','اعتماد','طلب تعديل') or action like 'اعتماد أولي%') and actor_id is not null group by actor_id
    union all select actor_id, 'approvals_done', count(*)::numeric, count(*)::int from decisions where created_at >= p_from and created_at < p_to and from_stage in ('initial_approval','final_approval') and (action in ('اعتماد نهائي','اعتماد','طلب تعديل') or action like 'اعتماد أولي%') and actor_id is not null group by actor_id
    union all select employee_id, 'lead_attempts', count(*)::numeric, count(*)::int from public.lead_attempts where attempt_date >= p_from and attempt_date < p_to and employee_id is not null group by employee_id
    union all select changed_by, 'lead_first_contact_minutes', avg(extract(epoch from (changed_at - received_at))/60), count(*)::int from fc group by changed_by
    union all select booked_by, 'bookings_made', count(*)::numeric, count(*)::int from public.leads where booked_by is not null and booking_date >= p_from::date and booking_date < p_to::date group by booked_by
    union all select assignee_id, 'tasks_on_time_rate', 100*avg((completed_at <= due_at)::int), count(*)::int from public.tasks where status = 'done' and completed_at >= p_from and completed_at < p_to and due_at is not null group by assignee_id
    union all select assignee_id, 'tasks_overdue_now', (count(*) filter (where due_at < now()))::numeric, count(*)::int from public.tasks where status not in ('done','cancelled') and assignee_id is not null group by assignee_id
    union all select k.admin_id, 'nursing_attendance_penalty', sum(k.points), count(*)::int from clinic_reception.nursing_day_kpi k where k.day >= (p_from at time zone 'Africa/Cairo')::date and k.day <= (p_to at time zone 'Africa/Cairo')::date group by k.admin_id
  )
  select a.id, a.name, a.role, d.kpi, mm.val, coalesce(mm.n, 0),
         round(t.target * case when d.scales then v_days/30 else 1 end, 1), t.weight,
         case when mm.val is null or coalesce(mm.n, 0) < d.min_sample then null
              when d.direction = 'higher' then least(100, round(100 * mm.val / nullif(t.target * case when d.scales then v_days/30 else 1 end, 0), 1))
              else case when mm.val <= t.target then 100 else least(100, round(100 * t.target / nullif(mm.val, 0), 1)) end end
    from public.admins a
    join public.kpi_targets t on t.role = a.role
    join public.kpi_defs d on d.kpi = t.kpi
    left join m mm on mm.who = a.id and mm.k = d.kpi
   where a.active
   order by a.name, d.sort_order;
end $function$;

CREATE OR REPLACE FUNCTION public.meta_job_retry(p_job uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  perform public.require_staff_caller();
  if not public.is_server_caller() and coalesce(public.my_role(), '') not in ('page_manager','approver','general_manager','super_admin') then raise exception 'ليس لديك صلاحية'; end if;
  -- لو انستجرام ماخلصش ينشر فعليًا (instagram_media_id لسه فاضي)، لازم نمسح
  -- instagram_container_id القديم عند إعادة المحاولة — لو الـcontainer القديم
  -- رجع "ERROR" من ميتا، فضل كده للأبد ومش هيتحول لـ"FINISHED" أبدًا مهما
  -- اتعاد السؤال عليه، فكانت إعادة المحاولة بتفشل فورًا بنفس الخطأ القديم من
  -- غير ما تحاول ترفع فيديو/container جديد خالص.
  update public.meta_publish_jobs set
    status = 'pending',
    scheduled_at = now(),
    attempt_count = 0,
    story_attempts = 0,
    instagram_container_id = case when instagram_media_id is null then null else instagram_container_id end
   where id = p_job and (status in ('failed','partial') or (status = 'published' and story_error is not null));
  get diagnostics n = row_count;
  if n = 0 then raise exception 'المنشور ده مش محتاج إعادة محاولة'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.ai_clip_cancel(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public.require_staff_caller();
  if not public.is_server_caller() and coalesce(public.my_role(), '') not in ('super_admin','general_manager','designer') then raise exception 'Not allowed'; end if;
  update public.ai_clip_jobs set status = 'cancelled', updated_at = now() where id = p_id and status = 'queued';
end $function$;

CREATE OR REPLACE FUNCTION public.ai_clip_request(p_content_id uuid, p_prompt text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_s public.ai_clip_settings%rowtype; v_id uuid; v_title text;
begin
  perform public.require_staff_caller();
  if not public.is_server_caller() and coalesce(public.my_role(), '') not in ('super_admin','general_manager','designer') then raise exception 'Not allowed'; end if;
  select * into v_s from public.ai_clip_settings limit 1;
  if not v_s.enabled then raise exception 'توليد اللقطات متوقف من الإعدادات'; end if;
  if (select count(*) from public.ai_clip_jobs where status in ('queued','submitted') and requested_by = public.my_admin_id()) >= 3 then
    raise exception 'عندك 3 لقطات قيد التوليد بالفعل، استنى لما تخلص';
  end if;
  select title into v_title from public.content_items where id = p_content_id;
  insert into public.ai_clip_jobs(content_id, title, source, prompt, model, seconds, requested_by)
    values (p_content_id, coalesce(v_title, ''), 'manual', nullif(trim(coalesce(p_prompt, '')), ''), v_s.default_model, v_s.clip_seconds, public.my_admin_id())
    returning id into v_id;
  return v_id;
end $function$;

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

CREATE OR REPLACE FUNCTION public.claude_daily_brief_data()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  projects uuid[];
  r jsonb := '{}'::jsonb;
  v jsonb;
begin
  perform public.require_staff_caller();
  select coalesce(array_agg(p.id), '{}') into projects from public.task_projects p
   where p.archived_at is null and (p.manager_id = claude
     or exists (select 1 from public.task_project_members m where m.project_id = p.id and m.admin_id = claude and m.role_name = 'manager'));

  select jsonb_build_object(
    'projects_managed', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'title', p.title)), '[]') from public.task_projects p where p.id = any(projects)),
    'overdue', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, t.status, t.due_at, greatest(0, floor(extract(epoch from (now() - t.due_at)) / 86400))::int as days_late
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status not in ('done','cancelled') and t.due_at is not null and t.due_at < now()
         order by t.due_at limit 15) x),
    'waiting_review', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 3600)::int as waiting_hours
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'review' and t.assignee_id is distinct from claude
         order by t.updated_at limit 20) x),
    'my_tasks_waiting_review', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status = 'review' and t.assignee_id = claude),
    'blocked', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 86400)::int as days
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'blocked' order by t.updated_at limit 10) x),
    'stale_revision', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 86400)::int as days
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'revision' and t.updated_at < now() - interval '3 days' order by t.updated_at limit 10) x),
    'due_next_48h', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status not in ('done','cancelled') and t.due_at >= now() and t.due_at < now() + interval '48 hours'),
    'not_started', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status = 'todo' and t.created_at < now() - interval '2 days'),
    'open_total', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status not in ('done','cancelled'))
  ) into v;
  r := r || jsonb_build_object('tasks', v);

  select jsonb_build_object(
    'waiting_approval_48h', (select coalesce(jsonb_agg(x), '[]') from (
        select c.id, left(c.title, 80) as title, c.brand, c.stage, round(extract(epoch from (now() - c.updated_at)) / 3600)::int as hours
          from public.content_items c where c.stage in ('initial_approval', 'final_approval') and c.updated_at < now() - interval '48 hours'
         order by c.updated_at limit 15) x),
    'needs_revision', (select count(*) from public.content_items c where c.stage = 'needs_revision'),
    'needs_revision_over_24h', (select count(*) from public.content_items c where c.stage = 'needs_revision' and c.updated_at < now() - interval '24 hours'),
    'scheduled_next_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select c.brand, c.content_format, count(*) as n from public.content_items c
         where c.stage = 'scheduled' and c.scheduled_publish_at >= now() and c.scheduled_publish_at < now() + interval '24 hours' group by 1, 2) x),
    'meta_failed_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, left(coalesce(c.title, ''), 70) as title, j.updated_at
          from public.meta_publish_jobs j left join public.content_items c on c.id = j.content_id
         where j.status not in ('pending', 'processing', 'published', 'cancelled') and j.updated_at > now() - interval '24 hours'
         order by j.updated_at desc limit 10) x),
    'meta_stuck_processing', (select count(*) from public.meta_publish_jobs j where j.status = 'processing' and coalesce(j.last_attempt_at, j.updated_at) < now() - interval '2 hours'),
    'tiktok_failed_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, j.updated_at
          from public.tiktok_publish_jobs j where j.status in ('failed', 'partial') and j.updated_at > now() - interval '24 hours' order by j.updated_at desc limit 10) x)
  ) into v;
  r := r || jsonb_build_object('content', v);

  select coalesce(jsonb_object_agg(brand, jsonb_build_object(
      'posts_7d', posts, 'posts_prev', posts_prev, 'reach_7d', reach, 'reach_prev', reach_prev,
      'interactions_7d', inter, 'interactions_prev', inter_prev,
      'reach_drop_over_30pct', (reach_prev > 0 and reach < reach_prev * 0.7))), '{}'::jsonb) into v
  from (
    select pi.brand,
      count(*) filter (where pi.published_at >= now() - interval '7 days') as posts,
      count(*) filter (where pi.published_at < now() - interval '7 days') as posts_prev,
      coalesce(sum(coalesce(pi.fb_reach, 0) + coalesce(pi.ig_reach, 0)) filter (where pi.published_at >= now() - interval '7 days'), 0) as reach,
      coalesce(sum(coalesce(pi.fb_reach, 0) + coalesce(pi.ig_reach, 0)) filter (where pi.published_at < now() - interval '7 days'), 0) as reach_prev,
      coalesce(sum(coalesce(pi.fb_reactions, 0) + coalesce(pi.fb_comments, 0) + coalesce(pi.fb_shares, 0) + coalesce(pi.ig_interactions, 0)) filter (where pi.published_at >= now() - interval '7 days'), 0) as inter,
      coalesce(sum(coalesce(pi.fb_reactions, 0) + coalesce(pi.fb_comments, 0) + coalesce(pi.fb_shares, 0) + coalesce(pi.ig_interactions, 0)) filter (where pi.published_at < now() - interval '7 days'), 0) as inter_prev
    from public.post_insights pi where pi.published_at >= now() - interval '14 days' group by pi.brand) z;
  r := r || jsonb_build_object('performance', v);

  select jsonb_build_object(
    'comments_24h_by_status', (select coalesce(jsonb_object_agg(status, n), '{}') from (select sc.status, count(*) as n from public.social_comments sc where sc.updated_at > now() - interval '24 hours' group by 1) x),
    'comments_failed', (select count(*) from public.social_comments sc where sc.status = 'failed'),
    'comments_waiting', (select count(*) from public.social_comments sc where sc.status in ('new', 'drafted')),
    'comments_alerts_open', (select count(*) from public.social_comments sc where sc.alert and sc.alert_resolved_at is null),
    'comments_alert_samples', (select coalesce(jsonb_agg(x), '[]') from (
        select sc.id, sc.brand, sc.category, left(sc.message, 160) as message, sc.commented_at from public.social_comments sc
         where sc.alert and sc.alert_resolved_at is null order by sc.commented_at desc nulls last limit 5) x),
    'messages_new', (select count(*) from public.social_messages sm where sm.status = 'new'),
    'messages_alerts_open', (select count(*) from public.social_messages sm where sm.alert and sm.alert_resolved_at is null),
    'approved_templates_active', (select count(*) from public.social_reply_templates where active),
    'autopilot', (select value from public.social_settings where key = 'autopilot')
  ) into v;
  r := r || jsonb_build_object('audience', v);

  select jsonb_build_object(
    'plans_pending_approval', (select count(*) from public.media_buyer_plans where status = 'pending_approval'),
    'plans_live_or_approved', (select count(*) from public.media_buyer_plans where status in ('approved', 'executing', 'live')),
    'actions_proposed', (select count(*) from public.media_buyer_actions where status = 'proposed'),
    'limits_configured', (select count(*) from public.ads_spend_limits where active),
    'limits', (select coalesce(jsonb_agg(to_jsonb(s)), '[]') from public.ads_limits_status() s)
  ) into v;
  r := r || jsonb_build_object('ads', v);

  select jsonb_build_object(
    'pending_requests', (select count(*) from public.claude_task_requests where status in ('pending', 'working')),
    'capabilities', (select coalesce(jsonb_agg(jsonb_build_object('key', k.key, 'label', k.label, 'enabled', k.enabled, 'daily_limit', k.daily_limit,
        'used_today', (select count(*) from public.claude_action_log l where l.action = k.key and (l.at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))), '[]')
      from public.claude_capabilities k)
  ) into v;
  r := r || jsonb_build_object('claude', v);

  return r || jsonb_build_object('generated_at_cairo', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'));
end $function$;

CREATE OR REPLACE FUNCTION public.weekly_marketing_report_data(p_days integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_to timestamptz := now();
  v_from timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days,7), 31)));
  v_prev timestamptz := now() - make_interval(days => 2*greatest(1, least(coalesce(p_days,7), 31)));
  v_pub jsonb; v_totals jsonb; v_prev_totals jsonb; v_top jsonb; v_low jsonb; v_fmt jsonb; v_hours jsonb;
  v_sched jsonb; v_ads jsonb; v_leads jsonb; v_msgs jsonb; v_tasks jsonb; v_pending jsonb; v_followers jsonb;
begin
  perform public.require_staff_caller();
  -- المحتوى المنشور في الفترة (+ الروابط والأرقام)
  select coalesce(jsonb_agg(x order by x->>'published_at' desc), '[]'::jsonb) into v_pub from (
    select jsonb_build_object('id', c.id, 'title', c.title, 'brand', c.brand, 'format', c.content_format, 'published_at', c.published_at,
      'by_claude', c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c', 'url', coalesce(j.facebook_permalink, j.instagram_permalink, c.published_url),
      'fb_url', j.facebook_permalink, 'ig_url', j.instagram_permalink,
      'reach', coalesce(i.fb_reach,0) + coalesce(i.ig_reach,0), 'views', coalesce(i.fb_views,0) + coalesce(i.ig_views,0),
      'reactions', coalesce(i.fb_reactions,0) + coalesce(i.ig_likes,0), 'comments', coalesce(i.fb_comments,0) + coalesce(i.ig_comments,0),
      'shares', coalesce(i.fb_shares,0) + coalesce(i.ig_shares,0), 'saves', coalesce(i.ig_saves,0),
      'interactions', coalesce(i.fb_reactions,0)+coalesce(i.fb_comments,0)+coalesce(i.fb_shares,0)+coalesce(i.ig_interactions,0)) x
    from public.content_items c
    left join public.post_insights i on i.content_id = c.id
    left join lateral (select facebook_permalink, instagram_permalink from public.meta_publish_jobs where content_id = c.id and status = 'published' order by published_at desc nulls last limit 1) j on true
    where c.stage = 'published' and c.published_at >= v_from and c.published_at <= v_to
  ) s;

  select jsonb_build_object('posts', count(*), 'reach', coalesce(sum(coalesce(i.fb_reach,0)+coalesce(i.ig_reach,0)),0),
      'interactions', coalesce(sum(coalesce(i.fb_reactions,0)+coalesce(i.fb_comments,0)+coalesce(i.fb_shares,0)+coalesce(i.ig_interactions,0)),0),
      'claude_posts', count(*) filter (where c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'),
      'staff_posts', count(*) filter (where c.created_by <> 'a0fbdfee-d147-4282-b988-186a9ae3e88c'))
    into v_totals
    from public.content_items c left join public.post_insights i on i.content_id = c.id
   where c.stage = 'published' and c.published_at >= v_from and c.published_at <= v_to;
  select jsonb_build_object('posts', count(*), 'reach', coalesce(sum(coalesce(i.fb_reach,0)+coalesce(i.ig_reach,0)),0),
      'interactions', coalesce(sum(coalesce(i.fb_reactions,0)+coalesce(i.fb_comments,0)+coalesce(i.fb_shares,0)+coalesce(i.ig_interactions,0)),0))
    into v_prev_totals
    from public.content_items c left join public.post_insights i on i.content_id = c.id
   where c.stage = 'published' and c.published_at >= v_prev and c.published_at < v_from;

  -- أفضل وأضعف 3 منشورات بالتفاعل
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_top from (select e as x from jsonb_array_elements(v_pub) e order by (e->>'interactions')::int desc limit 3) s;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_low from (select e as x from jsonb_array_elements(v_pub) e where (e->>'reach')::int > 0 order by (e->>'interactions')::numeric / nullif((e->>'reach')::numeric,0) asc nulls last limit 3) s;

  -- أداء كل نوع محتوى + أفضل ساعات النشر (توقيت القاهرة)
  select coalesce(jsonb_agg(jsonb_build_object('format', f, 'posts', n, 'avg_reach', round(r), 'avg_interactions', round(it)) order by it desc), '[]'::jsonb) into v_fmt from (
    select e->>'format' f, count(*) n, avg((e->>'reach')::numeric) r, avg((e->>'interactions')::numeric) it from jsonb_array_elements(v_pub) e group by 1) s;
  select coalesce(jsonb_agg(jsonb_build_object('hour', h, 'posts', n, 'avg_interactions', round(it)) order by it desc), '[]'::jsonb) into v_hours from (
    select extract(hour from (e->>'published_at')::timestamptz at time zone 'Africa/Cairo')::int h, count(*) n, avg((e->>'interactions')::numeric) it from jsonb_array_elements(v_pub) e group by 1) s;

  -- المجدول للأسبوع الجاي
  select coalesce(jsonb_agg(jsonb_build_object('title', title, 'brand', brand, 'format', content_format, 'at', scheduled_publish_at) order by scheduled_publish_at), '[]'::jsonb) into v_sched
    from public.content_items where stage = 'scheduled' and scheduled_publish_at between v_to and v_to + interval '7 days';
  -- بانتظار الاعتماد/المراجعة
  select coalesce(jsonb_agg(jsonb_build_object('title', title, 'brand', brand, 'stage', stage, 'format', content_format, 'since', updated_at) order by updated_at), '[]'::jsonb) into v_pending
    from public.content_items where stage in ('initial_approval','final_approval','needs_revision','ready_to_publish');

  -- إعلانات (آخر استيراد من ميتا) + عدد النتائج
  select coalesce(jsonb_agg(jsonb_build_object('name', campaign_name, 'objective', objective, 'spent', amount_spent, 'reach', reach, 'results', results, 'indicator', result_indicator, 'cost_per_result', cost_per_result, 'ctr', ctr, 'from', reporting_start, 'to', reporting_end) order by amount_spent desc nulls last), '[]'::jsonb) into v_ads
    from public.ad_campaigns;

  -- ليدز الأسبوع (أعداد بس، من غير أي بيانات شخصية)
  select jsonb_build_object('new_leads', count(*) filter (where created_at >= v_from), 'from_ads', count(*) filter (where created_at >= v_from and (meta_campaign_id is not null or acquisition_type ilike '%ad%' or acquisition_type ilike '%paid%' or acquisition_type ilike '%إعلان%')),
      'booked', count(*) filter (where booking_date >= v_from::date and booking_date <= v_to::date),
      'prev_new_leads', count(*) filter (where created_at >= v_prev and created_at < v_from)) into v_leads from public.leads;
  select jsonb_build_object('messages', count(*) filter (where updated_at >= v_from), 'needing_reply', count(*) filter (where status = 'new')) into v_msgs from public.social_messages;

  -- متابعين (إدخال يدوي أسبوعي)
  select coalesce(jsonb_agg(jsonb_build_object('week', week_start, 'reach', reach, 'engagement_rate', engagement_rate, 'new_followers', new_followers) order by week_start desc), '[]'::jsonb) into v_followers
    from (select * from public.weekly_social_metrics order by week_start desc limit 4) w;

  -- مهام مشروع التسويق (حالة كل مهمة + مسؤولها)
  select coalesce(jsonb_agg(jsonb_build_object('title', t.title, 'status', t.status, 'assignee', a.name, 'due', t.due_at, 'overdue', t.status not in ('done','cancelled') and t.due_at < now(), 'updated_at', t.updated_at) order by t.due_at), '[]'::jsonb) into v_tasks
    from public.tasks t left join public.admins a on a.id = t.assignee_id
   where t.project_id = '1b618cc4-7e28-4d9d-bb0a-17f3bdf71f32' and t.title <> 'التقرير الأسبوعي لتسويق سونو' and t.status <> 'cancelled';

  return jsonb_build_object(
    'period', jsonb_build_object('from', v_from, 'to', v_to, 'days', greatest(1, least(coalesce(p_days,7), 31))),
    'totals', v_totals, 'previous_totals', v_prev_totals, 'published', v_pub, 'top_posts', v_top, 'weakest_posts', v_low,
    'by_format', v_fmt, 'by_hour_cairo', v_hours, 'scheduled_next_7_days', v_sched, 'waiting_approval', v_pending,
    'ads', v_ads, 'leads', v_leads, 'social_messages', v_msgs, 'weekly_social_metrics', v_followers, 'marketing_project_tasks', v_tasks);
end $function$;

CREATE OR REPLACE FUNCTION public.content_performance(p_days integer DEFAULT 60)
 RETURNS TABLE(content_id uuid, brand text, title text, content_format text, cta_type text, specialty text, made_by_claude boolean, published_at timestamp with time zone, daypart text, weekday text, reach bigint, engagement bigint, rating text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select public.require_staff_caller();
  select c.id, c.brand, c.title, c.content_format, c.cta_type, c.specialty,
         (c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'::uuid),
         p.published_at,
         case when x.h between 5 and 11 then 'morning' when x.h between 12 and 15 then 'noon' when x.h between 16 and 19 then 'evening' else 'night' end,
         extract(isodow from p.published_at at time zone 'Africa/Cairo')::int::text,
         (coalesce(p.fb_reach,0) + coalesce(p.ig_reach,0))::bigint,
         (coalesce(p.fb_reactions,0) + 3*coalesce(p.fb_comments,0) + 5*coalesce(p.fb_shares,0)
          + coalesce(p.ig_likes,0) + 3*coalesce(p.ig_comments,0) + 5*coalesce(p.ig_saves,0) + 5*coalesce(p.ig_shares,0))::bigint,
         r.rating
    from public.post_insights p
    join public.content_items c on c.id = p.content_id
    left join public.content_ratings r on r.content_id = c.id
    cross join lateral (select extract(hour from p.published_at at time zone 'Africa/Cairo')::int as h) x
   where p.published_at > now() - make_interval(days => p_days)
     and p.published_at < now() - interval '3 days'
     and (coalesce(p.fb_reach,0) + coalesce(p.ig_reach,0)) > 0;
$function$;

create or replace function public.automation_recent_media(p_brand text, p_items integer default 20)
returns table(media_key text, provider text, media_kind text, search_query text, prompt text, content_id uuid, used_at timestamptz)
language sql stable security definer set search_path to 'public' as $$
  select public.require_staff_caller();
  with recent as (
    select c.id from public.content_items c
    where c.brand = p_brand
    order by c.created_at desc
    limit greatest(1, least(coalesce(p_items, 20), 100))
  )
  select u.media_key, u.provider, u.media_kind, u.search_query, left(u.prompt, 300), u.content_id, u.used_at
  from public.automation_media_usage u
  where u.brand = p_brand
    and (u.content_id in (select id from recent) or (u.content_id is null and u.used_at > now() - interval '14 days'))
  order by u.used_at desc;
$$;

create or replace function public.ads_limits_status()
 returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, committed numeric, remaining numeric, pct integer)
 language sql stable security definer set search_path = pg_catalog, public as $$
  select public.require_staff_caller();
  select * from public.ads_limits_status_before_money_scope() where public.my_admin_id() is null or public.money_scope() = 'all'
$$;

create or replace function public.ads_actual_limits_status()
 returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, spent numeric, pct integer)
 language sql stable security definer set search_path = pg_catalog, public as $$
  select public.require_staff_caller();
  -- a logged-in employee outside the money roles gets nothing; server jobs (no employee) and money roles as before
  select * from public.ads_actual_limits_status_before_money_scope() where public.my_admin_id() is null or public.money_scope() = 'all'
$$;

create or replace function public.operations_agent_brief(p_assignee uuid) returns jsonb language sql stable security definer set search_path=public as $$
  select public.require_staff_caller();
 select coalesce(jsonb_agg(jsonb_build_object('action_id',a.id,'task_id',a.task_id,'title',a.title,'brief',a.brief,'expected_output',a.expected_output,'brand',a.brand,'specialty',a.specialty,'due_at',t.due_at)),'[]') from operational_actions a join tasks t on t.id=a.task_id join admins u on u.id=t.assignee_id where t.assignee_id=p_assignee and u.active and a.active and a.kind='content' and t.status in ('todo','in_progress','revision');
$$;

create or replace function public.refresh_overdue_followups()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  changed_count integer;
begin
  perform public.require_staff_caller();
  update public.patient_visits
  set follow_up_status = 'no_show',
      follow_up_status_at = now()
  where follow_up_date is not null
    and follow_up_status in ('pending', 'rescheduled')
    and follow_up_date < timezone('Africa/Cairo', now())::date;

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$$;

-- scheduler only (no screen and no edge function calls them; cron runs as the owner)
revoke all on function public.claude_autoschedule_ready() from public, anon, authenticated;
grant execute on function public.claude_autoschedule_ready() to service_role;
revoke all on function public.task_generate_due_recurrences() from public, anon, authenticated;
grant execute on function public.task_generate_due_recurrences() to service_role;
revoke all on function public.inventory_maintenance() from public, anon, authenticated;
grant execute on function public.inventory_maintenance() to service_role;
revoke all on function public.staff_kpi_scan_alerts() from public, anon, authenticated;
grant execute on function public.staff_kpi_scan_alerts() to service_role;
revoke all on function public.task_notify_due_soon() from public, anon, authenticated;
grant execute on function public.task_notify_due_soon() to service_role;
revoke all on function public.weekly_midweek_nudge() from public, anon, authenticated;
grant execute on function public.weekly_midweek_nudge() to service_role;

-- lead status log: the trigger on public.leads (definer) is the only writer; screens only read
drop policy if exists "lead_status_log insert" on public.lead_status_log;
revoke all on public.lead_status_log from anon;
revoke insert, update, delete, truncate, references, trigger on public.lead_status_log from authenticated;

notify pgrst, 'reload schema';

-- <<< body <<<
insert into _r(step, ok, detail) select 'staff unchanged: ' || b.name, bool_and(pg_temp.probe(w.uid, c.q) = b.a), count(*) || ' roles' from _before b join _c c using (name) join _who w using (who) group by b.name;
insert into _r(step, ok, detail) select 'no-staff refused: ' || c.name,
  case when c.name = 'leads_activity_manager' then pg_temp.probe(w.uid, c.q) = 'ok:' || md5('false') else pg_temp.probe(w.uid, c.q) like 'err:42501:%' end, pg_temp.probe(w.uid, c.q) from _c c join _who w on w.who = 'no-staff';
insert into _r(step, ok, detail) select 'client cannot run: ' || s.n, pg_temp.probe(w.uid, s.q) like 'err:42501:%', pg_temp.probe(w.uid, s.q)
  from (values
  ('claude_autoschedule_ready', 'select public.claude_autoschedule_ready()'),
  ('task_generate_due_recurrences', 'select public.task_generate_due_recurrences()'),
  ('inventory_maintenance', 'select public.inventory_maintenance()'),
  ('staff_kpi_scan_alerts', 'select public.staff_kpi_scan_alerts()'),
  ('task_notify_due_soon', 'select public.task_notify_due_soon()'),
  ('weekly_midweek_nudge', 'select public.weekly_midweek_nudge()')) s(n, q) join _who w on true;
insert into _r(step, ok, detail) select 'lead_status_log: no client write', not (has_table_privilege('anon', 'public.lead_status_log', 'insert') or has_table_privilege('authenticated', 'public.lead_status_log', 'insert')
  or exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'lead_status_log' and policyname = 'lead_status_log insert')), '';
-- the trigger still writes on a staff edit (throwaway: undone with everything else)
do $$ declare l uuid; n int; u uuid; begin
  select id into l from public.leads where current_status = 'new' limit 1;
  select uid into u from _who where who = 'super_admin';
  select count(*) into n from public.lead_status_log where lead_id = l;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  set local role authenticated;
  update public.leads set current_status = 'in_progress' where id = l;
  reset role;
  insert into _r(step, ok, detail) select 'trigger still logs a staff edit', count(*) = n + 1, '' from public.lead_status_log where lead_id = l;
end $$;
do $$ declare f record; u uuid; a text; hits text[] := '{}'; total int := 0; begin
  select uid into u from _who where who = 'no-staff';
  for f in select p.proname, format('public.%I(%s)', p.proname, coalesce((select string_agg('null::' || format_type(t, null), ',' order by o) from unnest(p.proargtypes) with ordinality x(t, o)), '')) call, p.proretset
      from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.prosecdef and p.provolatile <> 'v' and p.prorettype <> 'trigger'::regtype
       and has_function_privilege('authenticated', p.oid, 'execute') loop
    total := total + 1;
    a := pg_temp.probe(u, case when f.proretset then format('select nullif(count(*), 0) from %s', f.call) else format('select nullif(nullif(nullif(nullif((%s)::text, ''false''), ''[]''), ''{}''), ''0'')', f.call) end);
    if a like 'ok:%' and a <> 'ok:' || md5('<null>') then hits := hits || f.proname::text; end if;
  end loop;
  insert into _r(step, ok, detail) values ('sweep: ' || total || ' stable functions, answering no-staff: ' || cardinality(hits), true, array_to_string(hits, ' '));
end $$;
select * from _r order by n;
rollback;
