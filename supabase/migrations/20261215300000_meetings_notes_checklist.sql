-- «الاجتماعات»: ملخص جيميناي → تشيك ليست بالترتيب + مهام أوتوماتيك لكل واحد (owner 2026-12-15 in the main chat, after the sample
-- https://claude.ai/artifact/Ca99QQcGYftCEG2PMLMdXz: «ابدأ التنفيذ», then «انا عايز بعد الملخص ده ما يخلص الاقي مكان في الداشبورد احط فيه
-- اللينك ياخد منه الخطوات واللي مطلوب ده ويترجمه لتشيك ليست تتنفذ بالترتيب ونشتغل عليها مع بعض لغايه اما تخلص، ويقول لي خلاص الاجتماع ده
-- كل تفاصيله اكتملت» and «لو في مهام انا بوكلها لحد بعينه يتعمل له من الفايل ده مهمه اوتوماتيك وتروح له على الاكونت بتاعه بنفس الطريقه
-- اللي احنا بنعمل بيها مهام، ويعمل تراكنج لتطور المهمه»).
--   * The manager pastes the Gemini notes link (read by the edge function meeting-notes with the linked Google account, Drive read
--     only) or the notes text; the page turns «الخطوات التالية» into ordered steps, «القرارات» into agreed / pending lines.
--   * Each step's «[name]» is matched to a dashboard account (saved names first, then the account name); the manager can change it,
--     and the name he picks is remembered for the next meeting.
--   * «ابعت المهام» makes ONE task project «اجتماع: …» and one task per assigned step through the EXISTING task_create_project /
--     task_create (so the person gets it on his account with the usual notification, and it is tracked in «المهام» as usual).
--   * A step is closed when it is ticked (steps with nobody / «All») or its task is done (or cancelled). When every step is closed the
--     meeting is marked complete and the person who added it sees «الاجتماع ده كل تفاصيله اكتملت ✓» once.
-- Who: super admin + general manager (the managers). Employees only see the tasks sent to them, in «المهام».
-- New schema meetings (closed to clients; access only through the RPCs below):
--   meetings.meetings, meetings.items, meetings.person_aliases, meetings.google_link, meetings.google_states
-- RPCs (public, the user's JWT): meeting_list, meeting_import, meeting_detail, meeting_assign, meeting_check, meeting_item_remove,
--   meeting_send_tasks, meeting_remove, meeting_done_unseen, meeting_seen, meeting_google_status, meeting_google_unlink.
-- Server only (edge function meeting-notes, service role): meeting_google_begin, meeting_google_finish, meeting_google_token.
-- The Google refresh token lives in the vault (secret 'swnw_meetings_google'); no table, screen or log shows it.
-- One trigger on public.tasks (after update of status) refreshes the meetings that sent that task. Nothing existing is changed.
-- Rollback: supabase/rollbacks/20261215300000_meetings_notes_checklist.rollback.sql
begin;

do $$ begin
  if to_regclass('meetings.meetings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.tasks') is null or to_regclass('public.task_projects') is null or to_regclass('public.admins') is null
     or to_regclass('public.admin_extra_roles') is null then
    raise exception 'جداول المهام / الحسابات مش موجودة';
  end if;
  if to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null
     or to_regprocedure('public.task_create_project(text, text, uuid, jsonb)') is null
     or to_regprocedure('public.task_create(uuid, uuid, text, text, text, uuid, timestamp with time zone, text)') is null then
    raise exception 'دوال المهام المطلوبة مش موجودة';
  end if;
  if to_regclass('vault.secrets') is null then raise exception 'الـ vault مش موجود'; end if;
end $$;

create schema meetings;
revoke all on schema meetings from public, anon, authenticated;

create table meetings.meetings(
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 200),
  held_at timestamptz,
  notes_url text check (notes_url is null or length(notes_url) <= 500),
  notes_doc_id text unique check (notes_doc_id is null or notes_doc_id ~ '^[A-Za-z0-9_-]{10,100}$'),
  summary text not null default '' check (length(summary) <= 8000),
  created_by uuid not null references public.admins(id),
  project_id uuid references public.task_projects(id) on delete set null,
  completed_at timestamptz,
  completed_seen_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());
create index meetings_created on meetings.meetings(created_at desc);

create table meetings.items(
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references meetings.meetings(id) on delete cascade,
  kind text not null check (kind in ('step', 'agreed', 'pending')),
  sort_order int not null,
  title text not null check (length(btrim(title)) between 2 and 180),
  detail text not null default '' check (length(detail) <= 2000),
  owner_label text check (owner_label is null or length(owner_label) <= 80),
  assignee_id uuid references public.admins(id),
  task_id uuid references public.tasks(id) on delete set null,
  done boolean not null default false,
  done_at timestamptz,
  done_by uuid references public.admins(id),
  created_at timestamptz not null default now());
create index items_meeting on meetings.items(meeting_id, kind, sort_order);
create index items_task on meetings.items(task_id) where task_id is not null;

-- «[shrouk shaltout]» → this account, remembered once the manager picks it
create table meetings.person_aliases(
  alias text primary key check (length(alias) between 1 and 80),
  admin_id uuid not null references public.admins(id) on delete cascade,
  set_by uuid references public.admins(id),
  set_at timestamptz not null default now());

create table meetings.google_link(
  id int primary key default 1 check (id = 1),
  email text,
  linked_by uuid references public.admins(id),
  linked_at timestamptz);

create table meetings.google_states(
  nonce uuid primary key default gen_random_uuid(),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  used_at timestamptz);

alter table meetings.meetings enable row level security;
alter table meetings.items enable row level security;
alter table meetings.person_aliases enable row level security;
alter table meetings.google_link enable row level security;
alter table meetings.google_states enable row level security;
revoke all on meetings.meetings, meetings.items, meetings.person_aliases, meetings.google_link, meetings.google_states
  from public, anon, authenticated;

-- ---------- helpers (not callable by clients) ----------
create function meetings.mgr() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager'))
$$;
create function meetings.service() returns boolean language sql stable as $$
  select coalesce(auth.role(), '') = 'service_role' or session_user = 'postgres'
$$;
create function meetings.norm(p text) returns text language sql immutable as $$
  select nullif(lower(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g'))), '')
$$;
-- «All» / «Unassigned» are nobody in particular: the manager ticks those steps himself
create function meetings.generic(p text) returns boolean language sql immutable as $$
  select meetings.norm(p) is null or meetings.norm(p) in ('all', 'everyone', 'unassigned', 'الكل', 'الجميع', 'كله', 'غير محدد', 'مش محدد')
$$;
-- the account a «[name]» points to: a saved name, then the exact account name, then a unique first name
create function meetings.match(p_label text) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select case when meetings.generic(p_label) then null else coalesce(
    (select a.admin_id from meetings.person_aliases a join public.admins ad on ad.id = a.admin_id and ad.active where a.alias = meetings.norm(p_label)),
    (select min(ad.id::text)::uuid from public.admins ad where ad.active and meetings.norm(ad.name) = meetings.norm(p_label)
      having count(*) = 1),
    (select min(ad.id::text)::uuid from public.admins ad where ad.active and split_part(meetings.norm(ad.name), ' ', 1) = meetings.norm(p_label)
      having count(*) = 1)) end
$$;
-- closed = ticked, or its task is done / cancelled. Every step closed → complete (once); a step reopened → not complete.
create function meetings.refresh(p_meeting uuid) returns boolean language plpgsql security definer set search_path = pg_catalog, public as $$
declare n int; o int; m meetings.meetings%rowtype;
begin
  select * into m from meetings.meetings where id = p_meeting for update;
  if not found then return false; end if;
  select count(*), count(*) filter (where not (i.done or coalesce(t.status, '') in ('done', 'cancelled')))
    into n, o from meetings.items i left join public.tasks t on t.id = i.task_id
   where i.meeting_id = p_meeting and i.kind = 'step';
  if n > 0 and o = 0 then
    if m.completed_at is null then update meetings.meetings set completed_at = now(), completed_seen_at = null, updated_at = now() where id = p_meeting; end if;
    return true;
  end if;
  if m.completed_at is not null then update meetings.meetings set completed_at = null, completed_seen_at = null, updated_at = now() where id = p_meeting; end if;
  return false;
end $$;
create function meetings.on_task_status() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record;
begin
  for r in select distinct meeting_id from meetings.items where task_id = new.id loop perform meetings.refresh(r.meeting_id); end loop;
  return null;
end $$;
create trigger meetings_task_status after update of status on public.tasks
  for each row when (old.status is distinct from new.status) execute function meetings.on_task_status();

create function meetings.item_row(i meetings.items) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', i.id, 'kind', i.kind, 'sort_order', i.sort_order, 'title', i.title, 'detail', i.detail,
    'owner_label', i.owner_label, 'generic', meetings.generic(i.owner_label), 'assignee_id', i.assignee_id,
    'assignee_name', (select a.name from public.admins a where a.id = i.assignee_id),
    'task_id', i.task_id, 'task_status', t.status, 'task_due_at', t.due_at, 'done', i.done, 'done_at', i.done_at,
    'closed', i.done or coalesce(t.status, '') in ('done', 'cancelled'))
  from (select 1) x left join public.tasks t on t.id = i.task_id
$$;

revoke all on function meetings.mgr(), meetings.service(), meetings.norm(text), meetings.generic(text), meetings.match(text),
  meetings.refresh(uuid), meetings.on_task_status(), meetings.item_row(meetings.items) from public, anon, authenticated;

-- ---------- the managers' RPCs ----------
create function public.meeting_list() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x order by x.sort_at desc) from (
    select m.id, m.title, m.held_at, m.created_at, m.completed_at, coalesce(m.held_at, m.created_at) sort_at,
           (select a.name from public.admins a where a.id = m.created_by) created_by_name,
           count(i.id) filter (where i.kind = 'step') steps,
           count(i.id) filter (where i.kind = 'step' and (i.done or coalesce(t.status, '') in ('done', 'cancelled'))) closed,
           count(i.id) filter (where i.task_id is not null) tasks
      from meetings.meetings m left join meetings.items i on i.meeting_id = m.id left join public.tasks t on t.id = i.task_id
     group by m.id) x), '[]'::jsonb);
end $$;

-- p: {title, held_at, notes_url, doc_id, summary, steps:[{title, detail, owner}], agreed:[{title, detail}], pending:[{title, detail}]}
create function public.meeting_import(p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); mid uuid; doc text := nullif(btrim(coalesce(p ->> 'doc_id', '')), ''); k text; e jsonb; n int; tt text; ttl text;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'بيانات الاجتماع ناقصة'; end if;
  if doc is not null then
    select id into mid from meetings.meetings where notes_doc_id = doc;
    if found then return jsonb_build_object('id', mid, 'existing', true); end if;
    if doc !~ '^[A-Za-z0-9_-]{10,100}$' then raise exception 'لينك الملخص مش مفهوم'; end if;
  end if;
  ttl := left(btrim(regexp_replace(coalesce(p ->> 'title', ''), '\s+', ' ', 'g')), 200);
  if length(ttl) < 2 then ttl := 'اجتماع ' || to_char(coalesce(nullif(p ->> 'held_at', '')::timestamptz, now()) at time zone 'Africa/Cairo', 'YYYY-MM-DD'); end if;
  if jsonb_array_length(coalesce(p -> 'steps', '[]')) + jsonb_array_length(coalesce(p -> 'agreed', '[]')) + jsonb_array_length(coalesce(p -> 'pending', '[]')) = 0 then
    raise exception 'مالقيتش خطوات ولا قرارات في الملخص ده';
  end if;
  if jsonb_array_length(coalesce(p -> 'steps', '[]')) > 80 or jsonb_array_length(coalesce(p -> 'agreed', '[]')) > 80
     or jsonb_array_length(coalesce(p -> 'pending', '[]')) > 80 then raise exception 'الملخص فيه بنود كتير قوي (80 بالكتير في كل جزء)'; end if;
  insert into meetings.meetings(title, held_at, notes_url, notes_doc_id, summary, created_by)
    values (ttl, nullif(p ->> 'held_at', '')::timestamptz, nullif(left(btrim(coalesce(p ->> 'notes_url', '')), 500), ''), doc,
            left(coalesce(p ->> 'summary', ''), 8000), me)
    returning id into mid;
  foreach k in array array['step', 'agreed', 'pending'] loop
    n := 0;
    for e in select value from jsonb_array_elements(coalesce(p -> (case k when 'step' then 'steps' else k end), '[]')) loop
      tt := left(btrim(regexp_replace(coalesce(e ->> 'title', ''), '\s+', ' ', 'g')), 180);
      if length(tt) < 2 then continue; end if;
      n := n + 1;
      insert into meetings.items(meeting_id, kind, sort_order, title, detail, owner_label, assignee_id)
        values (mid, k, n, tt, left(btrim(coalesce(e ->> 'detail', '')), 2000),
                case when k = 'step' then nullif(left(btrim(coalesce(e ->> 'owner', '')), 80), '') end,
                case when k = 'step' then meetings.match(e ->> 'owner') end);
    end loop;
  end loop;
  return jsonb_build_object('id', mid, 'existing', false);
end $$;

create function public.meeting_detail(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare m meetings.meetings%rowtype;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  perform meetings.refresh(p_id);
  select * into m from meetings.meetings where id = p_id;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  return jsonb_build_object('id', m.id, 'title', m.title, 'held_at', m.held_at, 'notes_url', m.notes_url, 'summary', m.summary,
    'created_at', m.created_at, 'created_by_name', (select a.name from public.admins a where a.id = m.created_by),
    'project_id', m.project_id, 'completed_at', m.completed_at,
    'items', coalesce((select jsonb_agg(meetings.item_row(i) order by i.kind = 'step' desc, i.kind, i.sort_order) from meetings.items i where i.meeting_id = m.id), '[]'::jsonb));
end $$;

create function public.meeting_assign(p_item uuid, p_admin uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); i meetings.items%rowtype;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into i from meetings.items where id = p_item for update;
  if not found or i.kind <> 'step' then raise exception 'الخطوة دي مش موجودة'; end if;
  if i.task_id is not null then raise exception 'المهمة اتبعتت خلاص — غيّر المسؤول من «المهام»'; end if;
  if p_admin is not null and not exists (select 1 from public.admins a where a.id = p_admin and a.active) then raise exception 'الحساب ده مش نشط'; end if;
  update meetings.items set assignee_id = p_admin where id = p_item;
  if p_admin is not null and not meetings.generic(i.owner_label) then
    insert into meetings.person_aliases(alias, admin_id, set_by) values (meetings.norm(i.owner_label), p_admin, me)
      on conflict (alias) do update set admin_id = excluded.admin_id, set_by = excluded.set_by, set_at = now();
  end if;
  update meetings.meetings set updated_at = now() where id = i.meeting_id;
  return jsonb_build_object('id', p_item, 'assignee_id', p_admin, 'assignee_name', (select a.name from public.admins a where a.id = p_admin));
end $$;

-- ticking is for steps with no task; a step with a task closes when its task is done
create function public.meeting_check(p_item uuid, p_done boolean) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); i meetings.items%rowtype; c boolean;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into i from meetings.items where id = p_item for update;
  if not found or i.kind <> 'step' then raise exception 'الخطوة دي مش موجودة'; end if;
  if i.task_id is not null then raise exception 'الخطوة دي ليها مهمة — بتتقفل لما المهمة تخلص'; end if;
  update meetings.items set done = coalesce(p_done, false), done_at = case when p_done then now() end, done_by = case when p_done then me end where id = p_item;
  c := meetings.refresh(i.meeting_id);
  return jsonb_build_object('id', p_item, 'done', coalesce(p_done, false), 'complete', c);
end $$;

create function public.meeting_item_remove(p_item uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare i meetings.items%rowtype;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into i from meetings.items where id = p_item for update;
  if not found then raise exception 'البند ده مش موجود'; end if;
  if i.task_id is not null then raise exception 'البند ده ليه مهمة — امسح المهمة من «المهام» الأول'; end if;
  delete from meetings.items where id = p_item;
  return jsonb_build_object('id', p_item, 'complete', meetings.refresh(i.meeting_id));
end $$;

-- one task project per meeting, one task per assigned step (existing task_create: the person gets it with the usual notification)
create function public.meeting_send_tasks(p_meeting uuid, p_due_at timestamptz) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); m meetings.meetings%rowtype; i record; tid uuid; n int := 0; when_txt text;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into m from meetings.meetings where id = p_meeting for update;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  if p_due_at is not null and p_due_at < now() - interval '1 day' then raise exception 'ميعاد التسليم فات'; end if;
  if not exists (select 1 from meetings.items where meeting_id = p_meeting and kind = 'step' and assignee_id is not null and task_id is null and not done) then
    raise exception 'مفيش خطوات ليها مسؤول ولسه ما اتبعتتش';
  end if;
  when_txt := to_char(coalesce(m.held_at, m.created_at) at time zone 'Africa/Cairo', 'YYYY-MM-DD');
  if m.project_id is null or not exists (select 1 from public.task_projects where id = m.project_id) then
    m.project_id := public.task_create_project(left('اجتماع: ' || m.title, 170) || ' — ' || when_txt,
      'مهام اتعملت أوتوماتيك من ملخص اجتماع «' || m.title || '» (' || when_txt || ').', me, '[]'::jsonb);
    update meetings.meetings set project_id = m.project_id where id = p_meeting;
  end if;
  for i in select * from meetings.items where meeting_id = p_meeting and kind = 'step' and assignee_id is not null and task_id is null and not done order by sort_order loop
    tid := public.task_create(m.project_id, null, i.title,
      concat_ws(E'\n\n', nullif(i.detail, ''), 'من اجتماع «' || m.title || '» (' || when_txt || ')، الخطوة رقم ' || i.sort_order || '.'),
      '', i.assignee_id, p_due_at, 'normal');
    update meetings.items set task_id = tid where id = i.id;
    n := n + 1;
  end loop;
  update meetings.meetings set updated_at = now() where id = p_meeting;
  return jsonb_build_object('sent', n, 'project_id', m.project_id, 'complete', meetings.refresh(p_meeting));
end $$;

-- removes the meeting and its checklist; tasks already sent stay in «المهام»
create function public.meeting_remove(p_meeting uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare m meetings.meetings%rowtype; k int;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into m from meetings.meetings where id = p_meeting for update;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  if m.created_by <> public.my_admin_id() and not public.has_role('super_admin') then raise exception 'اللي ضاف الاجتماع أو المالك بس يقدر يمسحه' using errcode = '42501'; end if;
  select count(*) into k from meetings.items where meeting_id = p_meeting and task_id is not null;
  delete from meetings.meetings where id = p_meeting;
  return jsonb_build_object('id', p_meeting, 'tasks_kept', k);
end $$;

-- «الاجتماع ده كل تفاصيله اكتملت ✓» once, for the one who added it
create function public.meeting_done_unseen() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not meetings.mgr() then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'completed_at', m.completed_at) order by m.completed_at)
    from meetings.meetings m where m.created_by = public.my_admin_id() and m.completed_at is not null and m.completed_seen_at is null), '[]'::jsonb);
end $$;
create function public.meeting_seen(p_meeting uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  update meetings.meetings set completed_seen_at = now() where id = p_meeting and created_by = public.my_admin_id() and completed_at is not null;
end $$;

create function public.meeting_google_status() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g meetings.google_link%rowtype;
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into g from meetings.google_link where id = 1;
  return jsonb_build_object('linked', coalesce(g.linked_at is not null, false), 'email', g.email, 'linked_at', g.linked_at,
    'can_link', public.has_role('super_admin'));
end $$;
create function public.meeting_google_unlink() returns jsonb language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare sid uuid;
begin
  if public.my_admin_id() is null or not public.has_role('super_admin') then raise exception 'فصل حساب جوجل للمالك بس' using errcode = '42501'; end if;
  select id into sid from vault.secrets where name = 'swnw_meetings_google';
  if sid is not null then delete from vault.secrets where id = sid; end if;
  delete from meetings.google_link;
  return jsonb_build_object('linked', false);
end $$;

-- ---------- server only (edge function meeting-notes) ----------
create function public.meeting_google_begin(p_admin uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare n uuid;
begin
  if not meetings.service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and (a.role = 'super_admin'
                 or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'super_admin')))
    then raise exception 'ربط حساب جوجل للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
  delete from meetings.google_states where created_at < now() - interval '1 day';
  insert into meetings.google_states(created_by) values (p_admin) returning nonce into n;
  return n;
end $$;
create function public.meeting_google_finish(p_nonce uuid, p_email text, p_refresh_token text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare st meetings.google_states%rowtype; sid uuid;
begin
  if not meetings.service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  select * into st from meetings.google_states where nonce = p_nonce for update;
  if not found or st.used_at is not null or st.created_at < now() - interval '15 minutes' then raise exception 'رابط الربط انتهى — دوس «اربط» تاني'; end if;
  if coalesce(p_refresh_token, '') = '' then raise exception 'جوجل ما ادّاش صلاحية دايمة — افصل التطبيق من حساب جوجل ودوس «اربط» تاني'; end if;
  update meetings.google_states set used_at = now() where nonce = p_nonce;
  select id into sid from vault.secrets where name = 'swnw_meetings_google';
  if sid is null then perform vault.create_secret(p_refresh_token, 'swnw_meetings_google', 'الاجتماعات — قراءة ملخصات جيميناي من Drive بس');
  else perform vault.update_secret(sid, p_refresh_token); end if;
  insert into meetings.google_link(id, email, linked_by, linked_at) values (1, lower(btrim(coalesce(p_email, ''))), st.created_by, now())
    on conflict (id) do update set email = excluded.email, linked_by = excluded.linked_by, linked_at = excluded.linked_at;
  return jsonb_build_object('email', lower(btrim(coalesce(p_email, ''))));
end $$;
create function public.meeting_google_token() returns text language plpgsql stable security definer set search_path = pg_catalog, public, vault as $$
begin
  if not meetings.service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  return (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'swnw_meetings_google' limit 1);
end $$;

revoke all on function public.meeting_list(), public.meeting_import(jsonb), public.meeting_detail(uuid), public.meeting_assign(uuid, uuid),
  public.meeting_check(uuid, boolean), public.meeting_item_remove(uuid), public.meeting_send_tasks(uuid, timestamptz), public.meeting_remove(uuid),
  public.meeting_done_unseen(), public.meeting_seen(uuid), public.meeting_google_status(), public.meeting_google_unlink(),
  public.meeting_google_begin(uuid), public.meeting_google_finish(uuid, text, text), public.meeting_google_token() from public, anon;
grant execute on function public.meeting_list(), public.meeting_import(jsonb), public.meeting_detail(uuid), public.meeting_assign(uuid, uuid),
  public.meeting_check(uuid, boolean), public.meeting_item_remove(uuid), public.meeting_send_tasks(uuid, timestamptz), public.meeting_remove(uuid),
  public.meeting_done_unseen(), public.meeting_seen(uuid), public.meeting_google_status(), public.meeting_google_unlink() to authenticated;
revoke all on function public.meeting_google_begin(uuid), public.meeting_google_finish(uuid, text, text), public.meeting_google_token() from authenticated;
grant execute on function public.meeting_google_begin(uuid), public.meeting_google_finish(uuid, text, text), public.meeting_google_token() to service_role;

notify pgrst, 'reload schema';
commit;
