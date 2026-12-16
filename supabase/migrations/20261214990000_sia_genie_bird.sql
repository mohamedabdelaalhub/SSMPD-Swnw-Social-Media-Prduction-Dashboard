-- «سيا» الجني والعصفورة (owner 2026-12-14: approved the whole sample «التلاتة مش أحسن حاجة بس شكله دا أخرك فخلاص نعتمدهم» then «تتغير وابدأ»;
-- sample docs/ui-references/mockups/sia-genie-bird.html). Server side of the role-based genie that pops up on the ops dashboard:
--   * الجني الأزرق: the employee's own overdue tasks (2–3 at most) + happy news; «خلصتها» → review (employees can't close a task),
--     «لسه شغال» → in_progress, «محتاج مساعدة» → blocked, «ابعت ردي» → a comment. Everything goes through the EXISTING
--     task_set_status / task_add_comment with the employee's own JWT, and the note says «سجّلتها سيا بطلب صاحب المهمة».
--   * الجني الأحمر: the employee's own numbers (late / absent in the last 7 days, overdue tasks, mistakes in 30 days, genie ignored) —
--     shown to that employee only. «حاضر» / «عندي عذر» are recorded so the manager sees the answer in the bird.
--   * العصفورة: per-person lines for super admins and general managers (everyone) and any manager (people under him in
--     clinic_people.people.manager_id, any depth). The manager can send a ready-made line (good / strict), his own text, or the red
--     genie; the employee sees it from «العصفورة», not with the sender's name.
--   * نسخة المالك (super admin): tasks waiting for his review, overdue tasks to follow up, content waiting for approval. The actions
--     themselves are the EXISTING task_review / task_add_comment / content approval (their own checks).
-- Two missing pieces of data are added (small, nullable / new tables only):
--   1. clinic_reception.error_reports.made_by — «الغلطة دي على مين» (nullable; set by the accounts through sia_mistake_owner, logged
--      in the report's history). Nothing existing reads or writes it.
--   2. sia.genie_events — shown / answered / later / red_shown / red_ack, so «الجني سأله N مرة وما ردش» can be counted.
-- New schema sia (closed to clients; access only through the RPCs below):
--   sia.genie_events, sia.bird_messages
-- RPCs (public, the user's JWT): sia_me, sia_genie_log, sia_genie_answer, sia_bird_report, sia_bird_send, sia_bird_seen,
--   sia_owner_overview, sia_mistake_owner.
-- Rollback: supabase/rollbacks/20261214990000_sia_genie_bird.rollback.sql
begin;

do $$ begin
  if to_regclass('sia.genie_events') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.tasks') is null or to_regclass('public.task_updates') is null or to_regclass('public.task_projects') is null
     or to_regclass('clinic_people.people') is null or to_regclass('clinic_people.device_punches') is null
     or to_regclass('clinic_people.device_user_map') is null or to_regclass('clinic_reception.error_reports') is null
     or to_regclass('public.content_items') is null then
    raise exception 'جداول المهام / الموظفين / البلاغات / المحتوى مش موجودة';
  end if;
  if to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null
     or to_regprocedure('public.task_set_status(uuid, text, text)') is null or to_regprocedure('public.task_add_comment(uuid, text, jsonb)') is null
     or to_regprocedure('public.task_can_manage_project(uuid)') is null or to_regprocedure('clinic_people.attendance_eval(date, timestamptz)') is null
     or to_regprocedure('clinic_reception.correction_staff()') is null then
    raise exception 'دوال المهام / الحضور / الحسابات المطلوبة مش موجودة';
  end if;
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'error_reports' and column_name = 'made_by') then
    raise exception 'خانة made_by موجودة قبل كده';
  end if;
end $$;

-- 1. «الغلطة دي على مين» -----------------------------------------------------------------------------------------------------
alter table clinic_reception.error_reports add column made_by uuid references public.admins(id);
create index error_reports_made_by on clinic_reception.error_reports(made_by, reported_at desc) where made_by is not null;

-- 2. the genie log + the bird's messages -------------------------------------------------------------------------------------
create schema sia;
revoke all on schema sia from public, anon, authenticated;

create table sia.genie_events(
  id bigint generated always as identity primary key,
  admin_id uuid not null references public.admins(id) on delete cascade,
  kind text not null check (kind in ('shown', 'answered', 'later', 'red_shown', 'red_ack')),
  task_id uuid references public.tasks(id) on delete set null,
  note text check (note is null or length(note) <= 300),
  created_at timestamptz not null default now());
create index genie_events_admin on sia.genie_events(admin_id, created_at desc);

create table sia.bird_messages(
  id uuid primary key default gen_random_uuid(),
  from_admin uuid not null references public.admins(id),
  to_admin uuid not null references public.admins(id) on delete cascade,
  tone text not null check (tone in ('good', 'strict', 'custom', 'red')),
  body text not null default '' check (length(body) <= 500 and (tone = 'red' or length(btrim(body)) >= 2)),
  created_at timestamptz not null default now(),
  seen_at timestamptz,
  reply text check (reply is null or length(reply) <= 300),
  check (from_admin <> to_admin));
create index bird_messages_to on sia.bird_messages(to_admin, created_at desc) where seen_at is null;
create index bird_messages_from on sia.bird_messages(from_admin, created_at desc);

alter table sia.genie_events enable row level security;
alter table sia.bird_messages enable row level security;
revoke all on sia.genie_events, sia.bird_messages from public, anon, authenticated;

-- 3. helpers (not callable by clients) ----------------------------------------------------------------------------------------
create function sia.today() returns date language sql stable as $$ select (now() at time zone 'Africa/Cairo')::date $$;

create function sia.is_owner() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and public.has_role('super_admin')
$$;
create function sia.sees_all() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager'))
$$;

-- the people the caller may hear about in the bird: everyone (super admin / GM) or the people under him (any depth). Never himself.
create function sia.scope() returns table(person_id uuid, admin_id uuid, full_name text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with recursive me as (select public.my_admin_id() id),
  mine as (select p.id from clinic_people.people p, me where p.admin_id = me.id),
  team as (
    select p.id, 1 depth from clinic_people.people p where p.manager_id in (select id from mine)
    union
    select p.id, t.depth + 1 from clinic_people.people p join team t on p.manager_id = t.id where t.depth < 8)
  select p.id, p.admin_id, p.full_name
    from clinic_people.people p, me
   where me.id is not null and p.status <> 'ended' and (p.admin_id is null or p.admin_id <> me.id)
     and (sia.sees_all() or p.id in (select id from team))
$$;

-- one row per person in p_people: attendance of the last 7 Cairo days (today included for «late today»).
create function sia.attendance_7d(p_people uuid[]) returns table(person_id uuid, late_days int, late_min int, absent_days int, late_today int, first_in_today timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  select e.person_id,
         count(*) filter (where e.status = 'late' and not coalesce(e.excused, false))::int,
         coalesce(sum(e.late_min) filter (where e.status = 'late' and not coalesce(e.excused, false)), 0)::int,
         count(*) filter (where e.status = 'absent' and not coalesce(e.excused, false) and d.day < sia.today())::int,
         coalesce(max(e.late_min) filter (where e.status = 'late' and not coalesce(e.excused, false) and d.day = sia.today()), 0)::int,
         max(e.first_in) filter (where d.day = sia.today())
    from generate_series(sia.today() - 6, sia.today(), interval '1 day') d(day)
    cross join lateral clinic_people.attendance_eval(d.day::date, now()) e
   where e.person_id = any(p_people)
   group by e.person_id
$$;

-- how many times the genie asked (shown) in the last 7 days without an answer on that task afterwards
create function sia.ignored_7d(p_admins uuid[]) returns table(admin_id uuid, ignored int, last_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.admin_id, count(*)::int, max(s.created_at)
    from sia.genie_events s
   where s.admin_id = any(p_admins) and s.kind = 'shown' and s.created_at > now() - interval '7 days'
     and not exists (select 1 from sia.genie_events a where a.admin_id = s.admin_id and a.kind = 'answered'
                       and a.task_id is not distinct from s.task_id and a.created_at >= s.created_at)
   group by s.admin_id
$$;

revoke all on function sia.today(), sia.is_owner(), sia.sees_all(), sia.scope(), sia.attendance_7d(uuid[]), sia.ignored_7d(uuid[])
  from public, anon, authenticated;

-- 4. الجني: what the caller sees ------------------------------------------------------------------------------------------------
create function public.sia_me(p_stern boolean default false) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pid uuid; red boolean; out jsonb; st jsonb := null; can_bird boolean;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  select id into pid from clinic_people.people where admin_id = me and status <> 'ended' order by created_at limit 1;
  red := exists (select 1 from sia.bird_messages where to_admin = me and tone = 'red' and seen_at is null);
  can_bird := sia.sees_all() or exists (select 1 from sia.scope());
  if p_stern or red then
    select jsonb_build_object(
      'late_days', coalesce(a.late_days, 0), 'late_min', coalesce(a.late_min, 0), 'absent_days', coalesce(a.absent_days, 0),
      'overdue', (select count(*) from public.tasks t where t.assignee_id = me and t.status in ('todo', 'in_progress', 'revision') and t.due_at < now()),
      'mistakes', (select count(*) from clinic_reception.error_reports r where r.made_by = me and r.reported_at > now() - interval '30 days' and r.status <> 'no_fix'),
      'ignored', coalesce((select i.ignored from sia.ignored_7d(array[me]) i), 0),
      'has_attendance', pid is not null)
      into st
      from (select 1) x left join sia.attendance_7d(case when pid is null then '{}'::uuid[] else array[pid] end) a on true;
  end if;
  select jsonb_build_object(
    'name', (select coalesce(nullif(full_name, ''), '') from clinic_people.people where id = pid),
    'admin_name', (select coalesce(nullif(name, ''), email) from public.admins where id = me),
    'tasks', coalesce((select jsonb_agg(x order by x.due_at) from (
        select t.id, t.title, tp.title project, t.due_at, t.priority, t.status,
               greatest(1, sia.today() - (t.due_at at time zone 'Africa/Cairo')::date) days_late,
               q.body ask, q.who ask_by
          from public.tasks t
          left join public.task_projects tp on tp.id = t.project_id
          left join lateral (select u.body, (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = u.author_id) who
                               from public.task_updates u
                              where u.task_id = t.id and u.author_id <> me and u.status_to is null
                                and u.created_at > coalesce((select max(m.created_at) from public.task_updates m where m.task_id = t.id and m.author_id = me), '-infinity')
                              order by u.created_at desc limit 1) q on true
         where t.assignee_id = me and t.status in ('todo', 'in_progress', 'revision') and t.due_at < now()
         order by t.due_at limit 3) x), '[]'::jsonb),
    'overdue', (select count(*) from public.tasks t where t.assignee_id = me and t.status in ('todo', 'in_progress', 'revision') and t.due_at < now()),
    'news', coalesce((select jsonb_agg(jsonb_build_object('kind', 'task_done', 'title', t.title) order by t.completed_at desc)
                        from (select * from public.tasks t where t.assignee_id = me and t.status = 'done' and t.completed_at > now() - interval '2 days'
                              order by t.completed_at desc limit 2) t), '[]'::jsonb),
    'inbox', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'tone', b.tone, 'body', b.body, 'at', b.created_at) order by b.created_at)
                         from (select * from sia.bird_messages where to_admin = me and seen_at is null order by created_at limit 5) b), '[]'::jsonb),
    'red', red,
    'stern', st,
    'is_owner', sia.is_owner(),
    'can_bird', can_bird,
    'can_content', public.has_role('super_admin') or public.has_role('approver') or public.has_role('general_manager'))
    into out;
  return out;
end $$;

create function public.sia_genie_log(p_kind text, p_task uuid default null, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_kind not in ('shown', 'later', 'red_shown', 'red_ack') then raise exception 'نوع غير معروف'; end if;
  if p_task is not null and not exists (select 1 from public.tasks where id = p_task and assignee_id = me) then
    raise exception 'المهمة مش بتاعتك' using errcode = '42501'; end if;
  if n is not null and length(n) > 300 then raise exception 'الكلام أطول من 300 حرف'; end if;
  -- one «shown» per task per day is enough for the count
  if p_kind = 'shown' and exists (select 1 from sia.genie_events where admin_id = me and kind = 'shown' and task_id is not distinct from p_task
                                    and (created_at at time zone 'Africa/Cairo')::date = sia.today()) then
    return jsonb_build_object('ok', true, 'repeat', true);
  end if;
  insert into sia.genie_events(admin_id, kind, task_id, note) values (me, p_kind, p_task, n);
  if p_kind = 'red_ack' then
    update sia.bird_messages set seen_at = coalesce(seen_at, now()), reply = coalesce(n, 'حاضر') where to_admin = me and tone = 'red' and seen_at is null;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create function public.sia_genie_answer(p_task uuid, p_choice text, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); t public.tasks%rowtype; n text := btrim(coalesce(p_note, '')); body text; st text;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  select * into t from public.tasks where id = p_task;
  if not found or t.assignee_id is distinct from me then raise exception 'المهمة مش بتاعتك' using errcode = '42501'; end if;
  if length(n) > 1000 then raise exception 'الكلام أطول من 1000 حرف'; end if;
  if p_choice = 'reply' and n = '' then raise exception 'اكتب ردك الأول'; end if;
  body := case when n <> '' then n else case p_choice when 'done' then 'خلصت المهمة' when 'wip' then 'لسه شغال فيها'
                                                       when 'help' then 'محتاج مساعدة عشان أكمّل' end end;
  if body is null then raise exception 'اختيار غير معروف'; end if;
  body := body || E'\n(سجّلتها سيا بطلب صاحب المهمة)';
  st := case p_choice when 'done' then 'review' when 'wip' then 'in_progress' when 'help' then 'blocked' end;
  if p_choice = 'reply' then perform public.task_add_comment(p_task, body, '[]'::jsonb);
  else perform public.task_set_status(p_task, st, body); end if;
  insert into sia.genie_events(admin_id, kind, task_id) values (me, 'answered', p_task);
  return jsonb_build_object('ok', true, 'status', coalesce(st, t.status));
end $$;

-- 5. العصفورة ------------------------------------------------------------------------------------------------------------------
create function public.sia_bird_report() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); ppl uuid[]; adm uuid[]; all_ boolean := sia.sees_all();
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  select coalesce(array_agg(person_id), '{}'), coalesce(array_agg(admin_id) filter (where admin_id is not null), '{}') into ppl, adm from sia.scope();
  if not all_ and cardinality(ppl) = 0 then raise exception 'العصفورة للمديرين بس' using errcode = '42501'; end if;
  return jsonb_build_object(
    'scope', case when all_ then 'all' else 'team' end,
    'people', coalesce((select jsonb_agg(r order by r.score desc, r.name) from (select * from (
      select s.person_id, s.admin_id, s.full_name name,
             coalesce(a.late_today, 0) late_today, a.first_in_today, coalesce(a.late_days, 0) late_days, coalesce(a.absent_days, 0) absent_days,
             lp.last_punch, case when lp.mapped and lp.last_punch is null then 30
                                 when lp.mapped then sia.today() - (lp.last_punch at time zone 'Africa/Cairo')::date end no_punch_days,
             coalesce(m.n, 0) mistakes, coalesce(o.n, 0) overdue, o.oldest oldest_days, coalesce(ig.ignored, 0) ignored, ig.last_at ignored_at,
             ra.note red_reply, ra.created_at red_reply_at,
             (case when coalesce(a.late_today, 0) > 0 then 3 else 0 end + coalesce(a.absent_days, 0) * 2 + coalesce(m.n, 0) + coalesce(o.n, 0)
               + coalesce(ig.ignored, 0) + case when lp.mapped and coalesce(sia.today() - (lp.last_punch at time zone 'Africa/Cairo')::date, 30) >= 2 then 2 else 0 end) score
        from sia.scope() s
        left join sia.attendance_7d(ppl) a on a.person_id = s.person_id
        left join lateral (select bool_or(true) mapped, max(x.ts) last_punch
                             from clinic_people.device_user_map um
                             left join lateral (select dp.ts from clinic_people.device_punches dp
                                                 where dp.device_id = um.device_id and dp.device_user_id = um.device_user_id
                                                   and dp.ts > now() - interval '30 days' order by dp.ts desc limit 1) x on true
                            where um.person_id = s.person_id) lp on true
        left join lateral (select count(*) n from clinic_reception.error_reports e
                            where s.admin_id is not null and e.made_by = s.admin_id and e.reported_at > now() - interval '30 days' and e.status <> 'no_fix') m on true
        left join lateral (select count(*) n, max(sia.today() - (t.due_at at time zone 'Africa/Cairo')::date) oldest from public.tasks t
                            where s.admin_id is not null and t.assignee_id = s.admin_id and t.status in ('todo', 'in_progress', 'revision') and t.due_at < now()) o on true
        left join sia.ignored_7d(adm) ig on ig.admin_id = s.admin_id
        left join lateral (select g.note, g.created_at from sia.genie_events g
                            where g.admin_id = s.admin_id and g.kind = 'red_ack' and g.created_at > now() - interval '7 days'
                            order by g.created_at desc limit 1) ra on true) r0
      where r0.late_today > 0 or r0.absent_days > 0 or r0.mistakes > 0 or r0.overdue > 0 or r0.ignored > 0 or r0.red_reply is not null
         or coalesce(r0.no_punch_days, 0) >= 2
      order by r0.score desc limit 100) r), '[]'::jsonb),
    'sent', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'to', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = b.to_admin),
                                         'tone', b.tone, 'body', b.body, 'at', b.created_at, 'seen_at', b.seen_at, 'reply', b.reply) order by b.created_at desc)
                        from (select * from sia.bird_messages where from_admin = me and created_at > now() - interval '7 days' order by created_at desc limit 20) b), '[]'::jsonb));
end $$;

create function public.sia_bird_send(p_to uuid, p_tone text, p_body text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); b text := btrim(coalesce(p_body, '')); nid uuid;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_tone not in ('good', 'strict', 'custom', 'red') then raise exception 'نوع الرسالة غير معروف'; end if;
  if p_to is null or not exists (select 1 from sia.scope() s where s.admin_id = p_to) then
    raise exception 'الموظف ده مش في فريقك' using errcode = '42501'; end if;
  if p_tone <> 'red' and length(b) < 2 then raise exception 'اكتب الرسالة'; end if;
  if length(b) > 500 then raise exception 'الرسالة أطول من 500 حرف'; end if;
  if (select count(*) from sia.bird_messages where from_admin = me and created_at > now() - interval '1 day') >= 40 then
    raise exception 'العصفورة تعبت النهارده — كفاية 40 رسالة في اليوم'; end if;
  if p_tone = 'red' and exists (select 1 from sia.bird_messages where to_admin = p_to and tone = 'red' and seen_at is null) then
    raise exception 'الجني الأحمر مستنيه بالفعل'; end if;
  insert into sia.bird_messages(from_admin, to_admin, tone, body) values (me, p_to, p_tone, case when p_tone = 'red' then '' else b end) returning id into nid;
  return jsonb_build_object('ok', true, 'id', nid);
end $$;

create function public.sia_bird_seen(p_id uuid, p_reply text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r text := nullif(btrim(coalesce(p_reply, '')), '');
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if r is not null and length(r) > 300 then raise exception 'الرد أطول من 300 حرف'; end if;
  update sia.bird_messages set seen_at = coalesce(seen_at, now()), reply = coalesce(r, reply) where id = p_id and to_admin = me;
  if not found then raise exception 'الرسالة مش موجودة'; end if;
  return jsonb_build_object('ok', true);
end $$;

-- 6. نسخة المالك ---------------------------------------------------------------------------------------------------------------
create function public.sia_owner_overview() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); cc boolean;
begin
  if me is null or not sia.is_owner() then raise exception 'النسخة دي للمالك بس' using errcode = '42501'; end if;
  cc := public.has_role('super_admin') or public.has_role('approver') or public.has_role('general_manager');
  return jsonb_build_object(
    'review', coalesce((select jsonb_agg(x order by x.sent_at) from (
        select t.id, t.title, tp.title project, (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = t.assignee_id) who,
               coalesce((select max(u.created_at) from public.task_updates u where u.task_id = t.id and u.status_to = 'review'), t.created_at) sent_at
          from public.tasks t left join public.task_projects tp on tp.id = t.project_id
         where t.status = 'review' and public.task_can_manage_project(t.project_id)
         order by 5 limit 30) x), '[]'::jsonb),
    'follow', coalesce((select jsonb_agg(x order by x.days_late desc) from (
        select t.id, t.title, tp.title project, (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = t.assignee_id) who,
               greatest(1, sia.today() - (t.due_at at time zone 'Africa/Cairo')::date) days_late
          from public.tasks t left join public.task_projects tp on tp.id = t.project_id
         where t.status in ('todo', 'in_progress', 'revision') and t.due_at < now() and t.assignee_id is distinct from me
           and public.task_can_manage_project(t.project_id)
         order by t.due_at limit 30) x), '[]'::jsonb),
    'content', case when cc then coalesce((select jsonb_agg(x order by x.updated_at) from (
        select c.id, c.title, c.brand, c.stage, c.updated_at,
               case when c.content_format in ('image_post', 'video') then nullif(btrim(coalesce(c.design_file_url, '')), '') is not null
                    when c.content_format = 'carousel' then (select count(*) from jsonb_array_elements_text(coalesce(c.carousel_slides, '[]'::jsonb)) s where btrim(s) <> '') >= 2
                    else true end has_design
          from public.content_items c
         where c.stage in ('initial_approval', 'final_approval')
         order by c.updated_at limit 20) x), '[]'::jsonb) else '[]'::jsonb end);
end $$;

-- 7. «الغلطة دي على مين» — the accounts (accountant / financial manager / GM / super admin) --------------------------------------
create function public.sia_mistake_owner(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); rid uuid; who uuid; e clinic_reception.error_reports%rowtype;
begin
  if me is null or not clinic_reception.correction_staff() then raise exception 'الشاشة دي للحسابات بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'get' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'made_by', r.made_by,
              'name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = r.made_by)))
             from clinic_reception.error_reports r
            where r.id in (select (v #>> '{}')::uuid from jsonb_array_elements(coalesce(p->'ids', '[]'::jsonb)) v limit 200)), '[]'::jsonb);
  elsif p_action = 'people' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(a.name, ''), a.email)) order by coalesce(nullif(a.name, ''), a.email))
                       from public.admins a where a.active and a.role <> 'ai_assistant'), '[]'::jsonb);
  elsif p_action = 'set' then
    rid := nullif(p->>'id', '')::uuid; who := nullif(p->>'admin_id', '')::uuid;
    select * into e from clinic_reception.error_reports where id = rid for update;
    if not found then raise exception 'البلاغ مش موجود'; end if;
    if who is not null and not exists (select 1 from public.admins where id = who and active) then raise exception 'الموظف مش موجود'; end if;
    if e.made_by is not distinct from who then return jsonb_build_object('ok', true, 'same', true); end if;
    update clinic_reception.error_reports
       set made_by = who,
           history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'made_by',
                       'note', coalesce((select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = who), 'مش محدد')))
     where id = rid;
    return jsonb_build_object('ok', true, 'id', rid, 'made_by', who, 'name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = who));
  end if;
  raise exception 'إجراء غير معروف';
end $$;

revoke all on function public.sia_me(boolean), public.sia_genie_log(text, uuid, text), public.sia_genie_answer(uuid, text, text),
  public.sia_bird_report(), public.sia_bird_send(uuid, text, text), public.sia_bird_seen(uuid, text), public.sia_owner_overview(),
  public.sia_mistake_owner(text, jsonb) from public, anon;
grant execute on function public.sia_me(boolean), public.sia_genie_log(text, uuid, text), public.sia_genie_answer(uuid, text, text),
  public.sia_bird_report(), public.sia_bird_send(uuid, text, text), public.sia_bird_seen(uuid, text), public.sia_owner_overview(),
  public.sia_mistake_owner(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
commit;
