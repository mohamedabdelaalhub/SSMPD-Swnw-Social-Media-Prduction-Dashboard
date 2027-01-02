-- Three faults of the tasks area (check of the content and tasks area, H-F12, H-F11, H-F14).
-- 1. A second hand-in or a second return of a task on the same day told nobody: notices are one per person, task, kind and day, and the second was dropped.
--    Now the same notice is refreshed and unread again, as «تم تحديث طلب التعديل» already did. A plain progress note stays one notice a day.
-- 2. A main task whose step was cancelled could never be handed in: a cancelled step counted as «not approved yet». It no longer counts.
-- 3. An archived project could not come back: both project rules read only projects that are not archived, so «عرض المؤرشفة» never showed and restoring
--    changed nothing. Two new functions, for the people who manage the project anyway: list the archived ones, and restore one.
--    The two project rules stay as they are: nothing can be added to or changed in an archived project.
-- Rollback: supabase/rollbacks/20270104414000_tasks_return_step_archive.rollback.sql
begin;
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
notify pgrst, 'reload schema';
commit;
