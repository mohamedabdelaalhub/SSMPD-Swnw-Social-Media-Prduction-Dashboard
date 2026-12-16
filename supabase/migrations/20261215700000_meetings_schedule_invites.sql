-- «الاجتماعات» الجزء التاني: تحديد الاجتماع + الدعوات والتذكير + «الاجتماع بدأ دلوقتي» + الحضور + المتابعة (owner 2026-12-15:
-- «انت بعتلي شاشات وانا وافقت عليها مانزلتش ليه» → build the rest of the approved sample https://claude.ai/artifact/Ca99QQcGYftCEG2PMLMdXz,
-- screens 1, 2, 3 and 6; screens 4 and 5 (Gemini summary → checklist) shipped in 20261215300000).
--   * A manager (super admin / general manager, the same people as part 1) sets a meeting: title, kind (شغل / مقترحات / تدريب), day and
--     time (Egypt time), length, repeat (no / weekly / every two weeks), the Google Meet link, who is invited and the agenda. The agenda
--     starts by itself with «متابعة اللي فات»: the steps of the last summary still open and its «محتاجة نقاش تاني» lines.
--   * Every invited person gets: the invite when it is set, a reminder a day before (with «لسه ما ردّيتش» for those who did not answer),
--     a last one 15 minutes before, and «الاجتماع بدأ دلوقتي» at the start. Each shows as a card in the corner, in the 🔔 bell and as a
--     device notification while the dashboard is open. Each person answers «هحضر» or «معتذر» (a reason is required, the managers see it).
--   * At the start a large message stays until the person presses «ادخل الاجتماع» (opens Meet, the join time is saved), «هتأخر 5 دقايق»
--     (comes back after 5 minutes) or «مش هقدر أحضر» (reason required). The manager sees who came, who was late and by how much, and why.
--   * After the meeting the manager links its Gemini summary (part 1); a meeting with Gemini on and no summary 2 hours after it ends
--     reminds the one who set it. A repeating meeting makes the next one by itself when it ends (same people, same link).
--   * Follow-up: «فكّر المتأخرين» sends each person with a late meeting task the usual «overdue» task notice.
-- New tables (closed; RPCs only): meetings.schedules, meetings.invites, meetings.notices, meetings.ticker.
-- RPCs (the user's JWT):
--   managers: meeting_schedule_options, meeting_schedule_save, meeting_schedule_cancel, meeting_schedules, meeting_schedule_detail,
--             meeting_schedule_link, meeting_nudge_late
--   any active account (only meetings they are invited to): meeting_my, meeting_invite, meeting_rsvp, meeting_join, meeting_late,
--             meeting_absent, meeting_notice_done
-- Reminders: meetings.tick() every minute through pg_cron (job «meetings-tick-1m»), and as a fallback from meeting_my when the last run
-- is older than 90 seconds. The bell: public.personal_home_inbox is wrapped (same pattern as 20261212780000) to add «📅» lines.
-- Nothing existing changes behaviour. Rollback: supabase/rollbacks/20261215700000_meetings_schedule_invites.rollback.sql
begin;

do $$ begin
  if to_regclass('meetings.schedules') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('meetings.meetings') is null or to_regprocedure('meetings.mgr()') is null then
    raise exception 'الجزء الأول من الاجتماعات (20261215300000) لازم يتطبق الأول';
  end if;
  if to_regclass('public.task_notifications') is null then raise exception 'جدول إشعارات المهام مش موجود'; end if;
end $$;

create table meetings.schedules(
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 200),
  kind text not null default 'work' check (kind in ('work', 'proposals', 'training')),
  starts_at timestamptz not null,
  duration_min int not null default 60 check (duration_min between 10 and 480),
  repeat text not null default 'none' check (repeat in ('none', 'weekly', 'biweekly')),
  meet_url text check (meet_url is null or meet_url ~ '^https://meet\.google\.com/[A-Za-z0-9-]{3,60}([?][A-Za-z0-9=&_.-]{0,200})?$'),
  agenda jsonb not null default '[]'::jsonb check (jsonb_typeof(agenda) = 'array' and jsonb_array_length(agenda) <= 30),
  gemini boolean not null default true,
  status text not null default 'scheduled' check (status in ('scheduled', 'cancelled')),
  calendar_event_id text check (calendar_event_id is null or calendar_event_id ~ '^[A-Za-z0-9_-]{5,1024}$'),
  previous_id uuid references meetings.schedules(id) on delete set null,
  summary_id uuid references meetings.meetings(id) on delete set null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());
create unique index schedules_next on meetings.schedules(previous_id) where previous_id is not null;
create index schedules_start on meetings.schedules(starts_at);

create table meetings.invites(
  schedule_id uuid not null references meetings.schedules(id) on delete cascade,
  admin_id uuid not null references public.admins(id) on delete cascade,
  rsvp text not null default 'none' check (rsvp in ('none', 'yes', 'no')),
  rsvp_reason text check (rsvp_reason is null or length(rsvp_reason) <= 300),
  rsvp_at timestamptz,
  joined_at timestamptz,
  late_note text check (late_note is null or length(late_note) <= 80),
  snooze_until timestamptz,
  absent_reason text check (absent_reason is null or length(absent_reason) <= 300),
  absent_at timestamptz,
  primary key (schedule_id, admin_id));
create index invites_admin on meetings.invites(admin_id);

create table meetings.notices(
  id uuid primary key default gen_random_uuid(),
  schedule_id uuid not null references meetings.schedules(id) on delete cascade,
  admin_id uuid not null references public.admins(id) on delete cascade,
  kind text not null check (kind in ('invite', 'changed', 'day', 'soon', 'start', 'cancelled', 'no_summary')),
  message text not null check (length(message) <= 400),
  at timestamptz not null default now(),
  read_at timestamptz,
  toast_done_at timestamptz,
  unique (schedule_id, admin_id, kind));
create index notices_admin on meetings.notices(admin_id, at desc);

create table meetings.ticker(id int primary key default 1 check (id = 1), last_at timestamptz);
insert into meetings.ticker(id, last_at) values (1, null);

alter table meetings.schedules enable row level security;
alter table meetings.invites enable row level security;
alter table meetings.notices enable row level security;
alter table meetings.ticker enable row level security;
revoke all on meetings.schedules, meetings.invites, meetings.notices, meetings.ticker from public, anon, authenticated;

-- ---------- helpers (not callable by clients) ----------
create function meetings.time_txt(t timestamptz) returns text language sql stable set search_path = pg_catalog as $$
  select ltrim(to_char(t at time zone 'Africa/Cairo', 'HH12:MI'), '0')
    || case when extract(hour from t at time zone 'Africa/Cairo') < 12 then ' ص' else ' م' end
$$;
-- «الأحد 27 ديسمبر · 6:00 م» in Egypt time, English digits
create function meetings.when_txt(t timestamptz) returns text language sql stable set search_path = pg_catalog as $$
  select (array['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'])[extract(dow from t at time zone 'Africa/Cairo')::int + 1]
    || ' ' || extract(day from t at time zone 'Africa/Cairo')::int || ' '
    || (array['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'])[extract(month from t at time zone 'Africa/Cairo')::int]
    || ' · ' || meetings.time_txt(t)
$$;
create function meetings.active(p uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = p and a.active)
$$;
-- the open steps and «needs more discussion» lines of the summary before a meeting: its agenda starts with them
create function meetings.carry(p_before timestamptz, p_previous uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with src as (
    select m.* from meetings.meetings m
     where m.id = coalesce((select s.summary_id from meetings.schedules s where s.id = p_previous),
                           (select m2.id from meetings.meetings m2 where coalesce(m2.held_at, m2.created_at) < coalesce(p_before, now())
                             order by coalesce(m2.held_at, m2.created_at) desc limit 1)))
  select case when not exists (select 1 from src) then null else (
    select jsonb_build_object('meeting_id', src.id, 'title', src.title,
      'open', (select count(*) from meetings.items i left join public.tasks t on t.id = i.task_id
                where i.meeting_id = src.id and i.kind = 'step' and not (i.done or coalesce(t.status, '') in ('done', 'cancelled'))),
      'pending', coalesce((select jsonb_agg(i.title order by i.sort_order) from meetings.items i where i.meeting_id = src.id and i.kind = 'pending'), '[]'::jsonb))
    from src) end
$$;
create function meetings.kind_txt(k text) returns text language sql immutable as $$
  select case k when 'proposals' then 'مقترحات' when 'training' then 'تدريب' else 'شغل' end
$$;
-- one notice per person and kind; p_again re-sends (unread again) when the meeting changed
create function meetings.notify(p_schedule uuid, p_kind text, p_again boolean default false) returns int language plpgsql security definer set search_path = pg_catalog, public as $$
declare s meetings.schedules%rowtype; n int;
begin
  select * into s from meetings.schedules where id = p_schedule;
  if not found then return 0; end if;
  if p_kind = 'no_summary' then
    insert into meetings.notices(schedule_id, admin_id, kind, message)
      select s.id, s.created_by, 'no_summary', left('مالقيتش ملخص جيميناي لاجتماع «' || s.title || '». ضيفه عشان يتحول لتشيك ليست.', 400)
       where meetings.active(s.created_by)
      on conflict (schedule_id, admin_id, kind) do nothing;
    get diagnostics n = row_count; return n;
  end if;
  insert into meetings.notices(schedule_id, admin_id, kind, message)
    select s.id, v.admin_id, p_kind, left(case p_kind
        when 'invite' then 'عندك اجتماع مع الإدارة: «' || s.title || '» ' || meetings.when_txt(s.starts_at)
        when 'changed' then 'اتغيّر اجتماع «' || s.title || '»: بقى ' || meetings.when_txt(s.starts_at)
        when 'day' then 'تذكير: اجتماع «' || s.title || '» بكرة ' || meetings.when_txt(s.starts_at)
                        || case when v.rsvp = 'none' then '. لسه ما ردّيتش على الدعوة.' else '' end
        when 'soon' then 'اجتماع «' || s.title || '» كمان ربع ساعة (' || meetings.time_txt(s.starts_at) || '). جهّز نفسك.'
        when 'start' then 'اجتماع «' || s.title || '» بدأ دلوقتي. ادخل.'
        when 'cancelled' then 'اتلغى اجتماع «' || s.title || '» (' || meetings.when_txt(s.starts_at) || ')'
      end, 400)
      from meetings.invites v
     where v.schedule_id = s.id and meetings.active(v.admin_id)
       and (p_kind in ('invite', 'changed', 'cancelled') or v.rsvp <> 'no')
       and (p_kind not in ('invite', 'changed', 'cancelled') or v.admin_id <> s.created_by)
    on conflict (schedule_id, admin_id, kind) do update set message = excluded.message, at = now(), read_at = null, toast_done_at = null
      where p_again;
  get diagnostics n = row_count; return n;
end $$;

-- the reminders, the next meeting of a repeating one, and «no summary yet». Runs every minute (cron) or from meeting_my.
create function meetings.tick() returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare s meetings.schedules%rowtype; nx uuid; st timestamptz; step interval; made int := 0; sent int := 0; k int;
begin
  if not pg_try_advisory_xact_lock(hashtext('meetings.tick')) then return jsonb_build_object('skipped', true); end if;
  update meetings.ticker set last_at = now() where id = 1;
  for s in select * from meetings.schedules where status = 'scheduled'
             and starts_at between now() - interval '8 hours' and now() + interval '1 day 1 minute' loop
    if now() >= s.starts_at - interval '1 day' and now() < s.starts_at - interval '15 minutes' and s.created_at < s.starts_at - interval '1 day' then
      sent := sent + meetings.notify(s.id, 'day'); end if;
    if now() >= s.starts_at - interval '15 minutes' and now() < s.starts_at and s.created_at < s.starts_at - interval '15 minutes' then
      sent := sent + meetings.notify(s.id, 'soon'); end if;
    if now() >= s.starts_at and now() < s.starts_at + make_interval(mins => s.duration_min) then
      sent := sent + meetings.notify(s.id, 'start'); end if;
  end loop;
  -- a repeating meeting that ended makes the next one (same people, link and agenda lines), with a new invite
  for s in select * from meetings.schedules x where x.status = 'scheduled' and x.repeat <> 'none'
             and x.starts_at + make_interval(mins => x.duration_min) <= now() and x.starts_at > now() - interval '60 days'
             and not exists (select 1 from meetings.schedules n where n.previous_id = x.id) loop
    step := case s.repeat when 'weekly' then interval '7 days' else interval '14 days' end;
    st := s.starts_at + step;
    while st <= now() loop st := st + step; end loop;
    insert into meetings.schedules(title, kind, starts_at, duration_min, repeat, meet_url, agenda, gemini, previous_id, created_by)
      values (s.title, s.kind, st, s.duration_min, s.repeat, s.meet_url, s.agenda, s.gemini, s.id, s.created_by)
      returning id into nx;
    insert into meetings.invites(schedule_id, admin_id, rsvp, rsvp_at)
      select nx, v.admin_id, case when v.admin_id = s.created_by then 'yes' else 'none' end, case when v.admin_id = s.created_by then now() end
        from meetings.invites v where v.schedule_id = s.id and meetings.active(v.admin_id);
    sent := sent + meetings.notify(nx, 'invite');
    made := made + 1;
  end loop;
  -- Gemini on, ended 2 hours ago, no summary linked: remind the one who set it (once)
  for s in select * from meetings.schedules x where x.status = 'scheduled' and x.gemini and x.summary_id is null
             and x.starts_at + make_interval(mins => x.duration_min) + interval '2 hours' <= now()
             and x.starts_at > now() - interval '7 days' loop
    k := meetings.notify(s.id, 'no_summary'); sent := sent + k;
  end loop;
  return jsonb_build_object('made', made, 'sent', sent);
end $$;
create function meetings.maybe_tick() returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from meetings.ticker where id = 1 and (last_at is null or last_at < now() - interval '90 seconds')) then
    perform meetings.tick();
  end if;
end $$;

create function meetings.invite_row(v meetings.invites, s meetings.schedules) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('admin_id', v.admin_id, 'name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = v.admin_id),
    'organizer', v.admin_id = s.created_by, 'rsvp', v.rsvp, 'rsvp_reason', v.rsvp_reason, 'rsvp_at', v.rsvp_at,
    'joined_at', v.joined_at, 'late_min', case when v.joined_at is not null then greatest(0, floor(extract(epoch from v.joined_at - s.starts_at) / 60))::int end,
    'late_note', v.late_note, 'absent_reason', v.absent_reason, 'absent_at', v.absent_at)
$$;
create function meetings.schedule_row(s meetings.schedules) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', s.id, 'title', s.title, 'kind', s.kind, 'kind_txt', meetings.kind_txt(s.kind), 'starts_at', s.starts_at,
    'ends_at', s.starts_at + make_interval(mins => s.duration_min), 'duration_min', s.duration_min, 'repeat', s.repeat, 'meet_url', s.meet_url,
    'agenda', s.agenda, 'gemini', s.gemini, 'status', s.status, 'calendar_event_id', s.calendar_event_id, 'when_txt', meetings.when_txt(s.starts_at),
    'started', now() >= s.starts_at, 'ended', now() >= s.starts_at + make_interval(mins => s.duration_min),
    'summary_id', s.summary_id, 'created_by', s.created_by,
    'created_by_name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = s.created_by),
    'invited', (select count(*) from meetings.invites v where v.schedule_id = s.id),
    'yes', (select count(*) from meetings.invites v where v.schedule_id = s.id and v.rsvp = 'yes'),
    'no', (select count(*) from meetings.invites v where v.schedule_id = s.id and (v.rsvp = 'no' or v.absent_at is not null)),
    'joined', (select count(*) from meetings.invites v where v.schedule_id = s.id and v.joined_at is not null),
    'carry', meetings.carry(s.starts_at, s.previous_id))
$$;

revoke all on function meetings.when_txt(timestamptz), meetings.time_txt(timestamptz), meetings.active(uuid), meetings.carry(timestamptz, uuid),
  meetings.kind_txt(text), meetings.notify(uuid, text, boolean), meetings.tick(), meetings.maybe_tick(),
  meetings.invite_row(meetings.invites, meetings.schedules), meetings.schedule_row(meetings.schedules) from public, anon, authenticated;

-- ---------- managers ----------
create function public.meeting_schedule_options() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'تحديد الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  return jsonb_build_object('me', public.my_admin_id(),
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(a.name, ''), a.email),
        'roles', (select jsonb_agg(distinct r) from (select a.role r union all select x.role from public.admin_extra_roles x where x.admin_id = a.id) rr where r is not null)
      ) order by coalesce(nullif(a.name, ''), a.email))
      from public.admins a where a.active and coalesce(a.role, '') <> 'ai_assistant'), '[]'::jsonb),
    'carry', meetings.carry(now(), null),
    'last', (select jsonb_build_object('title', s.title, 'duration_min', s.duration_min, 'invitees',
               (select jsonb_agg(v.admin_id) from meetings.invites v where v.schedule_id = s.id))
               from meetings.schedules s where s.status = 'scheduled' order by s.created_at desc limit 1));
end $$;

-- p: {id?, title, kind, starts_at, duration_min, repeat, meet_url, calendar_event_id, agenda:[text], gemini, invitees:[uuid]}
create function public.meeting_schedule_save(p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s meetings.schedules%rowtype; sid uuid := nullif(p ->> 'id', '')::uuid; ttl text; st timestamptz;
  ids uuid[]; ag jsonb; url text; moved boolean := false; added int := 0; e text;
begin
  if me is null or not meetings.mgr() then raise exception 'تحديد الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'بيانات الاجتماع ناقصة'; end if;
  ttl := left(btrim(regexp_replace(coalesce(p ->> 'title', ''), '\s+', ' ', 'g')), 200);
  if length(ttl) < 2 then raise exception 'اكتب عنوان الاجتماع'; end if;
  begin st := (p ->> 'starts_at')::timestamptz; exception when others then st := null; end;
  if st is null then raise exception 'اختار اليوم والساعة'; end if;
  url := nullif(btrim(coalesce(p ->> 'meet_url', '')), '');
  if url is not null and url !~ '^https://meet\.google\.com/[A-Za-z0-9-]{3,60}([?][A-Za-z0-9=&_.-]{0,200})?$' then
    raise exception 'لينك الاجتماع لازم يكون لينك جوجل ميت (https://meet.google.com/…)'; end if;
  select coalesce(jsonb_agg(left(btrim(regexp_replace(x, '\s+', ' ', 'g')), 200)), '[]'::jsonb) into ag
    from jsonb_array_elements_text(case when jsonb_typeof(p -> 'agenda') = 'array' then p -> 'agenda' else '[]'::jsonb end) x
   where length(btrim(x)) >= 2;
  if jsonb_array_length(ag) > 30 then raise exception 'الأجندة 30 بند بالكتير'; end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into ids
    from jsonb_array_elements_text(case when jsonb_typeof(p -> 'invitees') = 'array' then p -> 'invitees' else '[]'::jsonb end) x;
  ids := array(select distinct u from unnest(ids || me) u);
  if cardinality(ids) < 2 then raise exception 'اختار مين المدعوين'; end if;
  if cardinality(ids) > 80 then raise exception '80 مدعو بالكتير'; end if;
  if exists (select 1 from unnest(ids) u where not meetings.active(u)) then raise exception 'في حساب من المدعوين مش نشط'; end if;
  e := nullif(btrim(coalesce(p ->> 'calendar_event_id', '')), '');

  if sid is null then
    if st < now() - interval '5 minutes' then raise exception 'الميعاد ده فات، اختار ميعاد جاي'; end if;
    insert into meetings.schedules(title, kind, starts_at, duration_min, repeat, meet_url, agenda, gemini, calendar_event_id, created_by)
      values (ttl, coalesce(nullif(p ->> 'kind', ''), 'work'), st, coalesce(nullif(p ->> 'duration_min', '')::int, 60),
              coalesce(nullif(p ->> 'repeat', ''), 'none'), url, ag, coalesce((p ->> 'gemini')::boolean, true), e, me)
      returning * into s;
    insert into meetings.invites(schedule_id, admin_id, rsvp, rsvp_at)
      select s.id, u, case when u = me then 'yes' else 'none' end, case when u = me then now() end from unnest(ids) u;
    added := meetings.notify(s.id, 'invite');
    return jsonb_build_object('id', s.id, 'invited', cardinality(ids) - 1, 'notified', added);
  end if;

  select * into s from meetings.schedules where id = sid for update;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  if s.status <> 'scheduled' then raise exception 'الاجتماع ده اتلغى'; end if;
  if now() >= s.starts_at + make_interval(mins => s.duration_min) then raise exception 'الاجتماع ده خلص، مينفعش يتعدّل'; end if;
  moved := st is distinct from s.starts_at or url is distinct from s.meet_url;
  update meetings.schedules set title = ttl, kind = coalesce(nullif(p ->> 'kind', ''), kind), starts_at = st,
      duration_min = coalesce(nullif(p ->> 'duration_min', '')::int, duration_min), repeat = coalesce(nullif(p ->> 'repeat', ''), repeat),
      meet_url = url, agenda = ag, gemini = coalesce((p ->> 'gemini')::boolean, gemini), calendar_event_id = coalesce(e, calendar_event_id),
      updated_at = now()
   where id = sid returning * into s;
  delete from meetings.notices n where n.schedule_id = sid and not (n.admin_id = any(ids));
  delete from meetings.invites v where v.schedule_id = sid and not (v.admin_id = any(ids));
  with ins as (insert into meetings.invites(schedule_id, admin_id) select sid, u from unnest(ids) u on conflict do nothing returning admin_id)
  select count(*) into added from ins;
  if moved then
    delete from meetings.notices where schedule_id = sid and kind in ('day', 'soon', 'start');
    update meetings.invites set snooze_until = null where schedule_id = sid;
    perform meetings.notify(sid, 'changed', true);
    -- the new people got «changed»; give them the invite instead
    delete from meetings.notices n where n.schedule_id = sid and n.kind = 'changed'
      and not exists (select 1 from meetings.notices o where o.schedule_id = sid and o.admin_id = n.admin_id and o.kind = 'invite');
  end if;
  perform meetings.notify(sid, 'invite');
  return jsonb_build_object('id', sid, 'invited', cardinality(ids) - 1, 'added', added, 'moved', moved);
end $$;

create function public.meeting_schedule_cancel(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare s meetings.schedules%rowtype; n int;
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'تحديد الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into s from meetings.schedules where id = p_id for update;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  if s.status = 'cancelled' then return jsonb_build_object('id', s.id, 'cancelled', true, 'notified', 0); end if;
  if now() >= s.starts_at then raise exception 'الاجتماع ده بدأ خلاص، مينفعش يتلغى'; end if;
  update meetings.schedules set status = 'cancelled', updated_at = now() where id = p_id;
  delete from meetings.notices where schedule_id = p_id and kind in ('invite', 'changed', 'day', 'soon');
  n := meetings.notify(p_id, 'cancelled', true);
  return jsonb_build_object('id', s.id, 'cancelled', true, 'notified', n, 'calendar_event_id', s.calendar_event_id);
end $$;

create function public.meeting_schedules() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'تحديد الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(meetings.schedule_row(s) order by s.starts_at) from meetings.schedules s
    where s.starts_at > now() - interval '30 days' and (s.status = 'scheduled' or s.starts_at > now() - interval '1 day')), '[]'::jsonb);
end $$;

create function public.meeting_schedule_detail(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s meetings.schedules%rowtype;
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'تحديد الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  select * into s from meetings.schedules where id = p_id;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  return meetings.schedule_row(s) || jsonb_build_object(
    'invites', coalesce((select jsonb_agg(meetings.invite_row(v, s) order by v.admin_id = s.created_by desc, v.rsvp = 'none', v.rsvp_at)
                         from meetings.invites v where v.schedule_id = s.id), '[]'::jsonb),
    'summary', (select jsonb_build_object('id', m.id, 'title', m.title, 'completed_at', m.completed_at) from meetings.meetings m where m.id = s.summary_id),
    'next', (select jsonb_build_object('id', n.id, 'starts_at', n.starts_at, 'when_txt', meetings.when_txt(n.starts_at)) from meetings.schedules n where n.previous_id = s.id));
end $$;

-- the Gemini summary of a held meeting (added through part 1) → linked to it
create function public.meeting_schedule_link(p_schedule uuid, p_meeting uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'تحديد الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  if not exists (select 1 from meetings.meetings where id = p_meeting) then raise exception 'الملخص ده مش موجود'; end if;
  update meetings.schedules set summary_id = p_meeting, updated_at = now() where id = p_schedule;
  if not found then raise exception 'الاجتماع ده مش موجود'; end if;
  update meetings.notices set read_at = coalesce(read_at, now()), toast_done_at = coalesce(toast_done_at, now())
   where schedule_id = p_schedule and kind = 'no_summary';
  return jsonb_build_object('schedule_id', p_schedule, 'summary_id', p_meeting);
end $$;

-- «فكّر المتأخرين»: the usual «overdue» task notice (once a day per task) for every late task of this meeting
create function public.meeting_nudge_late(p_meeting uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare n int;
begin
  if public.my_admin_id() is null or not meetings.mgr() then raise exception 'الاجتماعات للمديرين بس' using errcode = '42501'; end if;
  if not exists (select 1 from meetings.meetings where id = p_meeting) then raise exception 'الاجتماع ده مش موجود'; end if;
  insert into public.task_notifications(recipient_id, task_id, kind, message)
    select t.assignee_id, t.id, 'overdue', left('تذكير من الإدارة: مهمة الاجتماع «' || t.title || '» متأخرة. خلّصها أو اكتب إيه اللي موقفها.', 1000)
      from meetings.items i join public.tasks t on t.id = i.task_id
     where i.meeting_id = p_meeting and t.due_at < now() and t.status not in ('done', 'cancelled') and meetings.active(t.assignee_id)
    on conflict do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('sent', n);
end $$;

-- ---------- every invited person ----------
create function public.meeting_my() returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or not meetings.active(me) then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  begin perform meetings.maybe_tick(); exception when others then null; end;
  return jsonb_build_object(
    'notices', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'message', n.message, 'at', n.at,
        'schedule_id', s.id, 'title', s.title, 'when_txt', meetings.when_txt(s.starts_at), 'starts_at', s.starts_at,
        'rsvp', v.rsvp) order by n.at desc)
      from meetings.notices n join meetings.schedules s on s.id = n.schedule_id left join meetings.invites v on v.schedule_id = s.id and v.admin_id = me
      where n.admin_id = me and n.toast_done_at is null and n.kind <> 'start' and n.at > now() - interval '3 days'), '[]'::jsonb),
    'live', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'starts_at', s.starts_at, 'time_txt', meetings.time_txt(s.starts_at),
        'meet_url', s.meet_url, 'organizer', s.created_by = me,
        'organizer_name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = s.created_by),
        'invited', (select count(*) from meetings.invites x where x.schedule_id = s.id),
        'inside', (select count(*) from meetings.invites x where x.schedule_id = s.id and x.joined_at is not null)) order by s.starts_at)
      from meetings.schedules s join meetings.invites v on v.schedule_id = s.id and v.admin_id = me
      where s.status = 'scheduled' and now() >= s.starts_at and now() < s.starts_at + make_interval(mins => s.duration_min)
        and v.joined_at is null and v.absent_at is null and v.rsvp <> 'no' and (v.snooze_until is null or v.snooze_until <= now())), '[]'::jsonb));
end $$;

create function public.meeting_invite(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s meetings.schedules%rowtype; v meetings.invites%rowtype;
begin
  if me is null or not meetings.active(me) then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  select * into s from meetings.schedules where id = p_id;
  select * into v from meetings.invites where schedule_id = p_id and admin_id = me;
  if s.id is null or (v.admin_id is null and not meetings.mgr()) then raise exception 'الاجتماع ده مش ليك' using errcode = '42501'; end if;
  update meetings.notices set read_at = coalesce(read_at, now()) where schedule_id = p_id and admin_id = me and kind <> 'start';
  return meetings.schedule_row(s) - 'calendar_event_id' - 'created_by' || jsonb_build_object('invited_me', v.admin_id is not null,
    'mine', case when v.admin_id is not null then meetings.invite_row(v, s) end);
end $$;

create function public.meeting_rsvp(p_id uuid, p_yes boolean, p_reason text default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s meetings.schedules%rowtype; r text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
begin
  if me is null or not meetings.active(me) then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  select * into s from meetings.schedules where id = p_id;
  if not found or not exists (select 1 from meetings.invites where schedule_id = p_id and admin_id = me) then raise exception 'الاجتماع ده مش ليك' using errcode = '42501'; end if;
  if s.status <> 'scheduled' then raise exception 'الاجتماع ده اتلغى'; end if;
  if now() >= s.starts_at + make_interval(mins => s.duration_min) then raise exception 'الاجتماع ده خلص'; end if;
  if not coalesce(p_yes, false) and coalesce(length(r), 0) < 3 then raise exception 'اكتب سبب الاعتذار (الإدارة بتشوفه قبل الاجتماع)'; end if;
  update meetings.invites set rsvp = case when p_yes then 'yes' else 'no' end, rsvp_reason = case when p_yes then null else r end, rsvp_at = now()
   where schedule_id = p_id and admin_id = me;
  update meetings.notices set read_at = coalesce(read_at, now()), toast_done_at = coalesce(toast_done_at, now())
   where schedule_id = p_id and admin_id = me and kind in ('invite', 'changed', 'day');
  return jsonb_build_object('rsvp', case when p_yes then 'yes' else 'no' end);
end $$;

create function public.meeting_join(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s meetings.schedules%rowtype; v meetings.invites%rowtype;
begin
  if me is null or not meetings.active(me) then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  select * into s from meetings.schedules where id = p_id;
  select * into v from meetings.invites where schedule_id = p_id and admin_id = me for update;
  if s.id is null or v.admin_id is null then raise exception 'الاجتماع ده مش ليك' using errcode = '42501'; end if;
  if s.status <> 'scheduled' then raise exception 'الاجتماع ده اتلغى'; end if;
  if s.meet_url is null then raise exception 'لينك الاجتماع لسه ما اتحطش، اسأل الإدارة'; end if;
  if now() >= s.starts_at - interval '15 minutes' and now() < s.starts_at + make_interval(mins => s.duration_min) and v.joined_at is null then
    update meetings.invites set joined_at = now(), absent_at = null, absent_reason = null, snooze_until = null,
        rsvp = case when rsvp = 'none' then 'yes' else rsvp end
     where schedule_id = p_id and admin_id = me;
  end if;
  update meetings.notices set read_at = coalesce(read_at, now()), toast_done_at = coalesce(toast_done_at, now()) where schedule_id = p_id and admin_id = me;
  return jsonb_build_object('meet_url', s.meet_url);
end $$;

create function public.meeting_late(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or not meetings.active(me) then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  update meetings.invites set late_note = 'هتأخر 5 دقايق', snooze_until = now() + interval '5 minutes' where schedule_id = p_id and admin_id = me;
  if not found then raise exception 'الاجتماع ده مش ليك' using errcode = '42501'; end if;
  return jsonb_build_object('snooze_until', now() + interval '5 minutes');
end $$;

create function public.meeting_absent(p_id uuid, p_reason text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
begin
  if me is null or not meetings.active(me) then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if coalesce(length(r), 0) < 3 then raise exception 'اكتب السبب (الإدارة بتشوفه)'; end if;
  update meetings.invites set absent_reason = r, absent_at = now(), snooze_until = null where schedule_id = p_id and admin_id = me and joined_at is null;
  if not found then raise exception 'الاجتماع ده مش ليك، أو دخلته خلاص' using errcode = '42501'; end if;
  update meetings.notices set read_at = coalesce(read_at, now()), toast_done_at = coalesce(toast_done_at, now()) where schedule_id = p_id and admin_id = me;
  return jsonb_build_object('absent', true);
end $$;

create function public.meeting_notice_done(p_ids uuid[]) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n int;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if coalesce(cardinality(p_ids), 0) > 50 then raise exception '50 بالكتير'; end if;
  update meetings.notices set toast_done_at = coalesce(toast_done_at, now()) where admin_id = me and id = any(coalesce(p_ids, '{}'));
  get diagnostics n = row_count;
  return jsonb_build_object('done', n);
end $$;

revoke all on function public.meeting_schedule_options(), public.meeting_schedule_save(jsonb), public.meeting_schedule_cancel(uuid),
  public.meeting_schedules(), public.meeting_schedule_detail(uuid), public.meeting_schedule_link(uuid, uuid), public.meeting_nudge_late(uuid),
  public.meeting_my(), public.meeting_invite(uuid), public.meeting_rsvp(uuid, boolean, text), public.meeting_join(uuid), public.meeting_late(uuid),
  public.meeting_absent(uuid, text), public.meeting_notice_done(uuid[]) from public, anon;
grant execute on function public.meeting_schedule_options(), public.meeting_schedule_save(jsonb), public.meeting_schedule_cancel(uuid),
  public.meeting_schedules(), public.meeting_schedule_detail(uuid), public.meeting_schedule_link(uuid, uuid), public.meeting_nudge_late(uuid),
  public.meeting_my(), public.meeting_invite(uuid), public.meeting_rsvp(uuid, boolean, text), public.meeting_join(uuid), public.meeting_late(uuid),
  public.meeting_absent(uuid, text), public.meeting_notice_done(uuid[]) to authenticated;

-- ---------- the 🔔 bell: «📅» lines (same wrapping as 20261212780000) ----------
create function meetings.inbox_feed() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); rd text[] := '{}'; out_rows jsonb;
begin
  if me is null then return '[]'::jsonb; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'select coalesce(array_agg(notice_key), ''{}'') from public.personal_notice_reads where admin_id = $1 and notice_key like ''mtg:%''' into rd using me; end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', 'mtg:' || n.id, 'type', 'meeting', 'id', n.schedule_id, 'at', n.at,
           'native_read', n.read_at is not null, 'message', '📅 ' || n.message,
           'read', n.read_at is not null or ('mtg:' || n.id) = any(rd)) order by n.at desc), '[]'::jsonb)
    into out_rows
    from (select * from meetings.notices where admin_id = me and at > now() - interval '14 days' order by at desc limit 30) n;
  return out_rows;
end $$;
create function meetings.inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := meetings.inbox_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base -> 'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base -> 'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n ->> 'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n ->> 'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n ->> 'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base ->> 'limited')::boolean, false) or jsonb_array_length(base -> 'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function meetings.inbox_feed(), meetings.inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no «📅» lines in the bell'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_meetings;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select meetings.inbox_merge(clinic_finance.home_inbox_before_meetings())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_meetings() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    create schema if not exists clinic_finance;
    alter function public.personal_home_inbox() rename to home_inbox_before_meetings;
    alter function public.home_inbox_before_meetings() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select meetings.inbox_merge(clinic_finance.home_inbox_before_meetings())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_meetings() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no «📅» lines in the bell'; end if;
end $$;

-- ---------- every minute ----------
do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('meetings-tick-1m', '* * * * *', 'select meetings.tick()');
  else raise notice 'pg_cron not installed: reminders run from meeting_my (when someone has the dashboard open)'; end if;
end $$;

notify pgrst, 'reload schema';
commit;
