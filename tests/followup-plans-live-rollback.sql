-- Live dry-run of 20261224440000_followup_plans.sql (needs 20261224360000 applied). ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. The only bookings are the
-- throwaway ones of the V and K rows, nothing is sent, and no patient, phone, note or doctor is read out: the INFO rows are COUNTS only. The doctor's saves are tried on ONE booking of today that belongs to a plain doctor account, chosen inside
-- and never printed (its rows vanish with the ROLLBACK); when there is none today, those steps say so. The old patients' function is run as a dry-run only.
-- Output: ONE table, FAILURES FIRST. tests/followup-plans-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
savepoint followup_plans_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
create temp table was as select md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) || md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.follow_up_link_booking()'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.follow_up_link(uuid,uuid,uuid)'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.doctor_follow_ups(uuid)'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.doctor_follow_ups_save(uuid,jsonb,uuid)'::regprocedure)) f, md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) || ' ' || coalesce(md5(pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)'))), 'no wall') fw, (select count(*) from clinic_reception.follow_ups) n, (select count(*) from clinic_reception.appointments) a;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.doctor_day_before_care(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.doctor_day_before_followups(text,jsonb)') is null or to_regprocedure('clinic_reception.follow_up_link(uuid,uuid,uuid)') is null then raise exception 'طبّق «مواعيد المتابعة» (20261224360000) الأول'; end if;
  if to_regclass('clinic_reception.weekly_slots') is null or to_regclass('clinic_reception.schedule_exceptions') is null or to_regprocedure('clinic_reception.consult_kind(text)') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

-- ---------------------------------------------------------------- 1. records
create table if not exists clinic_reception.care_plans(
  id uuid primary key default gen_random_uuid(),
  token uuid unique,                       -- made by the screen: the same plan sent twice is one plan
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  provider_id uuid not null references clinic_reception.providers(id),
  kind text not null check (kind in ('series', 'surgery', 'physio', 'laser', 'service')),
  title text check (title is null or length(title) <= 120),
  every_days int check (every_days between 1 and 120),
  days int[],                              -- physiotherapy: days of the week, 0 = Sunday
  total int check (total between 1 and 200),
  starts_on date, ends_on date,
  auto boolean not null default false,
  status text not null default 'active' check (status in ('active', 'ended', 'replaced', 'declined')),
  decision text check (decision in ('repeat', 'end')),
  repeat_of uuid references clinic_reception.care_plans(id),
  source_appointment_id uuid references clinic_reception.appointments(id),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists care_plans_patient_idx on clinic_reception.care_plans(patient_id, kind, status);
alter table clinic_reception.care_plans enable row level security;
revoke all on clinic_reception.care_plans from public, anon, authenticated;

alter table clinic_reception.follow_ups
  add column if not exists plan_id uuid references clinic_reception.care_plans(id),
  add column if not exists kind text not null default 'date',
  add column if not exists title text,
  add column if not exists place text not null default 'centre',
  add column if not exists seq int,
  add column if not exists undated boolean not null default false,   -- a requested service: no day yet, due_date = the day it was asked for
  add column if not exists auto boolean not null default false,
  add column if not exists moves int not null default 0,
  add column if not exists needs_call boolean not null default false,
  add column if not exists missed_on date,
  add column if not exists with_plan boolean not null default false, -- closed because the patient declined the rest of the plan
  add column if not exists source_ref uuid;                          -- the lab / radiology request of the patient's file
alter table clinic_reception.follow_ups drop constraint if exists follow_ups_kind_check;
alter table clinic_reception.follow_ups add constraint follow_ups_kind_check check (kind in ('date', 'series', 'surgery', 'after_surgery', 'consult', 'physio', 'laser', 'lab', 'radiology', 'service'));
alter table clinic_reception.follow_ups drop constraint if exists follow_ups_place_check;
alter table clinic_reception.follow_ups add constraint follow_ups_place_check check (place in ('centre', 'outside'));
create unique index if not exists follow_ups_request_idx on clinic_reception.follow_ups(source_ref) where source_ref is not null;
create index if not exists follow_ups_plan_idx on clinic_reception.follow_ups(plan_id) where plan_id is not null;
alter table clinic_reception.follow_up_events drop constraint if exists follow_up_events_kind_check;
alter table clinic_reception.follow_up_events add constraint follow_up_events_kind_check check (kind in ('created', 'attempt', 'postponed', 'booked', 'closed', 'reopened', 'note', 'missed', 'place'));
-- applied again after a rollback: what the rollback paused waits again
update clinic_reception.follow_ups set status = 'open', close_reason = null where kind <> 'date' and status = 'closed' and close_reason = 'متوقفة مؤقتًا (رجوع نسخة)';

-- ---------------------------------------------------------------- 2. rules
create function clinic_reception.care_defaults() returns jsonb language sql immutable set search_path = pg_catalog as $$
  select '{"consult_after":14, "physio_days":[6,1,3], "physio_weeks":4, "laser_every":21, "laser_move":7, "laser_moves":2, "seen_before":14}'::jsonb $$;
create function clinic_reception.care_outside() returns text language sql immutable set search_path = pg_catalog as $$ select 'خارج المركز'::text $$;
create function clinic_reception.care_dept(p_department text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when d ~ '(طبيعي|physio)' then 'physio' when d ~ 'جراح' then null when d ~ '(ليزر|تجميل|جلدي|نحت|laser|derma|cosm)' then 'laser'
              when d ~ '(تحاليل|معمل|مختبر|(^| )lab)' then 'lab' when d ~ '(اشعه|سونار|radio|x-?ray)' then 'radiology' end
    from (select translate(lower(btrim(coalesce(p_department, ''))), 'أإآةى', 'اااهي') d) x $$;
-- a treatment session (not an examination, a consultation or a follow-up) of physiotherapy or laser / cosmetic
create function clinic_reception.care_session(p_department text, p_name text) returns text language sql immutable set search_path = pg_catalog, clinic_reception as $$
  select case when clinic_reception.consult_kind(p_name) is null and clinic_reception.care_dept(p_department) in ('physio', 'laser') then clinic_reception.care_dept(p_department) end $$;

-- the doctor's next working day from a day on: not a day off, and a day he works (his weekly hours or an open day); with no hours recorded at all: any day but Friday
create function clinic_reception.care_workday(p_provider uuid, p_day date, p_taken date[] default '{}') returns date
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date := p_day; weekly boolean := exists (select 1 from clinic_reception.weekly_slots where provider_id = p_provider);
begin
  for i in 0..60 loop
    if d <> all(coalesce(p_taken, '{}'))
       and not exists (select 1 from clinic_reception.schedule_exceptions e where e.provider_id = p_provider and e.kind = 'off' and e.cancelled_at is null and d between e.from_date and e.to_date)
       and (case when weekly then exists (select 1 from clinic_reception.weekly_slots s where s.provider_id = p_provider and s.dow = extract(dow from d)) else extract(dow from d) <> 5 end
            or exists (select 1 from clinic_reception.availability v where v.provider_id = p_provider and v.starts_at >= d::timestamp at time zone 'Africa/Cairo' and v.starts_at < (d + 1)::timestamp at time zone 'Africa/Cairo'))
    then return d; end if;
    d := d + 1;
  end loop;
  return p_day;
end $$;

-- «يحتاج متابعة»: waiting, at the centre, late or due within two weeks; of several undated sessions only the next one
create function clinic_reception.care_waits(f clinic_reception.follow_ups, p_today date) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select f.status = 'open' and f.place = 'centre' and case when f.undated then f.plan_id is null or not exists (select 1 from clinic_reception.follow_ups o where o.plan_id = f.plan_id and o.status = 'open' and o.seq < f.seq)
    else f.due_date <= p_today + (clinic_reception.care_defaults()->>'seen_before')::int
      -- a session nobody confirmed is not asked about any more once the next one of the plan is due too: one late item a plan, not dozens
      and not (f.kind in ('physio', 'series') and f.due_date < p_today and exists (select 1 from clinic_reception.follow_ups o where o.plan_id = f.plan_id and o.status in ('open', 'booked') and o.due_date > f.due_date and o.due_date < p_today)) end $$;
create function clinic_reception.care_row(p_id uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('kind', f.kind, 'title', case when f.title is not null and clinic_reception.follow_up_text_hidden() then '••••' else f.title end, 'seq', f.seq, 'total', (select p.total from clinic_reception.care_plans p where p.id = f.plan_id), 'undated', f.undated, 'auto', f.auto, 'moves', f.moves,
    'needs_call', f.needs_call, 'in_plan', f.plan_id is not null, 'plan_id', f.plan_id, 'movable', f.doctor_request and f.kind not in ('date', 'surgery') and not f.undated)
    from clinic_reception.follow_ups f where f.id = p_id $$;

create or replace function clinic_reception.follow_up_link(p_id uuid, p_appointment uuid, p_me uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare f clinic_reception.follow_ups%rowtype;
begin
  select * into f from clinic_reception.follow_ups where id = p_id for update;
  if f.id is null then return false; end if;
  if f.booked_appointment_id = p_appointment then return true; end if;
  if f.status <> 'open' or not exists (select 1 from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = f.workspace_id and a.patient_id = f.patient_id
       and (a.provider_id = f.provider_id or f.kind in ('physio', 'laser', 'lab', 'radiology', 'service', 'surgery')) and a.status not in ('cancelled', 'no_show')) then return false; end if;
  -- the automatic link may have given this booking to another date a moment ago: that one waits again
  with x as (update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, updated_at = now() where booked_appointment_id = p_appointment and status = 'booked' returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'reopened', p_appointment::text, p_me from x;
  update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = p_appointment, needs_call = false, updated_at = now() where id = f.id;
  insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'booked', p_appointment::text, p_me);
  return true;
end $$;

create or replace function clinic_reception.doctor_follow_ups(p_appointment uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select f.id, f.due_date, f.note, f.status, f.close_reason, f.source_appointment_id src, b.starts_at booked_at, b.status booking
               from clinic_reception.appointments a join clinic_reception.follow_ups f on f.workspace_id = a.workspace_id and f.patient_id = a.patient_id and f.doctor_request and f.kind = 'date'
               join clinic_reception.providers pr on pr.id = f.provider_id left join clinic_reception.appointments b on b.id = f.booked_appointment_id
              where a.id = p_appointment and f.close_reason is distinct from clinic_reception.doctor_follow_up_removed() and pr.doctor_key in (select k from public.report_my_doctor_keys() k)),
       j as (select x.src, x.due_date, jsonb_build_object('id', x.id, 'date', x.due_date, 'reason', x.note, 'status', x.status, 'close_reason', x.close_reason, 'booking', x.booking,
                'booked_day', to_char(x.booked_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'booked_time', to_char(x.booked_at at time zone 'Africa/Cairo', 'HH24:MI')) o from x)
  select jsonb_build_object('today', (now() at time zone 'Africa/Cairo')::date,
    'visit', (select coalesce(jsonb_agg(o order by due_date), '[]') from j where src = p_appointment),
    'past', (select coalesce(jsonb_agg(o order by due_date desc), '[]') from (select * from j where src <> p_appointment order by due_date desc limit 20) z))
$$;

create or replace function clinic_reception.doctor_follow_ups_save(p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; today date := (now() at time zone 'Africa/Cairo')::date; it jsonb; days date[] := '{}'; keep uuid[] := '{}'; d date; v uuid; b uuid; f record;
  why text := left(nullif(btrim(coalesce(p->>'reason', '')), ''), 300);
begin
  if p_me is null or not clinic_reception.doctor_day_own(p_appointment) then raise exception 'هذه الحالة ليست من حالاتك اليوم' using errcode = '42501'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' then raise exception 'مواعيد المتابعة غير صالحة'; end if;
  if jsonb_array_length(p->'items') > 12 then raise exception 'أقصى عدد لمواعيد المتابعة 12'; end if;
  select * into a from clinic_reception.appointments where id = p_appointment;
  perform 1 from clinic_reception.follow_ups where source_appointment_id = a.id and doctor_request and kind = 'date' order by id for update;
  for it in select * from jsonb_array_elements(p->'items') loop
    begin d := (it->>'date')::date; v := nullif(it->>'id', '')::uuid; exception when others then raise exception 'مواعيد المتابعة غير صالحة'; end;
    if v is not null then keep := keep || v; continue; end if;   -- already saved (reception may have booked or closed it meanwhile: it stays as it is)
    if d is null or d <= today then raise exception 'اختر يوم متابعة بعد اليوم'; end if;
    if d > today + 730 then raise exception 'يوم المتابعة بعيد جدًا (أقصاه سنتان)'; end if;
    if d <> all(days) then days := days || d; end if;
  end loop;
  -- taken off by the doctor: only what is still waiting, and only of this visit
  for f in select id, due_date from clinic_reception.follow_ups where source_appointment_id = a.id and doctor_request and kind = 'date' and status = 'open' and id <> all(keep) and due_date <> all(days) loop
    update clinic_reception.follow_ups set status = 'closed', close_reason = clinic_reception.doctor_follow_up_removed(), updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'closed', clinic_reception.doctor_follow_up_removed(), p_me);
  end loop;
  with x as (update clinic_reception.follow_ups set note = why, updated_at = now() where source_appointment_id = a.id and doctor_request and kind = 'date' and status = 'open' and note is distinct from why returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'note', left(why, 200), p_me from x;
  foreach d in array days loop
    if exists (select 1 from clinic_reception.follow_ups where source_appointment_id = a.id and doctor_request and kind = 'date' and due_date = d and status in ('open', 'booked')) then continue; end if;   -- sent twice: once
    insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, note, source_appointment_id, created_by, doctor_request) values (a.workspace_id, a.patient_id, a.provider_id, d, why, a.id, p_me, true) returning id into v;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v, 'created', to_char(d, 'YYYY-MM-DD'), p_me);
    -- reception had already booked him with this doctor on that very day
    select o.id into b from clinic_reception.appointments o where o.workspace_id = a.workspace_id and o.patient_id = a.patient_id and o.provider_id = a.provider_id and o.status = 'booked' and o.id <> a.id
       and o.starts_at >= d::timestamp at time zone 'Africa/Cairo' and o.starts_at < (d + 1)::timestamp at time zone 'Africa/Cairo'
       and not exists (select 1 from clinic_reception.follow_ups z where z.booked_appointment_id = o.id) order by o.starts_at limit 1;
    if b is not null then perform clinic_reception.follow_up_link(v, b, p_me); end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- 3. writing items and plans (internal)
create function clinic_reception.care_add(p_plan uuid, p_workspace uuid, p_patient uuid, p_provider uuid, p_kind text, p_due date, p_seq int, p_title text, p_source uuid, p_auto boolean, p_me uuid, p_undated boolean default false, p_place text default 'centre', p_ref uuid default null)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid; out_ boolean := p_place = 'outside';
begin
  insert into clinic_reception.follow_ups(plan_id, workspace_id, patient_id, provider_id, kind, due_date, seq, title, source_appointment_id, auto, created_by, undated, place, source_ref, doctor_request, status, close_reason)
    values (p_plan, p_workspace, p_patient, p_provider, p_kind, p_due, p_seq, left(p_title, 120), p_source, p_auto, p_me, p_undated, p_place, p_ref, true, case when out_ then 'closed' else 'open' end, case when out_ then clinic_reception.care_outside() end)
    on conflict (source_ref) where source_ref is not null do nothing returning id into v;
  if v is not null then insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v, 'created', p_kind || ' ' || to_char(p_due, 'YYYY-MM-DD'), p_me); end if;
  return v;
end $$;
-- the doctor takes a plan off, or a new one takes its place: what is still waiting closes and shows nowhere; what reception booked stays
create function clinic_reception.care_plan_close(p_plan uuid, p_status text, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  update clinic_reception.care_plans set status = p_status, updated_at = now() where id = p_plan and status = 'active';
  with x as (update clinic_reception.follow_ups set status = 'closed', close_reason = clinic_reception.doctor_follow_up_removed(), updated_at = now() where plan_id = p_plan and (status = 'open' or place = 'outside') returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'closed', clinic_reception.doctor_follow_up_removed(), p_me from x;
end $$;
-- the patient does not want the rest of it (reception): the later items count only when their day comes
create function clinic_reception.care_plan_declined(p_plan uuid, p_reason text, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  update clinic_reception.care_plans set status = 'declined', updated_at = now() where id = p_plan and status = 'active';
  with x as (update clinic_reception.follow_ups set status = 'closed', close_reason = p_reason, with_plan = true, updated_at = now() where plan_id = p_plan and status = 'open' returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'closed', p_reason, p_me from x;
end $$;

create function clinic_reception.care_plan_make(p_workspace uuid, p_patient uuid, p_provider uuid, p_source uuid, p jsonb, p_auto boolean, p_me uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare today date := (now() at time zone 'Africa/Cairo')::date; k text := p->>'kind'; v uuid; tok uuid; e int; n int; m int; d date; stop date; first date; want date[] := '{}'; got date[] := '{}'; dw int[]; ttl text := left(nullif(btrim(coalesce(p->>'title', '')), ''), 120); par uuid; old record; done_n int; last_done date;
begin
  begin
    tok := nullif(p->>'token', '')::uuid; e := nullif(p->>'every', '')::int; n := nullif(p->>'total', '')::int; m := nullif(p->>'months', '')::int; first := nullif(p->>'start', '')::date; par := nullif(p->>'repeat_of', '')::uuid;
    select array_agg(distinct x::int) into dw from jsonb_array_elements_text(case when jsonb_typeof(p->'days') = 'array' then p->'days' else '[]' end) x;
  exception when others then raise exception 'بيانات الخطة غير صالحة'; end;
  if tok is not null then select id into v from clinic_reception.care_plans where token = tok; if v is not null then return v; end if; end if;   -- sent twice: once
  if m is not null and m not between 1 and 24 then raise exception 'مدة الخطة من شهر إلى 24 شهرًا'; end if;

  if k = 'series' then
    if e is null or e not between 1 and 120 or m is null then raise exception 'حدّد تكرار الزيارات ومدتها'; end if;
    stop := (today + make_interval(months => m))::date; d := today + e;
    while d <= stop loop want := want || d; d := d + e; if cardinality(want) > 60 then raise exception 'أقصى عدد للزيارات المتكررة 60'; end if; end loop;
    if cardinality(want) = 0 then raise exception 'المدة أقصر من أول زيارة'; end if;
  elsif k = 'surgery' then
    begin first := nullif(p->>'date', '')::date; select array_agg(distinct x::date order by x::date) into want from jsonb_array_elements_text(case when jsonb_typeof(p->'after') = 'array' then p->'after' else '[]' end) x; exception when others then raise exception 'بيانات الإجراء غير صالحة'; end;
    if ttl is null then raise exception 'اكتب اسم الإجراء'; end if;
    if first is null or first <= today or first > today + 730 then raise exception 'اختر تاريخ الإجراء بعد اليوم'; end if;
    want := coalesce(want, '{}'); if cardinality(want) > 12 then raise exception 'أقصى عدد للمتابعة بعد الإجراء 12'; end if;
    if exists (select 1 from unnest(want) x where x <= first or x > first + 730) then raise exception 'المتابعة تكون بعد تاريخ الإجراء'; end if;
  elsif k = 'physio' then
    first := coalesce(first, today + 1); if first <= today and not p_auto or first > today + 180 then raise exception 'اختر تاريخ بداية بعد اليوم'; end if;
    if dw is null or cardinality(dw) not between 1 and 7 or exists (select 1 from unnest(dw) x where x not between 0 and 6) then raise exception 'اختر أيام الجلسات'; end if;
    if m is null and nullif(p->>'weeks', '') is null then raise exception 'حدّد مدة الخطة'; end if;
    stop := case when m is not null then (first + make_interval(months => m))::date else first + 7 * least(greatest((p->>'weeks')::int, 1), 52) end; d := first;
    while d < stop loop if extract(dow from d)::int = any(dw) then want := want || d; end if; d := d + 1; end loop;
    if cardinality(want) not between 1 and 200 then raise exception 'أقصى عدد لجلسات الخطة 200'; end if;
  elsif k = 'laser' then
    e := coalesce(e, (clinic_reception.care_defaults()->>'laser_every')::int);
    if e not between 7 and 120 or (n is null and not p_auto) or n not between 1 and 24 then raise exception 'حدّد عدد الجلسات والمدة بينها'; end if;
  elsif k = 'service' then
    n := coalesce(n, 1); if ttl is null then raise exception 'اكتب الخدمة المطلوبة'; end if; if n not between 1 and 60 then raise exception 'عدد الجلسات من 1 إلى 60'; end if;
  else raise exception 'نوع الخطة غير معروف'; end if;

  if k = 'laser' then   -- one running plan: the doctor's numbers replace the automatic ones, the sessions done stay counted
    select id into v from clinic_reception.care_plans where patient_id = p_patient and kind = 'laser' and status = 'active' order by created_at desc limit 1 for update;
    if v is not null then
      update clinic_reception.care_plans set every_days = e, total = n, auto = p_auto, token = coalesce(tok, token), updated_at = now() where id = v;
      select count(*) filter (where f.status = 'booked' and b.starts_at <= now()), max((b.starts_at at time zone 'Africa/Cairo')::date) filter (where f.status = 'booked' and b.starts_at <= now()) into done_n, last_done
        from clinic_reception.follow_ups f left join clinic_reception.appointments b on b.id = f.booked_appointment_id where f.plan_id = v;
      if n is not null and done_n >= n then perform clinic_reception.care_plan_close(v, 'ended', p_me);
      elsif not exists (select 1 from clinic_reception.follow_ups f join clinic_reception.appointments b on b.id = f.booked_appointment_id where f.plan_id = v and f.status = 'booked' and b.starts_at > now()) then
        d := clinic_reception.care_workday(p_provider, greatest(coalesce(last_done, today) + e, today + 1));
        update clinic_reception.follow_ups set due_date = d, updated_at = now() where plan_id = v and status = 'open' and moves = 0;
        if not exists (select 1 from clinic_reception.follow_ups where plan_id = v and status = 'open') then perform clinic_reception.care_add(v, p_workspace, p_patient, p_provider, 'laser', d, (select coalesce(max(seq), 0) + 1 from clinic_reception.follow_ups where plan_id = v), null, p_source, p_auto, p_me); end if;
      end if;
      return v;
    end if;
  elsif k = 'physio' and par is null then
    for old in select id from clinic_reception.care_plans where patient_id = p_patient and kind = 'physio' and status = 'active' for update loop perform clinic_reception.care_plan_close(old.id, 'replaced', p_me); end loop;
  end if;
  if par is not null then
    update clinic_reception.care_plans set decision = 'repeat', updated_at = now() where id = par and patient_id = p_patient and kind = k; if not found then raise exception 'الخطة السابقة غير موجودة'; end if;
  end if;

  insert into clinic_reception.care_plans(token, workspace_id, patient_id, provider_id, kind, title, every_days, days, total, auto, repeat_of, source_appointment_id, created_by)
    values (tok, p_workspace, p_patient, p_provider, k, ttl, e, dw, case when k in ('series', 'physio') then cardinality(want) when k = 'surgery' then null else n end, p_auto, par, p_source, p_me) returning id into v;
  if k in ('series', 'physio') then
    n := 0; foreach d in array want loop d := clinic_reception.care_workday(p_provider, d, got); got := got || d; end loop;
    foreach d in array (select array_agg(x order by x) from unnest(got) x) loop n := n + 1; perform clinic_reception.care_add(v, p_workspace, p_patient, p_provider, k, d, n, null, p_source, p_auto, p_me); end loop;
  elsif k = 'surgery' then
    perform clinic_reception.care_add(v, p_workspace, p_patient, p_provider, 'surgery', first, 0, ttl, p_source, false, p_me); n := 0;
    foreach d in array want loop n := n + 1; d := clinic_reception.care_workday(p_provider, d, got); got := got || d; perform clinic_reception.care_add(v, p_workspace, p_patient, p_provider, 'after_surgery', d, n, ttl, p_source, false, p_me); end loop;
  elsif k = 'laser' then
    d := clinic_reception.care_workday(p_provider, coalesce(greatest(first, today + 1), today + e)); perform clinic_reception.care_add(v, p_workspace, p_patient, p_provider, 'laser', d, 1, null, p_source, p_auto, p_me);
  else
    for i in 1..n loop perform clinic_reception.care_add(v, p_workspace, p_patient, p_provider, 'service', today, i, ttl, p_source, false, p_me, true, case when p->>'place' = 'outside' then 'outside' else 'centre' end); end loop;
  end if;
  update clinic_reception.care_plans set starts_on = (select min(due_date) from clinic_reception.follow_ups where plan_id = v), ends_on = (select max(due_date) from clinic_reception.follow_ups where plan_id = v) where id = v;
  return v;
end $$;

-- the lab and radiology requests this doctor wrote today in the patient's file → one item each; a request deleted there leaves the list
create function clinic_reception.care_requests_sync(p_appointment uuid, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; arch uuid; r record; today date := (now() at time zone 'Africa/Cairo')::date; ttl text;
begin
  select * into a from clinic_reception.appointments where id = p_appointment; select patient_id into arch from clinic_reception.patients where id = a.patient_id;
  if arch is null then return; end if;
  for r in select id, 'lab' k, tests l, others_text o, created_at from public.patient_lab_requests where patient_id = arch and created_by = p_me and (created_at at time zone 'Africa/Cairo')::date = today
     union all select id, 'radiology', items, others_text, created_at from public.patient_radiology_requests where patient_id = arch and created_by = p_me and (created_at at time zone 'Africa/Cairo')::date = today order by created_at loop
    select case when jsonb_typeof(r.l) = 'array' and jsonb_array_length(r.l) > 0 then (select string_agg(x, '، ') from (select x from jsonb_array_elements_text(r.l) with ordinality t(x, i) order by i limit 3) z)
        || case when jsonb_array_length(r.l) > 3 then ' +' || (jsonb_array_length(r.l) - 3) else '' end else nullif(btrim(r.o), '') end into ttl;
    ttl := left(coalesce(ttl, case r.k when 'lab' then 'تحاليل' else 'أشعة' end), 120);
    if exists (select 1 from clinic_reception.follow_ups where source_ref = r.id) then update clinic_reception.follow_ups set title = ttl where source_ref = r.id and title is distinct from ttl;
    else perform clinic_reception.care_add(null, a.workspace_id, a.patient_id, a.provider_id, r.k, today, 1, ttl, a.id, false, p_me, true, 'centre', r.id); end if;
  end loop;
  with x as (update clinic_reception.follow_ups f set status = 'closed', close_reason = clinic_reception.doctor_follow_up_removed(), updated_at = now()
      where f.source_appointment_id = a.id and f.source_ref is not null and f.status <> 'booked' and f.close_reason is distinct from clinic_reception.doctor_follow_up_removed()
        and not exists (select 1 from public.patient_lab_requests q where q.id = f.source_ref) and not exists (select 1 from public.patient_radiology_requests q where q.id = f.source_ref) returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'closed', clinic_reception.doctor_follow_up_removed(), p_me from x;
end $$;

-- ---------------------------------------------------------------- 4. adherence
create function clinic_reception.care_items(p_appointment uuid) returns table(id uuid, plan_id uuid, kind text, seq int, title text, due date, day date, grp text, state text, src uuid, moves int, missed_on date)
language sql stable security definer set search_path = pg_catalog, public as $$
  with a as (select x.*, rp.patient_id arch from clinic_reception.appointments x join clinic_reception.patients rp on rp.id = x.patient_id where x.id = p_appointment), t as (select (now() at time zone 'Africa/Cairo')::date d),
  x as (select f.*, a.arch, (b.starts_at at time zone 'Africa/Cairo')::date bday, b.status bst,
          case when f.kind in ('lab', 'radiology') then 'tests' when f.kind in ('physio', 'laser', 'service') then 'sessions' else 'visits' end g,
          (f.kind not in ('physio', 'laser', 'service', 'lab', 'radiology') and b.status = 'arrived') or b.status = 'completed'
            or exists (select 1 from clinic_reception.visits v join clinic_reception.orders o on o.visit_id = v.id where v.appointment_id = b.id and o.status = 'completed') is_done
     from a join clinic_reception.follow_ups f on f.workspace_id = a.workspace_id and f.patient_id = a.patient_id and f.doctor_request
     join clinic_reception.providers pr on pr.id = f.provider_id left join clinic_reception.appointments b on b.id = f.booked_appointment_id
    where f.close_reason is distinct from clinic_reception.doctor_follow_up_removed() and pr.doctor_key in (select k from public.report_my_doctor_keys() k))
  select x.id, x.plan_id, x.kind, x.seq, x.title, x.due_date, coalesce(x.bday, x.due_date), x.g,
    case when x.place = 'outside' then case when x.kind in ('lab', 'radiology') and exists (select 1 from public.patient_files pf where pf.patient_id = x.arch and pf.category = case x.kind when 'lab' then 'lab_result' else 'radiology' end and pf.uploaded_at > x.created_at) then 'done' else 'outside' end
         when x.status = 'closed' then case when x.with_plan and x.due_date > t.d then 'off' else 'declined' end
         when x.status = 'booked' then case when x.is_done then 'done' when x.missed_on is not null or x.bst = 'no_show' or x.bday < t.d then 'missed' else 'later' end
         when x.missed_on is not null then 'missed'
         when not x.undated and x.due_date >= t.d then 'later' else 'unconfirmed' end, x.source_appointment_id, x.moves, x.missed_on
    from x cross join t $$;

-- ---------------------------------------------------------------- 5. the doctor's sheet
create function clinic_reception.doctor_care(p_appointment uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; s clinic_reception.services%rowtype; today date := (now() at time zone 'Africa/Cairo')::date; df jsonb := clinic_reception.care_defaults(); g text; ck text; plans jsonb; reqs jsonb; adh jsonb; auto jsonb; keys text[] := array(select k from public.report_my_doctor_keys() k);
begin
  select * into a from clinic_reception.appointments where id = p_appointment; select * into s from clinic_reception.services where id = a.service_id;
  g := clinic_reception.care_dept(s.department); if g not in ('physio', 'laser') then g := null; end if; ck := clinic_reception.consult_kind(s.name);
  select coalesce(jsonb_agg(z.o order by z.at), '[]') into plans from (
    select p.created_at at, jsonb_build_object('id', p.id, 'kind', p.kind, 'title', p.title, 'every', p.every_days, 'days', p.days, 'total', coalesce(p.total, i.n), 'open_end', p.kind = 'laser' and p.total is null, 'auto', p.auto, 'status', p.status, 'decision', p.decision,
        'from', i.first, 'to', i.last, 'left', i.left_n, 'done', i.done_n, 'weeks', case when p.kind = 'physio' then round((i.last - i.first + 1) / 7.0) end, 'mine_today', p.source_appointment_id = a.id,
        'remind', p.kind = 'physio' and p.status = 'active' and p.decision is null and i.last >= today - 30 and i.last - today <= least(14, (i.last - i.first) / 4 + 1),
        'items', case when p.kind = 'physio' then null else i.items end) o
      from clinic_reception.care_plans p
      cross join lateral (select count(*) n, min(f.due_date) first, max(f.due_date) last, count(*) filter (where (f.status = 'open' and f.due_date >= today) or (f.status = 'booked' and b.starts_at > now())) left_n,
            count(*) filter (where b.status = 'completed' or exists (select 1 from clinic_reception.visits v join clinic_reception.orders o on o.visit_id = v.id where v.appointment_id = b.id and o.status = 'completed')) done_n,
            jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'seq', f.seq, 'date', coalesce((b.starts_at at time zone 'Africa/Cairo')::date, f.due_date), 'moves', f.moves, 'missed_on', f.missed_on, 'needs_call', f.needs_call,
              'state', case when f.status = 'closed' then 'declined' when f.status = 'open' then 'proposed' when b.status = 'completed' or b.status = 'arrived' then 'done' when b.status = 'no_show' then 'missed' else 'booked' end) order by f.seq) items
          from clinic_reception.follow_ups f left join clinic_reception.appointments b on b.id = f.booked_appointment_id where f.plan_id = p.id and f.close_reason is distinct from clinic_reception.doctor_follow_up_removed()) i
     where p.workspace_id = a.workspace_id and p.patient_id = a.patient_id and p.kind <> 'service' and p.status in ('active', 'declined') and i.n > 0 and (i.last >= today - 30 or i.left_n > 0)
       and (p.kind = g or exists (select 1 from clinic_reception.providers pr where pr.id = p.provider_id and pr.doctor_key = any(keys)))) z;
  select coalesce(jsonb_agg(z.o order by z.at, z.o->>'kind', z.o->>'title'), '[]') into reqs from (
    select min(f.created_at) at, jsonb_build_object('id', (array_agg(f.id order by f.seq))[1], 'kind', min(f.kind), 'title', min(f.title), 'count', count(*), 'place', min(f.place), 'fixed', bool_or(f.status = 'booked' or (f.status = 'closed' and f.place = 'centre')),
        'removable', min(f.kind) = 'service' and not bool_or(f.status = 'booked')) o
      from clinic_reception.follow_ups f where f.source_appointment_id = a.id and f.kind in ('lab', 'radiology', 'service') and f.close_reason is distinct from clinic_reception.doctor_follow_up_removed() group by coalesce(f.plan_id, f.id)) z;
  select jsonb_build_object('done', count(*) filter (where i.state = 'done'), 'due', count(*) filter (where i.state in ('done', 'missed', 'declined')), 'declined', count(*) filter (where i.state = 'declined'),
      'later', count(*) filter (where i.state = 'later'), 'unconfirmed', count(*) filter (where i.state = 'unconfirmed'),
      -- of the unconfirmed: a day was proposed and it passed (lab, radiology and a requested service have no day yet); the doctor is warned with this number (Dr. Dina 2026-12-25)
      'past', count(*) filter (where i.state = 'unconfirmed' and i.kind not in ('lab', 'radiology', 'service')), 'past_sessions', count(*) filter (where i.state = 'unconfirmed' and i.kind in ('physio', 'laser')), 'outside', count(*) filter (where i.state = 'outside'), 'all', count(*) filter (where i.state <> 'off'),
      'groups', jsonb_build_object('sessions', jsonb_build_array(count(*) filter (where i.grp = 'sessions' and i.state = 'done'), count(*) filter (where i.grp = 'sessions' and i.state in ('done', 'missed', 'declined'))),
        'tests', jsonb_build_array(count(*) filter (where i.grp = 'tests' and i.state = 'done'), count(*) filter (where i.grp = 'tests' and i.state in ('done', 'missed', 'declined'))),
        'visits', jsonb_build_array(count(*) filter (where i.grp = 'visits' and i.state = 'done'), count(*) filter (where i.grp = 'visits' and i.state in ('done', 'missed', 'declined')))),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('kind', q.kind, 'title', q.title, 'seq', q.seq, 'day', q.day, 'state', q.state) order by q.day desc), '[]')
                  from (select * from clinic_reception.care_items(a.id) c where c.state <> 'off' and c.src is distinct from a.id order by (c.state = 'later'), c.day desc limit 60) q))
    into adh from clinic_reception.care_items(a.id) i where i.src is distinct from a.id;   -- what is asked for today is not «the plan so far»
  if ck = 'K' and g is distinct from 'physio' then
    auto := jsonb_build_object('kind', 'consult', 'date', clinic_reception.care_workday(a.provider_id, today + (df->>'consult_after')::int),
      'off', exists (select 1 from clinic_reception.follow_ups f where f.source_appointment_id = a.id and f.kind = 'consult' and f.close_reason = clinic_reception.doctor_follow_up_removed()) , 'item', (select jsonb_build_object('id', f.id, 'date', f.due_date, 'status', f.status) from clinic_reception.follow_ups f where f.source_appointment_id = a.id and f.kind = 'consult' and f.close_reason is distinct from clinic_reception.doctor_follow_up_removed() limit 1),
      'busy', clinic_reception.care_has_next(a.id));
  end if;
  return jsonb_build_object('today', today, 'group', g, 'defaults', df, 'auto', auto, 'plans', plans, 'requests', reqs, 'adherence', adh);
end $$;

-- this doctor already sees the patient again: a date, a visit of a plan, or a booking with him
create function clinic_reception.care_has_next(p_appointment uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.appointments a where a.id = p_appointment and (
      exists (select 1 from clinic_reception.follow_ups f where f.patient_id = a.patient_id and f.provider_id = a.provider_id and f.doctor_request and f.kind not in ('lab', 'radiology', 'service', 'consult') and f.place = 'centre'
                and (f.status = 'open' and f.due_date >= (now() at time zone 'Africa/Cairo')::date or f.status = 'booked' and exists (select 1 from clinic_reception.appointments b where b.id = f.booked_appointment_id and b.starts_at > now() and b.status = 'booked')))
      or exists (select 1 from clinic_reception.appointments b where b.patient_id = a.patient_id and b.provider_id = a.provider_id and b.id <> a.id and b.status = 'booked' and b.starts_at > now()))) $$;

create function clinic_reception.doctor_care_save(p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; x jsonb; v uuid; f clinic_reception.follow_ups%rowtype; pl clinic_reception.care_plans%rowtype; g text; keys text[] := array(select k from public.report_my_doctor_keys() k);
begin
  if p_me is null or not clinic_reception.doctor_day_own(p_appointment) then raise exception 'هذه الحالة ليست من حالاتك اليوم' using errcode = '42501'; end if;
  select * into a from clinic_reception.appointments where id = p_appointment; perform 1 from clinic_reception.patients where id = a.patient_id for update;
  select clinic_reception.care_dept(s.department) into g from clinic_reception.services s where s.id = a.service_id;
  perform clinic_reception.care_requests_sync(a.id, p_me);
  for x in select * from jsonb_array_elements(case when jsonb_typeof(p->'close') = 'array' then p->'close' else '[]' end) loop   -- {plan, how: remove | end}
    begin v := (x->>'plan')::uuid; exception when others then raise exception 'بيانات الخطة غير صالحة'; end;
    select * into pl from clinic_reception.care_plans where id = v and patient_id = a.patient_id for update;
    if pl.id is null or not (pl.kind = g or exists (select 1 from clinic_reception.providers pr where pr.id = pl.provider_id and pr.doctor_key = any(keys))) then raise exception 'الخطة ليست من خططك' using errcode = '42501'; end if;
    if x->>'how' = 'end' then update clinic_reception.care_plans set decision = 'end', updated_at = now() where id = v;   -- «لا، إنهاء الخطة»: the sessions left stay, it is not repeated
    else perform clinic_reception.care_plan_close(v, 'ended', p_me); end if;
  end loop;
  if jsonb_typeof(p->'plans') = 'array' and jsonb_array_length(p->'plans') > 12 then raise exception 'عدد الخطط كبير'; end if;
  for x in select * from jsonb_array_elements(case when jsonb_typeof(p->'plans') = 'array' then p->'plans' else '[]' end) loop
    if x->>'token' is null then raise exception 'بيانات الخطة غير صالحة'; end if;
    perform clinic_reception.care_plan_make(a.workspace_id, a.patient_id, a.provider_id, a.id, x, false, p_me);
  end loop;
  for x in select * from jsonb_array_elements(case when jsonb_typeof(p->'requests') = 'array' then p->'requests' else '[]' end) loop   -- {id, place | remove}
    begin v := (x->>'id')::uuid; exception when others then raise exception 'الطلب غير صالح'; end;
    select * into f from clinic_reception.follow_ups where id = v and source_appointment_id = a.id and kind in ('lab', 'radiology', 'service') for update;
    if f.id is null then raise exception 'الطلب غير موجود'; end if;
    if coalesce((x->>'remove')::boolean, false) then if f.kind = 'service' and f.plan_id is not null then perform clinic_reception.care_plan_close(f.plan_id, 'ended', p_me); end if;
    elsif x->>'place' in ('centre', 'outside') then
      with z as (update clinic_reception.follow_ups set place = x->>'place', status = case x->>'place' when 'outside' then 'closed' else 'open' end, close_reason = case x->>'place' when 'outside' then clinic_reception.care_outside() end, updated_at = now()
          where (id = f.id or plan_id = f.plan_id) and place <> x->>'place' and (place = 'outside' or status = 'open') and close_reason is distinct from clinic_reception.doctor_follow_up_removed() returning id)
        insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'place', x->>'place', p_me from z;
    else raise exception 'اختر في المركز أو خارج المركز'; end if;
  end loop;
  if p ? 'no_follow_up' then perform clinic_reception.care_no_follow_up(a.id, coalesce((p->>'no_follow_up')::boolean, false), p_me); end if;
end $$;

-- «لا حاجة إلى متابعة» is kept as the consultation proposal taken off by the doctor, so finishing the visit does not make it again
create function clinic_reception.care_no_follow_up(p_appointment uuid, p_off boolean, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; v uuid;
begin
  select * into a from clinic_reception.appointments where id = p_appointment;
  if p_off then
    if not exists (select 1 from clinic_reception.follow_ups where source_appointment_id = a.id and kind = 'consult') then v := clinic_reception.care_add(null, a.workspace_id, a.patient_id, a.provider_id, 'consult', (now() at time zone 'Africa/Cairo')::date + 14, 1, null, a.id, true, p_me); end if;
    with x as (update clinic_reception.follow_ups set status = 'closed', close_reason = clinic_reception.doctor_follow_up_removed(), updated_at = now() where source_appointment_id = a.id and kind = 'consult' and status = 'open' returning id)
      insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'closed', clinic_reception.doctor_follow_up_removed(), p_me from x;
  else delete from clinic_reception.follow_ups where source_appointment_id = a.id and kind = 'consult' and status = 'closed' and close_reason = clinic_reception.doctor_follow_up_removed(); end if;
end $$;

-- the end of a visit in the doctor's sheet: the consultation after two weeks, or the usual physiotherapy plan when he drew none
create function clinic_reception.care_after_done(p_appointment uuid, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; s clinic_reception.services%rowtype; df jsonb := clinic_reception.care_defaults(); g text; ck text; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  select * into a from clinic_reception.appointments where id = p_appointment; select * into s from clinic_reception.services where id = a.service_id;
  g := clinic_reception.care_dept(s.department); ck := clinic_reception.consult_kind(s.name);
  if g = 'physio' then if ck is distinct from 'F' then perform clinic_reception.care_physio_auto(a.workspace_id, a.patient_id, a.provider_id, a.id, p_me); end if;
  elsif ck = 'K' and not exists (select 1 from clinic_reception.follow_ups where source_appointment_id = a.id and kind = 'consult') and not clinic_reception.care_has_next(a.id) then
    perform clinic_reception.care_add(null, a.workspace_id, a.patient_id, a.provider_id, 'consult', clinic_reception.care_workday(a.provider_id, today + (df->>'consult_after')::int), 1, null, a.id, true, p_me);
  end if;
end $$;
-- not when a plan ran in the last 30 days (its reminder asks the doctor) and not when the sessions were asked for by another doctor
create function clinic_reception.care_physio_auto(p_workspace uuid, p_patient uuid, p_provider uuid, p_source uuid, p_me uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare df jsonb := clinic_reception.care_defaults(); today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if exists (select 1 from clinic_reception.care_plans p where p.patient_id = p_patient and p.kind = 'physio' and coalesce(p.ends_on, p.created_at::date) >= today - 30)
     or exists (select 1 from clinic_reception.follow_ups f where f.patient_id = p_patient and f.kind = 'service' and f.place = 'centre' and f.status in ('open', 'booked') and f.title ~ 'طبيعي' and f.created_at > now() - interval '90 days') then return null; end if;
  return clinic_reception.care_plan_make(p_workspace, p_patient, p_provider, p_source, jsonb_build_object('kind', 'physio', 'days', df->'physio_days', 'weeks', df->'physio_weeks', 'start', today + 1), true, p_me);
end $$;

alter function public.doctor_day(text, jsonb) rename to doctor_day_before_care;
alter function public.doctor_day_before_care(text, jsonb) set schema clinic_reception;
create function public.doctor_day(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); r jsonb; appt uuid; me uuid := public.my_admin_id(); has_c boolean := p_action in ('note_save', 'done', 'care') and coalesce(jsonb_typeof(p_payload->'care') = 'object', false);
begin
  begin appt := nullif(p->>'appointment_id', '')::uuid; exception when others then appt := null; end;
  if p_action = 'care' and not has_c then raise exception 'إجراء غير معروف'; end if;
  if has_c then perform clinic_reception.doctor_care_save(appt, p->'care', me); end if;   -- first: a plan that is refused saves nothing and ends nothing
  if p_action = 'care' or (has_c and p_action = 'note_save' and not p ? 'follow_ups' and btrim(coalesce(p->>'note', '') || coalesce(p->>'diagnosis', '')) = ''
       and not exists (select 1 from clinic_reception.doctor_visit_notes n where n.appointment_id = appt)) then r := '{"ok": true}';   -- the plan only, no note written
  else r := clinic_reception.doctor_day_before_care(p_action, p - 'care'); end if;
  if p_action = 'done' or has_c or p ? 'follow_ups' then
    -- he wrote a follow-up after all: the automatic consultation of this visit goes away
    with x as (update clinic_reception.follow_ups set status = 'closed', close_reason = clinic_reception.doctor_follow_up_removed(), updated_at = now() where source_appointment_id = appt and kind = 'consult' and status = 'open'
         and exists (select 1 from clinic_reception.follow_ups o where o.source_appointment_id = appt and o.kind in ('date', 'series', 'surgery') and o.status in ('open', 'booked')) returning id)
      insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'closed', clinic_reception.doctor_follow_up_removed(), me from x;
  end if;
  -- {ended: false} = only the end of the visit was refused (20261224320000, owner 2026-12-25): what he wrote stays, and nothing is proposed for a visit that did not end
  if p_action = 'done' and r->>'ended' is distinct from 'false' then
    begin perform clinic_reception.care_requests_sync(appt, me); perform clinic_reception.care_after_done(appt, me);
    exception when others then raise warning 'care proposal skipped: %', sqlerrm; end;   -- never blocks the end of a visit
  end if;
  if has_c or p_action = 'patient' then r := coalesce(r, '{}') || jsonb_build_object('care', clinic_reception.doctor_care(appt)); end if;
  return r;
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;

-- ---------------------------------------------------------------- 6. a session was done / missed
create function clinic_reception.care_session_done() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; s clinic_reception.services%rowtype; g text; d text; pl clinic_reception.care_plans%rowtype; f uuid; me uuid; day date; n int; df jsonb := clinic_reception.care_defaults();
begin
  select * into s from clinic_reception.services where id = new.service_id; d := clinic_reception.care_dept(s.department); g := clinic_reception.care_session(s.department, s.name);
  if d is null then return new; end if;
  select b.* into a from clinic_reception.visits v join clinic_reception.appointments b on b.id = v.appointment_id where v.id = new.visit_id;
  me := coalesce(public.my_admin_id(), new.executed_by, new.created_by); day := (coalesce(new.completed_at, now()) at time zone 'Africa/Cairo')::date;
  if d in ('lab', 'radiology') then   -- a requested test done on any visit answers the request
    select id into f from clinic_reception.follow_ups where workspace_id = a.workspace_id and patient_id = a.patient_id and kind = d and place = 'centre' and status = 'open' order by created_at limit 1 for update;
    if f is not null and not exists (select 1 from clinic_reception.follow_ups where booked_appointment_id = a.id and kind = d) then
      update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = a.id, updated_at = now() where id = f; insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f, 'booked', a.id::text, me); end if;
    return new;
  end if;
  if g is null or exists (select 1 from clinic_reception.follow_ups where booked_appointment_id = a.id and kind = 'service') then return new; end if;
  if g = 'physio' then
    perform clinic_reception.care_physio_auto(a.workspace_id, a.patient_id, new.provider_id, a.id, me);
    if not exists (select 1 from clinic_reception.follow_ups where booked_appointment_id = a.id) then   -- came without a booking from the list: the nearest session of the week
      select x.id into f from clinic_reception.follow_ups x where x.patient_id = a.patient_id and x.kind = 'physio' and x.status = 'open' and x.source_appointment_id is distinct from a.id and abs(x.due_date - day) <= 3 order by abs(x.due_date - day) limit 1 for update;
      if f is not null then update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = a.id, updated_at = now() where id = f; insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f, 'booked', a.id::text, me); end if;
    end if;
    return new;
  end if;
  -- laser / cosmetic: this visit is one session of the running plan, and the next is proposed 21 days later
  select * into pl from clinic_reception.care_plans where patient_id = a.patient_id and kind = 'laser' and status = 'active' order by created_at desc limit 1 for update;
  if pl.id is null then
    insert into clinic_reception.care_plans(workspace_id, patient_id, provider_id, kind, every_days, auto, starts_on, source_appointment_id, created_by) values (a.workspace_id, a.patient_id, new.provider_id, 'laser', (df->>'laser_every')::int, true, day, a.id, me) returning * into pl;
  end if;
  select id into f from clinic_reception.follow_ups where plan_id = pl.id and booked_appointment_id = a.id;
  if f is null then
    select id into f from clinic_reception.follow_ups where plan_id = pl.id and status = 'open' order by seq limit 1 for update;
    if f is null then f := clinic_reception.care_add(pl.id, a.workspace_id, a.patient_id, pl.provider_id, 'laser', day, (select coalesce(max(seq), 0) + 1 from clinic_reception.follow_ups where plan_id = pl.id), null, pl.source_appointment_id, pl.auto, me); end if;
    update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = a.id, needs_call = false, updated_at = now() where id = f;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f, 'booked', a.id::text, me);
  end if;
  if exists (select 1 from clinic_reception.follow_ups o where o.plan_id = pl.id and o.id <> f and (o.status = 'open' or (o.status = 'booked' and exists (select 1 from clinic_reception.appointments b where b.id = o.booked_appointment_id and b.status = 'booked')))) then return new; end if;
  select count(*) into n from clinic_reception.follow_ups where plan_id = pl.id and status = 'booked';
  if pl.total is not null and n >= pl.total then update clinic_reception.care_plans set status = 'ended', ends_on = day, updated_at = now() where id = pl.id; return new; end if;
  perform clinic_reception.care_add(pl.id, a.workspace_id, a.patient_id, pl.provider_id, 'laser', clinic_reception.care_workday(pl.provider_id, day + coalesce(pl.every_days, (df->>'laser_every')::int)), (select max(seq) + 1 from clinic_reception.follow_ups where plan_id = pl.id), null, pl.source_appointment_id, true, me);
  return new;
exception when others then
  raise warning 'care after a session skipped: %', sqlerrm;   -- never blocks the service
  return new;
end $$;
create trigger zz_care_session_done after update of status on clinic_reception.orders for each row when (new.status = 'completed' and old.status is distinct from new.status) execute function clinic_reception.care_session_done();

create function clinic_reception.care_missed() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare f clinic_reception.follow_ups%rowtype; df jsonb := clinic_reception.care_defaults(); day date := (new.starts_at at time zone 'Africa/Cairo')::date; me uuid := coalesce(public.my_admin_id(), new.created_by); v uuid;
begin
  if new.status = 'no_show' then
    for f in select * from clinic_reception.follow_ups where booked_appointment_id = new.id and kind = 'laser' and status = 'booked' for update loop
      if f.moves < (df->>'laser_moves')::int then update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, missed_on = coalesce(missed_on, day), moves = moves + 1, due_date = clinic_reception.care_workday(f.provider_id, day + (df->>'laser_move')::int), updated_at = now() where id = f.id;
      else update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, missed_on = coalesce(missed_on, day), needs_call = true, due_date = day, updated_at = now() where id = f.id; end if;
      insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'missed', new.id::text, me);
    end loop;
  elsif new.status in ('booked', 'arrived', 'completed') then   -- he came after all
    select e.follow_up_id into v from clinic_reception.follow_up_events e where e.kind = 'missed' and e.note = new.id::text order by e.id desc limit 1;
    if v is not null then
      update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = new.id, due_date = day, moves = case when needs_call then moves else greatest(moves - 1, 0) end, missed_on = case when needs_call or moves > 1 then missed_on end, needs_call = false, updated_at = now() where id = v and status = 'open';
      if found then insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v, 'booked', new.id::text, me); end if;
    end if;
  end if;
  return new;
exception when others then
  raise warning 'care after a missed session skipped: %', sqlerrm;   -- never blocks the reception
  return new;
end $$;
create trigger zz_care_missed after update of status on clinic_reception.appointments for each row when (old.status is distinct from new.status and (new.status = 'no_show' or old.status = 'no_show')) execute function clinic_reception.care_missed();

-- the surgery is booked on another day: its follow-ups still waiting move by the same number of days
create function clinic_reception.care_surgery_moved() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare day date;
begin
  select (starts_at at time zone 'Africa/Cairo')::date into day from clinic_reception.appointments where id = new.booked_appointment_id;
  if day is not null and day <> new.due_date then
    with x as (update clinic_reception.follow_ups f set due_date = clinic_reception.care_workday(f.provider_id, f.due_date + (day - new.due_date)), updated_at = now() where f.plan_id = new.plan_id and f.kind = 'after_surgery' and f.status = 'open' returning f.id, f.due_date)
      insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'postponed', to_char(due_date, 'YYYY-MM-DD'), public.my_admin_id() from x;
    update clinic_reception.follow_ups set due_date = day where id = new.id;
  end if;
  return null;
exception when others then
  raise warning 'surgery follow-ups not moved: %', sqlerrm; return null;
end $$;
create trigger care_surgery_moved after update of status on clinic_reception.follow_ups for each row when (new.kind = 'surgery' and new.status = 'booked' and old.status is distinct from 'booked') execute function clinic_reception.care_surgery_moved();

-- ---------------------------------------------------------------- 7. a booking made without the list answers a near item
create or replace function clinic_reception.follow_up_link_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  if new.status <> 'booked' then return new; end if;
  select id into v from clinic_reception.follow_ups
   where workspace_id = new.workspace_id and patient_id = new.patient_id and (provider_id = new.provider_id or kind in ('physio', 'laser')) and status = 'open'
     and (new.starts_at at time zone 'Africa/Cairo')::date between due_date - 30 and due_date + 60
     -- a date the doctor asked for is not answered by any visit of the month: only near its day (or when it is booked from the follow-up itself)
     and (not doctor_request or abs((new.starts_at at time zone 'Africa/Cairo')::date - due_date) <= 3)
     -- a session answers a session of the same kind; a surgery and a requested service are booked from the list only (20261224440000)
     and kind in ('date', 'series', 'after_surgery', 'consult', 'physio', 'laser') and place = 'centre'
     and (kind not in ('physio', 'laser') or (select clinic_reception.care_session(s.department, s.name) from clinic_reception.services s where s.id = new.service_id) = kind)
     and (kind <> 'consult' or (select clinic_reception.care_session(s.department, s.name) from clinic_reception.services s where s.id = new.service_id) is null)
   order by abs((new.starts_at at time zone 'Africa/Cairo')::date - due_date) limit 1 for update;
  if v is not null then
    update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = new.id, needs_call = false, updated_at = now() where id = v;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v, 'booked', new.id::text, public.my_admin_id());
  end if;
  return new;
exception when others then
  raise warning 'follow-up link skipped: %', sqlerrm;   -- never block a booking
  return new;
end $$;

-- ---------------------------------------------------------------- 8. reception and customer service
-- Behind the read-only wall (20261218610000) the body lives in ro_inner and public.clinic_reception_follow_ups is only the masking wrapper of «مشرف النظام»: then the body is written
-- THERE and the public wrapper, its rights and the rights of the body are not touched. Without the wall (a local database) the public function itself is written.
do $wall$
declare sch text := case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is not null then 'ro_inner' else 'public' end;
begin
  execute replace($def$create or replace function public.clinic_reception_follow_ups(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; f clinic_reception.follow_ups%rowtype; v_id uuid; d date; today date := (now() at time zone 'Africa/Cairo')::date;
  sc text := coalesce(nullif(p_payload->>'scope', ''), 'due'); hide boolean := clinic_reception.follow_up_text_hidden();
begin
  if p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'view');
    return jsonb_build_object('today', today, 'rows', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'phone', p.phone, 'file_no', p.file_no,
        'provider_id', x.provider_id, 'doctor_name', pr.name, 'service_id', x.service_id, 'service_name', s.name, 'due_date', x.due_date,
        'days', x.due_date - today, 'note', case when hide and x.note is not null then '••••' else x.note end, 'status', x.status, 'close_reason', case when hide and x.close_reason is not null then '••••' else x.close_reason end, 'attempts', x.attempts,
        'last_attempt_at', x.last_attempt_at, 'booked_appointment_id', x.booked_appointment_id, 'created_at', x.created_at,
        'doctor_request', x.doctor_request, 'visit_id', v.id) || clinic_reception.care_row(x.id)
        order by case when sc = 'waiting' then x.first_late end, case when sc = 'waiting' then x.first_due end, case when sc = 'waiting' then x.patient_id end, x.due_date, p.name, x.seq)
      from (select y.*, min(case when y.due_date < today and not y.undated then 0 else 1 end) over (partition by y.patient_id) first_late, min(y.due_date) over (partition by y.patient_id) first_due
              from clinic_reception.follow_ups y where y.workspace_id = p_workspace and y.place = 'centre' and (sc not in ('waiting', 'late', 'due') or clinic_reception.care_waits(y, today))) x
      join clinic_reception.patients p on p.id = x.patient_id
      join clinic_reception.providers pr on pr.id = x.provider_id
      left join clinic_reception.services s on s.id = x.service_id
      left join clinic_reception.visits v on x.doctor_request and v.appointment_id = x.source_appointment_id
      where x.workspace_id = p_workspace and case sc
        when 'waiting' then x.status = 'open'
        when 'late' then x.status = 'open' and x.due_date < today and not x.undated
        when 'booked' then x.status = 'booked'
        when 'all' then x.close_reason is distinct from clinic_reception.doctor_follow_up_removed()
        else x.status = 'open' and x.due_date <= today + 14 end), '[]'::jsonb),
      'counts', (select jsonb_build_object('late', count(*) filter (where due_date < today and not undated and clinic_reception.care_waits(y, today)), 'today', count(*) filter (where due_date = today and not undated),
                  'soon', count(*) filter (where due_date > today and due_date <= today + 14), 'waiting', count(*) filter (where clinic_reception.care_waits(y, today)))
                 from clinic_reception.follow_ups y where workspace_id = p_workspace and status = 'open' and place = 'centre'));
  end if;

  -- the today board: the dates the doctor asked for on the visits of one day, by the visit's booking (no note of the doctor, only the instruction written for booking)
  if p_action = 'board' then
    me := clinic_reception.access(p_workspace, 'view');
    d := coalesce(nullif(p_payload->>'day', '')::date, today);
    return coalesce((select jsonb_object_agg(z.ap, z.l) from (
      select a.id ap, jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'file_no', p.file_no, 'phone', p.phone, 'provider_id', x.provider_id,
          'doctor_name', pr.name, 'visit_id', v.id, 'due_date', x.due_date, 'days', x.due_date - today, 'note', case when hide and x.note is not null then '••••' else x.note end, 'status', x.status, 'close_reason', case when hide and x.close_reason is not null then '••••' else x.close_reason end, 'doctor_request', true, 'care', clinic_reception.care_row(x.id),
          'booked_at', (select b.starts_at from clinic_reception.appointments b where b.id = x.booked_appointment_id)) order by x.due_date) l
        from clinic_reception.follow_ups x join clinic_reception.appointments a on a.id = x.source_appointment_id join clinic_reception.patients p on p.id = x.patient_id
        join clinic_reception.providers pr on pr.id = x.provider_id left join clinic_reception.visits v on v.appointment_id = a.id
       where x.workspace_id = p_workspace and x.doctor_request and x.close_reason is distinct from clinic_reception.doctor_follow_up_removed() and x.place = 'centre'
         and (x.kind in ('date', 'surgery', 'after_surgery') or (x.status = 'open' and clinic_reception.care_waits(x, today)) or (x.status = 'booked' and x.updated_at > now() - interval '1 day'))
         and a.starts_at >= d::timestamp at time zone 'Africa/Cairo' - interval '1 day' and a.starts_at < (d + 2)::timestamp at time zone 'Africa/Cairo'
       group by a.id) z), '{}'::jsonb);
  end if;

  me := clinic_reception.follow_up_can_change(p_workspace);
  if p_action = 'create' then
    if not exists (select 1 from clinic_reception.patients where id = (p_payload->>'patient_id')::uuid and workspace_id = p_workspace) then raise exception 'اختار المريض'; end if;
    if not exists (select 1 from clinic_reception.providers where id = (p_payload->>'provider_id')::uuid and workspace_id = p_workspace and active) then raise exception 'اختار الطبيب'; end if;
    if nullif(p_payload->>'service_id', '') is not null and not exists (select 1 from clinic_reception.services
         where id = (p_payload->>'service_id')::uuid and workspace_id = p_workspace and active) then raise exception 'الخدمة غير متاحة'; end if;
    d := coalesce(nullif(p_payload->>'due_date', '')::date,
                  today + make_interval(months => coalesce(nullif(p_payload->>'months', '')::int, 0), weeks => coalesce(nullif(p_payload->>'weeks', '')::int, 0)));
    if d <= today then raise exception 'اختار ميعاد المتابعة (بعد النهارده)'; end if;
    if d > today + 730 then raise exception 'ميعاد المتابعة بعيد جدًا (أقصى سنتين)'; end if;
    insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, service_id, due_date, note, source_appointment_id, created_by)
      values (p_workspace, (p_payload->>'patient_id')::uuid, (p_payload->>'provider_id')::uuid, nullif(p_payload->>'service_id', '')::uuid, d,
              left(nullif(btrim(p_payload->>'note'), ''), 300),
              (select a.id from clinic_reception.appointments a where a.id = nullif(p_payload->>'source_appointment_id', '')::uuid and a.workspace_id = p_workspace), me)
      returning id into v_id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v_id, 'created', to_char(d, 'YYYY-MM-DD'), me);
    return jsonb_build_object('id', v_id, 'due_date', d);
  end if;

  select * into f from clinic_reception.follow_ups where id = (p_payload->>'id')::uuid and workspace_id = p_workspace for update;
  if not found then raise exception 'المتابعة غير موجودة'; end if;
  if p_action = 'link' then   -- booked from this follow-up («مريض جاي متابعة»): that booking is its answer, whatever its day
    return jsonb_build_object('id', f.id, 'linked', clinic_reception.follow_up_link(f.id, (p_payload->>'appointment_id')::uuid, me));
  end if;
  if f.status <> 'open' then raise exception 'المتابعة دي اتقفلت بالفعل'; end if;
  if f.doctor_request and (f.kind in ('date', 'surgery') or f.undated) and p_action = 'postpone' then raise exception 'ده ميعاد طلبه الدكتور — احجز في اليوم اللي يناسب المريض، والدكتور بس اللي يغيّر الميعاد'; end if;
  if f.doctor_request and p_action = 'close' and not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'قفل متابعة طلبها الدكتور للاستقبال أو خدمة العملاء أو المدير' using errcode = '42501'; end if;
  if p_action = 'attempt' then
    update clinic_reception.follow_ups set attempts = attempts + 1, last_attempt_at = now(), updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'attempt', left(nullif(btrim(p_payload->>'note'), ''), 200), me);
  elsif p_action = 'postpone' then
    d := nullif(p_payload->>'due_date', '')::date;
    if d is null or d <= today then raise exception 'اختار تاريخ جديد بعد النهارده'; end if;
    update clinic_reception.follow_ups set due_date = d, needs_call = false, updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'postponed', to_char(f.due_date, 'YYYY-MM-DD') || ' → ' || to_char(d, 'YYYY-MM-DD'), me);
  elsif p_action = 'close' then
    if length(btrim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب قفل المتابعة'; end if;
    update clinic_reception.follow_ups set status = 'closed', close_reason = left(btrim(p_payload->>'reason'), 200), updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'closed', left(btrim(p_payload->>'reason'), 200), me);
    if f.plan_id is not null and (f.kind = 'laser' or coalesce((p_payload->>'whole_plan')::boolean, false)) then perform clinic_reception.care_plan_declined(f.plan_id, left(btrim(p_payload->>'reason'), 200), me); end if;
  else
    raise exception 'إجراء غير معروف';
  end if;
  return jsonb_build_object('id', f.id, 'ok', true);
end $$;$def$, 'create or replace function public.clinic_reception_follow_ups(', 'create or replace function ' || sch || '.clinic_reception_follow_ups(');
  if sch = 'public' then
    revoke all on function public.clinic_reception_follow_ups(uuid, text, jsonb) from public, anon;
    grant execute on function public.clinic_reception_follow_ups(uuid, text, jsonb) to authenticated;
  end if;
end $wall$;

-- ---------------------------------------------------------------- 9. the patients from before (NOT called by anything): proposals in batches, super admin only, dry-run unless p_write = true
-- who: a laser / cosmetic or physiotherapy session done in the last 90 days, or an active package with sessions left; no coming booking of that kind and no plan of that kind yet.
create function clinic_reception.care_old_candidates(p_workspace uuid, p_kind text) returns table(patient_id uuid, provider_id uuid, last_day date, left_n int)
language sql stable security definer set search_path = pg_catalog, public as $$
  with svc as (select s.id from clinic_reception.services s where s.workspace_id = p_workspace and clinic_reception.care_session(s.department, s.name) = p_kind),
  done as (select distinct on (v.patient_id) v.patient_id, o.provider_id, (o.completed_at at time zone 'Africa/Cairo')::date d from clinic_reception.orders o join svc on svc.id = o.service_id join clinic_reception.visits v on v.id = o.visit_id
            where o.workspace_id = p_workspace and o.status = 'completed' order by v.patient_id, o.completed_at desc),
  pack as (select p.patient_id, sum(greatest(e.quantity - e.used, 0))::int n from clinic_reception.packages p join clinic_reception.entitlements e on e.package_id = p.id join svc on svc.id = e.service_id
            where p.workspace_id = p_workspace and p.status = 'active' and p.expires_on >= (now() at time zone 'Africa/Cairo')::date group by 1 having sum(greatest(e.quantity - e.used, 0)) > 0)
  select z.patient_id, z.provider_id, z.d, z.n from (select coalesce(done.patient_id, pack.patient_id) patient_id, done.provider_id, done.d, pack.n from done full join pack on pack.patient_id = done.patient_id) z
   where (z.n is not null or z.d >= (now() at time zone 'Africa/Cairo')::date - 90)
     and not exists (select 1 from clinic_reception.appointments b join svc on svc.id = b.service_id where b.patient_id = z.patient_id and b.status = 'booked' and b.starts_at > now())
     and not exists (select 1 from clinic_reception.care_plans c where c.patient_id = z.patient_id and c.kind = p_kind) $$;
create function public.care_old_patients_propose(p_workspace uuid, p_kind text, p_limit int default 25, p_write boolean default false) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r record; df jsonb := clinic_reception.care_defaults(); today date := (now() at time zone 'Africa/Cairo')::date; n_all int := 0; n_doc int := 0; n int := 0;
begin
  if me is null or not public.has_role('super_admin') then raise exception 'للمدير العام للنظام فقط' using errcode = '42501'; end if;
  if p_kind not in ('laser', 'physio') or p_limit not between 1 and 200 then raise exception 'اختار ليزر أو علاج طبيعي، ومن 1 لـ 200 مريض في المرة'; end if;
  select count(*), count(*) filter (where c.provider_id is null) into n_all, n_doc from clinic_reception.care_old_candidates(p_workspace, p_kind) c;
  if p_write then
    for r in select c.* from clinic_reception.care_old_candidates(p_workspace, p_kind) c join clinic_reception.providers pr on pr.id = c.provider_id and pr.active order by c.last_day desc, c.patient_id limit p_limit loop
      if p_kind = 'laser' then perform clinic_reception.care_plan_make(p_workspace, r.patient_id, r.provider_id, null, jsonb_strip_nulls(jsonb_build_object('kind', 'laser', 'total', least(r.left_n, 24), 'start', greatest(r.last_day + (df->>'laser_every')::int, today + 1))), true, me);
      else perform clinic_reception.care_plan_make(p_workspace, r.patient_id, r.provider_id, null, jsonb_build_object('kind', 'physio', 'days', df->'physio_days', 'weeks', df->'physio_weeks', 'start', today + 1), true, me); end if;
      n := n + 1;
    end loop;
  end if;
  return jsonb_build_object('dry_run', not p_write, 'kind', p_kind, 'patients', n_all, 'without_a_doctor', n_doc, 'would_do_now', least(n_all - n_doc, p_limit), 'done', n);
end $$;

revoke all on function clinic_reception.doctor_day_before_care(text, jsonb) from public, anon, authenticated;
revoke all on function clinic_reception.care_defaults() from public, anon, authenticated;
revoke all on function clinic_reception.care_outside() from public, anon, authenticated;
revoke all on function clinic_reception.care_dept(text) from public, anon, authenticated;
revoke all on function clinic_reception.care_session(text, text) from public, anon, authenticated;
revoke all on function clinic_reception.care_workday(uuid, date, date[]) from public, anon, authenticated;
revoke all on function clinic_reception.care_waits(clinic_reception.follow_ups, date) from public, anon, authenticated;
revoke all on function clinic_reception.care_row(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_add(uuid, uuid, uuid, uuid, text, date, int, text, uuid, boolean, uuid, boolean, text, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_plan_close(uuid, text, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_plan_declined(uuid, text, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_plan_make(uuid, uuid, uuid, uuid, jsonb, boolean, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_requests_sync(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_items(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_care(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_has_next(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_care_save(uuid, jsonb, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_no_follow_up(uuid, boolean, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_after_done(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_physio_auto(uuid, uuid, uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.care_session_done() from public, anon, authenticated;
revoke all on function clinic_reception.care_missed() from public, anon, authenticated;
revoke all on function clinic_reception.care_surgery_moved() from public, anon, authenticated;
revoke all on function clinic_reception.care_old_candidates(uuid, text) from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_link(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_follow_ups(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_follow_ups_save(uuid, jsonb, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_link_booking() from public, anon, authenticated;
revoke all on function public.care_old_patients_propose(uuid, text, int, boolean) from public, anon;
grant execute on function public.care_old_patients_propose(uuid, text, int, boolean) to authenticated;   -- super admin checked inside

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END migration body <<<
insert into dry select 'M1 the migration makes no plan and no item for anybody', '0 / same', (select count(*) from clinic_reception.care_plans)::text || ' / ' || case when n = (select count(*) from clinic_reception.follow_ups) then 'same' else 'differs' end, (select count(*) from clinic_reception.care_plans) = 0 and n = (select count(*) from clinic_reception.follow_ups) from was;
insert into dry select 'I1 active session services read as: physiotherapy / laser and cosmetic / neither', 'INFO', count(*) filter (where g = 'physio') || ' / ' || count(*) filter (where g = 'laser') || ' / ' || count(*) filter (where g is null), null
  from (select clinic_reception.care_session(s.department, s.name) g from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id where w.mode = 'live' and s.active) z;
insert into dry select 'I2 departments read as laser and cosmetic', 'INFO', coalesce(string_agg(distinct s.department, '، '), '-'), null from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id where w.mode = 'live' and s.active and clinic_reception.care_dept(s.department) = 'laser';
insert into dry select 'I3 departments read as physiotherapy', 'INFO', coalesce(string_agg(distinct s.department, '، '), '-'), null from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id where w.mode = 'live' and s.active and clinic_reception.care_dept(s.department) = 'physio';
-- the read-only wall (20261218610000). The role is only given to an account invented here, and the row it reads is invented too; whatever it can read is counted, never printed
create temp table vis(who text, body jsonb);
insert into dry select 'V1 public is still the masking wrapper, word for word, and the new body is behind it', 'wrapper same new', case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is null then 'NO WALL HERE' else x end, case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is null then null else x = 'wrapper same new' end
  from (select case when pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure) like '%ro_shape(''patients'', ro_inner.clinic_reception_follow_ups(%' then 'wrapper' else 'NOT the wrapper' end || case when split_part(fw, ' ', 1) = md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) then ' same' else ' differs' end
    || case when pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)')) like '%care_row%' and split_part(fw, ' ', 2) <> md5(pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)'))) then ' new' else ' OLD BODY' end x from was) z;
insert into dry select 'V2 the body behind the wall is closed to staff, the wrapper is not', 'false false true', x, x = 'false false true' from (select has_function_privilege('anon', f, 'execute') || ' ' || (case when f = 'public.clinic_reception_follow_ups(uuid,text,jsonb)' then false else has_function_privilege('authenticated', f, 'execute') end) || ' ' || has_function_privilege('authenticated', 'public.clinic_reception_follow_ups(uuid,text,jsonb)', 'execute') x
  from (select case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is null then 'public.clinic_reception_follow_ups(uuid,text,jsonb)' else 'ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)' end f) y) z;
do $$
declare ws uuid; sup uuid; desk uuid; su uuid := gen_random_uuid(); du uuid := gen_random_uuid(); pt uuid; pv uuid; sv uuid; ap uuid; fid uuid; js jsonb; bad int; n int; t date := (now() at time zone 'Africa/Cairo')::date; who text;
begin
  if to_regprocedure('public.ro_is_sup_user()') is null or to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is null then return; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1; select s.id into sv from clinic_reception.services s where s.workspace_id = ws and s.active order by s.id limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) select z.u, 'authenticated', 'authenticated', 'wall-' || left(z.u::text, 8) || '@invalid.test', now(), now() from (values (su), (du)) z(u);
  insert into public.admins(user_id, email, name, role, active) values (du, 'wall-' || left(du::text, 8) || '@invalid.test', 'استقبال تجربة الحائط', 'reception', true) returning id into desk;
  insert into public.admins(user_id, email, name, role, active) values (su, 'wall-' || left(su::text, 8) || '@invalid.test', 'مشرف تجربة الحائط', 'system_supervisor', true) returning id into sup;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, desk, array['view','book']) on conflict do nothing;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-WALL-' || left(gen_random_uuid()::text, 8), 'سر الاسم', '01900000000', desk) returning id into pt;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'طبيب تجربة ' || left(gen_random_uuid()::text, 8), 'تجربة', 'تجربة') returning id into pv;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (ws, pt, pv, sv, now(), now() + interval '10 minutes', 'completed', desk) returning id into ap;
  insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, note, close_reason, source_appointment_id, created_by, doctor_request, kind, title) values (ws, pt, pv, t + 1, 'سر الكلام', 'سر السبب', ap, desk, true, 'service', 'سر العنوان') returning id into fid;
  foreach who in array array['sup', 'desk'] loop
    perform set_config('request.jwt.claims', json_build_object('sub', case who when 'sup' then su else du end, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (case who when 'sup' then su else du end)::text, true);
    set local role authenticated;
    js := jsonb_build_array(public.clinic_reception_follow_ups(ws, 'list', '{"scope":"waiting"}'), public.clinic_reception_follow_ups(ws, 'list', '{"scope":"all"}'), public.clinic_reception_follow_ups(ws, 'board', '{}'));
    reset role; insert into vis values (who, js);
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select body into js from vis b where b.who = 'sup';
  select count(*), count(*) filter (where (e.k in ('patient_name', 'phone', 'note', 'close_reason', 'title') and e.x not in ('null'::jsonb, to_jsonb('••••'::text))) or (e.k like '%سر %')) into n, bad
    from (select r.key k, r.value x from jsonb_path_query(js, 'strict $.** ? (@.type() == "object")') o, jsonb_each(o) r where jsonb_typeof(r.value) not in ('object', 'array')) e;
  insert into dry values ('V3 the read-only supervisor: no name, phone, reason, note or title in the list and the board', '0 open, own row seen 3 times, no secret', bad || ' open, own row seen ' || (select count(*) from jsonb_path_query(js, 'strict $.** ? (@.type() == "object")') i where i->>'id' = fid::text) || ' times, ' || case when js::text ~ 'سر (الاسم|الكلام|السبب|العنوان)|01900000000' then 'SECRET SEEN' else 'no secret' end,
    n > 0 and bad = 0 and js::text !~ 'سر (الاسم|الكلام|السبب|العنوان)|01900000000' and (select count(*) from jsonb_path_query(js, 'strict $.** ? (@.type() == "object")') i where i->>'id' = fid::text) = 3);
  select body into js from vis b where b.who = 'desk';
  insert into dry values ('V4 reception still reads them', 'all', case when js::text like '%سر الاسم%' and js::text like '%سر الكلام%' and js::text like '%سر السبب%' and js::text like '%01900000000%' and js::text like '%سر العنوان%' then 'all' else 'something is missing' end,
    js::text like '%سر الاسم%' and js::text like '%سر الكلام%' and js::text like '%سر السبب%' and js::text like '%01900000000%' and js::text like '%سر العنوان%');
exception when others then reset role; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into dry values ('V3 the read-only supervisor: no name, phone, reason, note or title in the list and the board', 'tried', 'stopped: ' || sqlstate || ' ' || left(sqlerrm, 200), false);
end $$;
-- >>> v end
create function pg_temp.act(p_admin uuid) returns void language plpgsql as $$ declare u uuid; begin select user_id into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', u, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'ALLOWED'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
do $$
declare doc uuid; rec uuid; nur uuid; sup uuid; ap uuid; ws uuid; js jsonb; x text; fid uuid; t date := (now() at time zone 'Africa/Cairo')::date; pl uuid; n0 int; n1 int; tok uuid := gen_random_uuid();
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1; if ws is null then raise exception 'no live workspace'; end if;
  -- plain-admin picks (docs/LIVE-TESTS.md): active, signed in, no privileged extra role
  select xr_a.id into rec from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','sono_doctor')) order by xr_a.created_at, xr_a.id limit 1;
  select xr_a.id into nur from public.admins xr_a where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','customer_service')) order by xr_a.created_at, xr_a.id limit 1;
  select xr_a.id, a.id into doc, ap from public.admins xr_a join clinic_people.people pe on pe.admin_id = xr_a.id join clinic_reception.providers pr on pr.doctor_key = pe.doctor_key join clinic_reception.appointments a on a.provider_id = pr.id
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null and a.workspace_id = ws and a.status <> 'cancelled' and coalesce(a.source, '') <> 'sandbox'
     and a.starts_at >= public.staff_bd_lo(clinic_reception.business_day(now())) and a.starts_at < public.staff_bd_lo(clinic_reception.business_day(now()) + 1)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','customer_service')) order by a.starts_at, a.id limit 1;
  if rec is null then insert into dry values ('R0 a plain reception account', 'one', 'none: those steps were not run', false); return; end if;
  select a.id into sup from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at, a.id limit 1;
  perform pg_temp.act(rec);
  set local role authenticated; js := public.clinic_reception_follow_ups(ws, 'list', '{"scope":"waiting"}'); reset role;
  insert into dry select 'R1 «يحتاج متابعة» = late or due within two weeks', c::text, js#>>'{counts,waiting}', (js#>>'{counts,waiting}')::int = c and jsonb_array_length(js->'rows') = c from (select count(*)::int c from clinic_reception.follow_ups where workspace_id = ws and status = 'open' and due_date <= t + 14) z;
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''care'', jsonb_build_object(''appointment_id'', %L, ''care'', ''{"no_follow_up":true}''::jsonb))', coalesce(ap, gen_random_uuid()))); reset role; insert into dry values ('R2 reception cannot write a plan', '42501', x, x like '42501%');
  set local role authenticated; x := pg_temp.no(format('select public.care_old_patients_propose(%L, ''laser'', 10, true)', ws)); reset role; insert into dry values ('R3 the old patients: not for reception', '42501', x, x like '42501%');
  set local role authenticated; x := pg_temp.no('select 1 from clinic_reception.care_plans limit 1'); reset role; insert into dry values ('R4 the plans table is closed', '42501', x, x like '42501%');
  if sup is not null then
    perform pg_temp.act(sup); set local role authenticated; js := jsonb_build_array(public.care_old_patients_propose(ws, 'laser'), public.care_old_patients_propose(ws, 'physio')); reset role;
    insert into dry values ('R5 the old patients: a dry-run writes nothing', 'true true 0', (js#>>'{0,dry_run}') || ' ' || (js#>>'{1,dry_run}') || ' ' || (select count(*) from clinic_reception.care_plans), (js#>>'{0,done}') = '0' and (js#>>'{1,done}') = '0' and not exists (select 1 from clinic_reception.care_plans));
    insert into dry values ('I4 old patients without a coming booking: laser and cosmetic / physiotherapy (of them without a doctor)', 'INFO', (js#>>'{0,patients}') || ' (' || (js#>>'{0,without_a_doctor}') || ') / ' || (js#>>'{1,patients}') || ' (' || (js#>>'{1,without_a_doctor}') || ')', null);
  end if;
  if doc is null then insert into dry values ('I5 a plain doctor with a booking today', 'INFO', 'none today: the doctor steps were not run', null); return; end if;
  select count(*) into n0 from clinic_reception.appointments; perform pg_temp.act(doc);
  set local role authenticated; js := public.doctor_day('patient', jsonb_build_object('appointment_id', ap)); reset role; insert into dry values ('D1 the sheet carries the plan', 'object', jsonb_typeof(js->'care'), jsonb_typeof(js->'care') = 'object' and jsonb_typeof(js#>'{care,adherence}') = 'object');
  for i in 1..2 loop set local role authenticated; js := public.doctor_day('care', jsonb_build_object('appointment_id', ap, 'care', jsonb_build_object('plans', jsonb_build_array(jsonb_build_object('token', tok, 'kind', 'series', 'every', 14, 'months', 6))))); reset role; end loop;
  select id into pl from clinic_reception.care_plans where token = tok; select count(*) into n1 from clinic_reception.follow_ups where plan_id = pl; insert into dry values ('D2 every two weeks for six months, sent twice', '12 to 14', n1::text, n1 between 12 and 14);
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''care'', jsonb_build_object(''appointment_id'', %L, ''care'', ''{"plans":[{"token":"%s","kind":"series","every":1,"months":12}]}''::jsonb))', ap, gen_random_uuid())); reset role; insert into dry values ('D3 more than 60 visits are refused', 'refused', x, x <> 'ALLOWED');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''care'', jsonb_build_object(''appointment_id'', %L, ''care'', ''{"no_follow_up":true}''::jsonb))', gen_random_uuid())); reset role; insert into dry values ('D4 a visit that is not his', '42501', x, x like '42501%');
  select id into fid from clinic_reception.follow_ups where plan_id = pl order by seq limit 1; perform pg_temp.act(rec);
  set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_follow_ups(%L, ''postpone'', jsonb_build_object(''id'', %L, ''due_date'', %L))', ws, fid, t + 9)); reset role; insert into dry values ('D5 reception moves a proposal', 'ALLOWED', x, x = 'ALLOWED');
  set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_follow_ups(%L, ''close'', jsonb_build_object(''id'', %L, ''reason'', ''سبب تجربة'', ''whole_plan'', true))', ws, fid)); reset role; insert into dry select 'D6 the patient does not want the rest', 'ALLOWED 0 declined', x || ' ' || (select count(*) from clinic_reception.follow_ups where plan_id = pl and status = 'open') || ' ' || p.status, x = 'ALLOWED' and p.status = 'declined' and not exists (select 1 from clinic_reception.follow_ups where plan_id = pl and status = 'open') from clinic_reception.care_plans p where p.id = pl;
  insert into dry select 'D7 no booking was made', n0::text, count(*)::text, count(*) = n0 from clinic_reception.appointments;
  perform pg_temp.act(null);
end $$;
-- «إنهاء الكشف» refused because the service is not executed (owner 2026-12-25). The K rows ALWAYS run, whatever the hour: on a throwaway visit built here (two invented doctor accounts and a
-- desk account @invalid.test, an invented patient whose reception card has no phone, one real service), booked for now and opened through the REAL «walk_in» and «arrive» and left not
-- executed. «Now» is always inside the business day of now, before or after midnight, so nothing here depends on the calendar date. The archive refuses a file without a phone and «arrive» refuses
-- a patient without a file, so the invented file alone is given a number nobody has («019» is no operator's prefix; the desk may copy it to the card). When a plain doctor also has such a visit open, the same rows run on it too
-- (its hour is moved to now if it is of another day; it is never printed). Everything goes with the ROLLBACK: a queued message is never committed, so no sender can see it.
create function pg_temp.kact(p_admin uuid) returns void language plpgsql as $$ declare u uuid; begin select user_id into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', u, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true); end $$;
create function pg_temp.kaccount(p_role text, p_name text, p_ws uuid, p_key text) returns uuid language plpgsql as $$ declare u uuid := gen_random_uuid(); g uuid; mail text := 'keep-' || left(u::text, 8) || '@invalid.test'; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', mail, now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, mail, p_name, p_role, true) returning id into g;
  if to_regclass('public.admin_branches') is not null then execute 'insert into public.admin_branches(admin_id, branch_id) select $1, w.branch_id from clinic_reception.workspaces w where w.id = $2 and w.branch_id is not null on conflict do nothing' using g, p_ws; end if;
  if p_key is null then insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (p_ws, g, array['view','book','execute','collect']) on conflict do nothing;
  else insert into clinic_people.people(admin_id, full_name, kind, doctor_key, created_by) values (g, p_name, 'doctor', p_key, g); end if;
  return g; end $$;
-- what an ending would leave behind: messages of the booking, then commands and audit lines of the doctor, then events of the booking
create function pg_temp.kleft(p_ap uuid, p_adm uuid) returns text language plpgsql as $$ declare e bigint := 0; begin
  if to_regclass('clinic_reception.journey_events') is not null then execute 'select count(*) from clinic_reception.journey_events where appointment_id = $1' into e using p_ap; end if;
  return concat_ws('/', (select count(*) from clinic_reception.outbox where appointment_id = p_ap), (select count(*) from clinic_reception.commands where actor_id = p_adm), (select count(*) from clinic_reception.audit where actor_id = p_adm), e); end $$;
create function pg_temp.keep_rows(p_on text, p_ap uuid, p_vis uuid, p_adm uuid, p_other uuid, p_desk uuid) returns void language plpgsql as $$
declare js jsonb; x text; n0 text; n1 text; n2 text; n3 text; how text := ''; o uuid; ws uuid; pay jsonb; tok uuid := gen_random_uuid(); f0 int;
begin
  select workspace_id into ws from clinic_reception.appointments where id = p_ap;
  pay := jsonb_build_object('appointment_id', p_ap, 'note', 'نص تجربة تراجع', 'diagnosis', '', 'keep', true, 'missing_ack', true)
    || jsonb_build_object('follow_ups', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('date', (now() at time zone 'Africa/Cairo')::date + 9)), 'reason', 'تجربة تراجع'), 'care', jsonb_build_object('plans', jsonb_build_array(jsonb_build_object('token', tok, 'kind', 'series', 'every', 14, 'months', 2))));
  perform pg_temp.kact(p_adm); n0 := pg_temp.kleft(p_ap, p_adm);
  for i in 1..2 loop set local role authenticated; js := public.doctor_day('done', pay || jsonb_build_object('token', gen_random_uuid())); reset role; end loop;
  n1 := pg_temp.kleft(p_ap, p_adm);
  insert into dry values ('K1 refused twice: the answer says so, with the reason' || p_on, 'false true reason', coalesce(js->>'ended', '-') || ' ' || coalesce(js->>'note_saved', '-') || case when js->>'reason' like '%الخدمات%' then ' reason' else ' ' || coalesce(js->>'reason', 'no reason') end,
    coalesce(js->>'ended' = 'false' and js->>'note_saved' = 'true' and js->>'reason' like '%الخدمات%', false));
  insert into dry select 'K2 the text is saved once' || p_on, '1 revision 1', count(*) || ' revision ' || coalesce(max(revision), 0), coalesce(count(*) = 1 and max(revision) = 1 and max(note) = 'نص تجربة تراجع', false) from clinic_reception.doctor_visit_notes where appointment_id = p_ap;
  insert into dry select 'K3 the visit is still open and with the doctor' || p_on, 'open arrived', v.status || ' ' || a.status, v.status = 'open' and a.status = 'arrived' from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = p_vis;
  insert into dry values ('K4 no message, command, audit line or event of an ending' || p_on, n0, n1, n0 = n1);
  select count(*) into f0 from clinic_reception.follow_ups where source_appointment_id = p_ap;
  insert into dry select 'K5 the date and the plan are saved once, no automatic consultation' || p_on, '1 4 0', x1 || ' ' || x2 || ' ' || x3, x1 = 1 and x2 in (3, 4) and x3 = 0 from (select count(*) filter (where kind = 'date') x1, count(*) filter (where kind = 'series' and plan_id = (select id from clinic_reception.care_plans where token = tok)) x2, count(*) filter (where kind = 'consult') x3 from clinic_reception.follow_ups where source_appointment_id = p_ap) z;
  perform pg_temp.kact(p_other); set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''done'', jsonb_build_object(''appointment_id'', %L, ''note'', ''x'', ''keep'', true))', p_ap)); reset role;
  insert into dry select 'K6 another doctor: refused, nothing saved' || p_on, '42501 same', left(x, 5) || case when n1 = pg_temp.kleft(p_ap, p_adm) and max(note) = 'نص تجربة تراجع' and max(revision) = 1 and count(*) = 1 then ' same' else ' changed' end,
    coalesce(x like '42501%' and n1 = pg_temp.kleft(p_ap, p_adm) and max(note) = 'نص تجربة تراجع' and max(revision) = 1 and count(*) = 1, false) from clinic_reception.doctor_visit_notes where appointment_id = p_ap;
  -- the desk cancels what was not executed (the real «إلغاء الخدمة»), then the doctor presses again, and once more after the end
  perform pg_temp.kact(p_desk);
  for o in select id from clinic_reception.orders where visit_id = p_vis and status = 'ordered' loop
    set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_command(%L, ''order_cancel'', jsonb_build_object(''id'', %L, ''reason'', ''تجربة تراجع''), gen_random_uuid())', ws, o)); reset role;
    if x <> 'ALLOWED' then how := ' (service cancelled directly: ' || left(x, 120) || ')'; update clinic_reception.orders set status = 'cancelled' where id = o; end if;
  end loop;
  perform pg_temp.kact(p_adm); set local role authenticated; js := public.doctor_day('done', pay || jsonb_build_object('token', gen_random_uuid())); reset role; n2 := pg_temp.kleft(p_ap, p_adm);
  insert into dry select 'K7 pressed again when nothing is left to execute: ended, no second note' || p_on, 'completed 1 revision 1', v.status || ' ' || z.t || how || coalesce(' ' || (js->>'reason'), ''), v.status = 'completed' and js->>'ended' is null and z.t = '1 revision 1'
    from clinic_reception.visits v, (select count(*) || ' revision ' || coalesce(max(revision), 0) t from clinic_reception.doctor_visit_notes where appointment_id = p_ap) z where v.id = p_vis;
  insert into dry select 'K8 … and no second date or plan' || p_on, f0::text, count(*)::text, count(*) = f0 from clinic_reception.follow_ups where source_appointment_id = p_ap;
  set local role authenticated; js := public.doctor_day('done', pay || jsonb_build_object('token', gen_random_uuid())); reset role; n3 := pg_temp.kleft(p_ap, p_adm);
  insert into dry select 'K9 pressed once more after the end: it ended once, nothing is doubled' || p_on, 'ended before, 1 revision 1, ' || n2, case when js->>'closed' = 'true' then 'ended before' else 'not closed' end || ', ' || count(*) || ' revision ' || coalesce(max(revision), 0) || ', ' || n3,
    coalesce(js->>'ended' = 'false' and js->>'closed' = 'true' and n3 = n2 and n2 <> n1 and count(*) = 1 and max(revision) = 1, false) and (select count(*) = f0 from clinic_reception.follow_ups where source_appointment_id = p_ap) from clinic_reception.doctor_visit_notes where appointment_id = p_ap;
  perform pg_temp.kact(null);
end $$;
do $$
declare c record; s record; ws uuid; desk uuid; da uuid; dbb uuid; key text := 'ZZ-KEEP-' || left(gen_random_uuid()::text, 8); ph text; fl uuid; pt uuid; pv uuid; ap uuid; vis uuid; r jsonb; why text; ok boolean := false; tries int := 0;
begin
  perform pg_temp.kact(null);   -- whoever the steps above were signed in as
  begin
    select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
    desk := pg_temp.kaccount('reception', 'استقبال تجربة تراجع', ws, null); da := pg_temp.kaccount('sono_doctor', 'طبيب تجربة تراجع', ws, key); dbb := pg_temp.kaccount('sono_doctor', 'طبيب تجربة آخر', ws, key || '-B');
    loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients p where p.phone = ph); end loop;
    perform pg_temp.kact(desk);
    insert into public.patients(full_name, phone, age, branch_id, created_by) select 'مريض تجربة تراجع', ph, 30, (to_jsonb(w)->>'branch_id')::uuid, desk from clinic_reception.workspaces w where w.id = ws returning id into fl;
    insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by) values (ws, fl, 'ZZ-KEEP-' || left(gen_random_uuid()::text, 8), 'مريض تجربة تراجع', '', desk) returning id into pt;
    -- one real service at a time: the plain ones first. The doctor's key is put on his card after the arrival, so an invented doctor without a contract changes no setting
    for s in select x.id, x.department from clinic_reception.services x where x.workspace_id = ws and x.active and x.price > 0 and coalesce(to_jsonb(x)->>'placeholder', '') <> 'true' and coalesce(to_jsonb(x)->>'nursing', '') <> 'true' and coalesce(to_jsonb(x)->>'is_home', '') <> 'true'
       and not x.requires_device order by (to_jsonb(x)->>'pricing_service_id' is not null) desc, (x.name ~ 'كشف') desc, (x.bom = '[]'::jsonb) desc, x.minutes, x.id limit 12 loop
      begin
        tries := tries + 1; vis := null;
        insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'طبيب تجربة تراجع ' || left(gen_random_uuid()::text, 8), s.department, coalesce((select p.branch from clinic_reception.providers p where p.workspace_id = ws and p.department = s.department limit 1), 'تجربة')) returning id into pv;
        perform pg_temp.kact(desk); set local role authenticated;
        r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pt, 'provider_id', pv, 'service_id', s.id, 'same_day_ok', true, 'source', 'phone', 'source_evidence', 'patient'), gen_random_uuid()); ap := (r->>'id')::uuid;
        r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'checkup'), gen_random_uuid()); vis := (r->>'id')::uuid; reset role;
        if not exists (select 1 from clinic_reception.orders q where q.visit_id = vis and q.status = 'ordered') then raise exception 'the arrival left no service to execute'; end if;
        update clinic_reception.providers set doctor_key = key where id = pv;
        update clinic_reception.appointments set starts_at = now() where id = ap and starts_at > now();   -- «walk_in» rounds up to five minutes: never across the cut-off of 04:00
        perform pg_temp.kact(da); if not clinic_reception.doctor_day_own(ap) then raise exception 'the visit is not of the business day of now'; end if;
        ok := true; exit;
      exception when others then why := sqlstate || ' ' || left(sqlerrm, 150); vis := null; end;
    end loop;
    insert into dry values ('K0 a throwaway visit, booked and opened by the real functions', 'opened', case when ok then 'opened' else 'blocked after ' || tries || ' services: ' || coalesce(why, 'no service') end, ok);
    if ok then perform pg_temp.keep_rows('', ap, vis, da, dbb, desk); end if;
  exception when others then insert into dry values ('K0 the refused end on a throwaway visit', 'tried', 'stopped: ' || sqlstate || ' ' || left(sqlerrm, 200), false); desk := null; end;
  if desk is null then return; end if;
  ok := false;
  begin
    for c in select a.id ap, v.id vis, u.id adm from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
        join clinic_reception.providers pr on pr.id = a.provider_id join clinic_people.people pe on pe.doctor_key = pr.doctor_key join public.admins u on u.id = pe.admin_id
       where v.status = 'open' and a.status = 'arrived' and coalesce(a.source, '') <> 'sandbox' and u.active and u.role = 'sono_doctor' and u.user_id is not null and u.id not in (da, dbb) and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered')
         and not exists (select 1 from clinic_reception.doctor_visit_notes n where n.appointment_id = a.id)
         and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = u.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','customer_service')) order by a.starts_at desc, a.id limit 60 loop
      perform pg_temp.kact(c.adm); ok := clinic_reception.doctor_day_own(c.ap);
      if not ok then perform pg_temp.no(format('update clinic_reception.appointments set starts_at = now(), ends_at = now() + interval ''10 minutes'' where id = %L', c.ap)); ok := clinic_reception.doctor_day_own(c.ap); end if;
      exit when ok;
    end loop;
    if ok then perform pg_temp.keep_rows(' [also: a real open visit]', c.ap, c.vis, c.adm, dbb, desk); end if;
  exception when others then insert into dry values ('K0 the refused end on a real open visit', 'tried', 'stopped: ' || sqlstate || ' ' || left(sqlerrm, 200), false); end;
  insert into dry values ('K0 also on a real open visit of a plain doctor', 'INFO', case when ok then 'one found: its rows are marked' else 'none now: the throwaway visit is enough' end, null);
  perform pg_temp.kact(null);
end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.doctor_day_before_care(text,jsonb)') is null then raise exception 'الملف مش متطبق'; end if;
  if pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure) not like '%doctor_day_before_care%' then raise exception 'فيه تغيير أحدث على doctor_day فوق ده — رجّعه الأول'; end if;
end $$;
drop trigger if exists zz_care_session_done on clinic_reception.orders;
drop trigger if exists zz_care_missed on clinic_reception.appointments;
drop trigger if exists care_surgery_moved on clinic_reception.follow_ups;
drop function public.doctor_day(text, jsonb);
alter function clinic_reception.doctor_day_before_care(text, jsonb) set schema public;
alter function public.doctor_day_before_care(text, jsonb) rename to doctor_day;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;

create or replace function clinic_reception.follow_up_link(p_id uuid, p_appointment uuid, p_me uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare f clinic_reception.follow_ups%rowtype;
begin
  select * into f from clinic_reception.follow_ups where id = p_id for update;
  if f.id is null then return false; end if;
  if f.booked_appointment_id = p_appointment then return true; end if;
  if f.status <> 'open' or not exists (select 1 from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = f.workspace_id and a.patient_id = f.patient_id
       and a.provider_id = f.provider_id and a.status not in ('cancelled', 'no_show')) then return false; end if;
  -- the automatic link may have given this booking to another date a moment ago: that one waits again
  with x as (update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, updated_at = now() where booked_appointment_id = p_appointment and status = 'booked' returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'reopened', p_appointment::text, p_me from x;
  update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = p_appointment, updated_at = now() where id = f.id;
  insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'booked', p_appointment::text, p_me);
  return true;
end $$;

create or replace function clinic_reception.doctor_follow_ups(p_appointment uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select f.id, f.due_date, f.note, f.status, f.close_reason, f.source_appointment_id src, b.starts_at booked_at, b.status booking
               from clinic_reception.appointments a join clinic_reception.follow_ups f on f.workspace_id = a.workspace_id and f.patient_id = a.patient_id and f.doctor_request
               join clinic_reception.providers pr on pr.id = f.provider_id left join clinic_reception.appointments b on b.id = f.booked_appointment_id
              where a.id = p_appointment and f.close_reason is distinct from clinic_reception.doctor_follow_up_removed() and pr.doctor_key in (select k from public.report_my_doctor_keys() k)),
       j as (select x.src, x.due_date, jsonb_build_object('id', x.id, 'date', x.due_date, 'reason', x.note, 'status', x.status, 'close_reason', x.close_reason, 'booking', x.booking,
                'booked_day', to_char(x.booked_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'booked_time', to_char(x.booked_at at time zone 'Africa/Cairo', 'HH24:MI')) o from x)
  select jsonb_build_object('today', (now() at time zone 'Africa/Cairo')::date,
    'visit', (select coalesce(jsonb_agg(o order by due_date), '[]') from j where src = p_appointment),
    'past', (select coalesce(jsonb_agg(o order by due_date desc), '[]') from (select * from j where src <> p_appointment order by due_date desc limit 20) z))
$$;

create or replace function clinic_reception.doctor_follow_ups_save(p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; today date := (now() at time zone 'Africa/Cairo')::date; it jsonb; days date[] := '{}'; keep uuid[] := '{}'; d date; v uuid; b uuid; f record;
  why text := left(nullif(btrim(coalesce(p->>'reason', '')), ''), 300);
begin
  if p_me is null or not clinic_reception.doctor_day_own(p_appointment) then raise exception 'هذه الحالة ليست من حالاتك اليوم' using errcode = '42501'; end if;
  if jsonb_typeof(p->'items') is distinct from 'array' then raise exception 'مواعيد المتابعة غير صالحة'; end if;
  if jsonb_array_length(p->'items') > 12 then raise exception 'أقصى عدد لمواعيد المتابعة 12'; end if;
  select * into a from clinic_reception.appointments where id = p_appointment;
  perform 1 from clinic_reception.follow_ups where source_appointment_id = a.id and doctor_request order by id for update;
  for it in select * from jsonb_array_elements(p->'items') loop
    begin d := (it->>'date')::date; v := nullif(it->>'id', '')::uuid; exception when others then raise exception 'مواعيد المتابعة غير صالحة'; end;
    if v is not null then keep := keep || v; continue; end if;   -- already saved (reception may have booked or closed it meanwhile: it stays as it is)
    if d is null or d <= today then raise exception 'اختر يوم متابعة بعد اليوم'; end if;
    if d > today + 730 then raise exception 'يوم المتابعة بعيد جدًا (أقصاه سنتان)'; end if;
    if d <> all(days) then days := days || d; end if;
  end loop;
  -- taken off by the doctor: only what is still waiting, and only of this visit
  for f in select id, due_date from clinic_reception.follow_ups where source_appointment_id = a.id and doctor_request and status = 'open' and id <> all(keep) and due_date <> all(days) loop
    update clinic_reception.follow_ups set status = 'closed', close_reason = clinic_reception.doctor_follow_up_removed(), updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'closed', clinic_reception.doctor_follow_up_removed(), p_me);
  end loop;
  with x as (update clinic_reception.follow_ups set note = why, updated_at = now() where source_appointment_id = a.id and doctor_request and status = 'open' and note is distinct from why returning id)
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'note', left(why, 200), p_me from x;
  foreach d in array days loop
    if exists (select 1 from clinic_reception.follow_ups where source_appointment_id = a.id and doctor_request and due_date = d and status in ('open', 'booked')) then continue; end if;   -- sent twice: once
    insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, note, source_appointment_id, created_by, doctor_request) values (a.workspace_id, a.patient_id, a.provider_id, d, why, a.id, p_me, true) returning id into v;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v, 'created', to_char(d, 'YYYY-MM-DD'), p_me);
    -- reception had already booked him with this doctor on that very day
    select o.id into b from clinic_reception.appointments o where o.workspace_id = a.workspace_id and o.patient_id = a.patient_id and o.provider_id = a.provider_id and o.status = 'booked' and o.id <> a.id
       and o.starts_at >= d::timestamp at time zone 'Africa/Cairo' and o.starts_at < (d + 1)::timestamp at time zone 'Africa/Cairo'
       and not exists (select 1 from clinic_reception.follow_ups z where z.booked_appointment_id = o.id) order by o.starts_at limit 1;
    if b is not null then perform clinic_reception.follow_up_link(v, b, p_me); end if;
  end loop;
end $$;

create or replace function clinic_reception.follow_up_link_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  if new.status <> 'booked' then return new; end if;
  select id into v from clinic_reception.follow_ups
   where workspace_id = new.workspace_id and patient_id = new.patient_id and provider_id = new.provider_id and status = 'open'
     and (new.starts_at at time zone 'Africa/Cairo')::date between due_date - 30 and due_date + 60
     -- a date the doctor asked for is not answered by any visit of the month: only near its day (or when it is booked from the follow-up itself)
     and (not doctor_request or abs((new.starts_at at time zone 'Africa/Cairo')::date - due_date) <= 3)
   order by abs((new.starts_at at time zone 'Africa/Cairo')::date - due_date) limit 1 for update;
  if v is not null then
    update clinic_reception.follow_ups set status = 'booked', booked_appointment_id = new.id, updated_at = now() where id = v;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v, 'booked', new.id::text, public.my_admin_id());
  end if;
  return new;
exception when others then
  raise warning 'follow-up link skipped: %', sqlerrm;   -- never block a booking
  return new;
end $$;

-- Behind the read-only wall (20261218610000) the body lives in ro_inner and public.clinic_reception_follow_ups is only the masking wrapper of «مشرف النظام»: then the body is written
-- THERE and the public wrapper, its rights and the rights of the body are not touched. Without the wall (a local database) the public function itself is written.
do $wall$
declare sch text := case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is not null then 'ro_inner' else 'public' end;
begin
  execute replace($def$create or replace function public.clinic_reception_follow_ups(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; f clinic_reception.follow_ups%rowtype; v_id uuid; d date; today date := (now() at time zone 'Africa/Cairo')::date;
  sc text := coalesce(nullif(p_payload->>'scope', ''), 'due'); hide boolean := clinic_reception.follow_up_text_hidden();
begin
  if p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'view');
    return jsonb_build_object('today', today, 'rows', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'phone', p.phone, 'file_no', p.file_no,
        'provider_id', x.provider_id, 'doctor_name', pr.name, 'service_id', x.service_id, 'service_name', s.name, 'due_date', x.due_date,
        'days', x.due_date - today, 'note', case when hide and x.note is not null then '••••' else x.note end, 'status', x.status, 'close_reason', case when hide and x.close_reason is not null then '••••' else x.close_reason end, 'attempts', x.attempts,
        'last_attempt_at', x.last_attempt_at, 'booked_appointment_id', x.booked_appointment_id, 'created_at', x.created_at,
        'doctor_request', x.doctor_request, 'visit_id', v.id)
        order by x.due_date, p.name)
      from clinic_reception.follow_ups x
      join clinic_reception.patients p on p.id = x.patient_id
      join clinic_reception.providers pr on pr.id = x.provider_id
      left join clinic_reception.services s on s.id = x.service_id
      left join clinic_reception.visits v on x.doctor_request and v.appointment_id = x.source_appointment_id
      where x.workspace_id = p_workspace and case sc
        when 'waiting' then x.status = 'open'
        when 'late' then x.status = 'open' and x.due_date < today
        when 'booked' then x.status = 'booked'
        when 'all' then x.close_reason is distinct from clinic_reception.doctor_follow_up_removed()
        else x.status = 'open' and x.due_date <= today + 14 end), '[]'::jsonb),
      'counts', (select jsonb_build_object('late', count(*) filter (where due_date < today), 'today', count(*) filter (where due_date = today),
                  'soon', count(*) filter (where due_date > today and due_date <= today + 14), 'waiting', count(*))
                 from clinic_reception.follow_ups where workspace_id = p_workspace and status = 'open'));
  end if;

  -- the today board: the dates the doctor asked for on the visits of one day, by the visit's booking (no note of the doctor, only the instruction written for booking)
  if p_action = 'board' then
    me := clinic_reception.access(p_workspace, 'view');
    d := coalesce(nullif(p_payload->>'day', '')::date, today);
    return coalesce((select jsonb_object_agg(z.ap, z.l) from (
      select a.id ap, jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'file_no', p.file_no, 'phone', p.phone, 'provider_id', x.provider_id,
          'doctor_name', pr.name, 'visit_id', v.id, 'due_date', x.due_date, 'days', x.due_date - today, 'note', case when hide and x.note is not null then '••••' else x.note end, 'status', x.status, 'close_reason', case when hide and x.close_reason is not null then '••••' else x.close_reason end, 'doctor_request', true,
          'booked_at', (select b.starts_at from clinic_reception.appointments b where b.id = x.booked_appointment_id)) order by x.due_date) l
        from clinic_reception.follow_ups x join clinic_reception.appointments a on a.id = x.source_appointment_id join clinic_reception.patients p on p.id = x.patient_id
        join clinic_reception.providers pr on pr.id = x.provider_id left join clinic_reception.visits v on v.appointment_id = a.id
       where x.workspace_id = p_workspace and x.doctor_request and x.close_reason is distinct from clinic_reception.doctor_follow_up_removed()
         and a.starts_at >= d::timestamp at time zone 'Africa/Cairo' - interval '1 day' and a.starts_at < (d + 2)::timestamp at time zone 'Africa/Cairo'
       group by a.id) z), '{}'::jsonb);
  end if;

  me := clinic_reception.follow_up_can_change(p_workspace);
  if p_action = 'create' then
    if not exists (select 1 from clinic_reception.patients where id = (p_payload->>'patient_id')::uuid and workspace_id = p_workspace) then raise exception 'اختار المريض'; end if;
    if not exists (select 1 from clinic_reception.providers where id = (p_payload->>'provider_id')::uuid and workspace_id = p_workspace and active) then raise exception 'اختار الطبيب'; end if;
    if nullif(p_payload->>'service_id', '') is not null and not exists (select 1 from clinic_reception.services
         where id = (p_payload->>'service_id')::uuid and workspace_id = p_workspace and active) then raise exception 'الخدمة غير متاحة'; end if;
    d := coalesce(nullif(p_payload->>'due_date', '')::date,
                  today + make_interval(months => coalesce(nullif(p_payload->>'months', '')::int, 0), weeks => coalesce(nullif(p_payload->>'weeks', '')::int, 0)));
    if d <= today then raise exception 'اختار ميعاد المتابعة (بعد النهارده)'; end if;
    if d > today + 730 then raise exception 'ميعاد المتابعة بعيد جدًا (أقصى سنتين)'; end if;
    insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, service_id, due_date, note, source_appointment_id, created_by)
      values (p_workspace, (p_payload->>'patient_id')::uuid, (p_payload->>'provider_id')::uuid, nullif(p_payload->>'service_id', '')::uuid, d,
              left(nullif(btrim(p_payload->>'note'), ''), 300),
              (select a.id from clinic_reception.appointments a where a.id = nullif(p_payload->>'source_appointment_id', '')::uuid and a.workspace_id = p_workspace), me)
      returning id into v_id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (v_id, 'created', to_char(d, 'YYYY-MM-DD'), me);
    return jsonb_build_object('id', v_id, 'due_date', d);
  end if;

  select * into f from clinic_reception.follow_ups where id = (p_payload->>'id')::uuid and workspace_id = p_workspace for update;
  if not found then raise exception 'المتابعة غير موجودة'; end if;
  if p_action = 'link' then   -- booked from this follow-up («مريض جاي متابعة»): that booking is its answer, whatever its day
    return jsonb_build_object('id', f.id, 'linked', clinic_reception.follow_up_link(f.id, (p_payload->>'appointment_id')::uuid, me));
  end if;
  if f.status <> 'open' then raise exception 'المتابعة دي اتقفلت بالفعل'; end if;
  if f.doctor_request and p_action = 'postpone' then raise exception 'ده ميعاد طلبه الدكتور — احجز في اليوم اللي يناسب المريض، والدكتور بس اللي يغيّر الميعاد'; end if;
  if f.doctor_request and p_action = 'close' and not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'قفل متابعة طلبها الدكتور للاستقبال أو خدمة العملاء أو المدير' using errcode = '42501'; end if;
  if p_action = 'attempt' then
    update clinic_reception.follow_ups set attempts = attempts + 1, last_attempt_at = now(), updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'attempt', left(nullif(btrim(p_payload->>'note'), ''), 200), me);
  elsif p_action = 'postpone' then
    d := nullif(p_payload->>'due_date', '')::date;
    if d is null or d <= today then raise exception 'اختار تاريخ جديد بعد النهارده'; end if;
    update clinic_reception.follow_ups set due_date = d, updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'postponed', to_char(f.due_date, 'YYYY-MM-DD') || ' → ' || to_char(d, 'YYYY-MM-DD'), me);
  elsif p_action = 'close' then
    if length(btrim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب قفل المتابعة'; end if;
    update clinic_reception.follow_ups set status = 'closed', close_reason = left(btrim(p_payload->>'reason'), 200), updated_at = now() where id = f.id;
    insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) values (f.id, 'closed', left(btrim(p_payload->>'reason'), 200), me);
  else
    raise exception 'إجراء غير معروف';
  end if;
  return jsonb_build_object('id', f.id, 'ok', true);
end $$;$def$, 'create or replace function public.clinic_reception_follow_ups(', 'create or replace function ' || sch || '.clinic_reception_follow_ups(');
end $wall$;

drop function public.care_old_patients_propose(uuid, text, int, boolean);
drop function clinic_reception.care_old_candidates(uuid, text);
drop function clinic_reception.care_session_done();
drop function clinic_reception.care_missed();
drop function clinic_reception.care_surgery_moved();
drop function clinic_reception.care_after_done(uuid, uuid);
drop function clinic_reception.care_physio_auto(uuid, uuid, uuid, uuid, uuid);
drop function clinic_reception.care_no_follow_up(uuid, boolean, uuid);
drop function clinic_reception.doctor_care_save(uuid, jsonb, uuid);
drop function clinic_reception.doctor_care(uuid);
drop function clinic_reception.care_has_next(uuid);
drop function clinic_reception.care_items(uuid);
drop function clinic_reception.care_requests_sync(uuid, uuid);
drop function clinic_reception.care_plan_make(uuid, uuid, uuid, uuid, jsonb, boolean, uuid);
drop function clinic_reception.care_plan_declined(uuid, text, uuid);
drop function clinic_reception.care_plan_close(uuid, text, uuid);
drop function clinic_reception.care_add(uuid, uuid, uuid, uuid, text, date, int, text, uuid, boolean, uuid, boolean, text, uuid);
drop function clinic_reception.care_row(uuid);
drop function clinic_reception.care_waits(clinic_reception.follow_ups, date);
drop function clinic_reception.care_workday(uuid, date, date[]);
drop function clinic_reception.care_session(text, text);
drop function clinic_reception.care_dept(text);
drop function clinic_reception.care_outside();
drop function clinic_reception.care_defaults();
-- the old functions know dates only: everything else that waits is paused, and requests done outside stay closed
update clinic_reception.follow_ups set status = 'closed', close_reason = 'متوقفة مؤقتًا (رجوع نسخة)', updated_at = now() where kind <> 'date' and status = 'open';

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END rollback body <<<
insert into dry select 'Z1 rollback: the six functions of «مواعيد المتابعة» are the previous ones, the public wrapper AND the body behind it', 'same same', x, x = 'same same' from (select case when f = md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) || md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.follow_up_link_booking()'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.follow_up_link(uuid,uuid,uuid)'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.doctor_follow_ups(uuid)'::regprocedure)) || md5(pg_get_functiondef('clinic_reception.doctor_follow_ups_save(uuid,jsonb,uuid)'::regprocedure)) then 'same' else 'differs' end || ' ' || case when fw = md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) || ' ' || coalesce(md5(pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)'))), 'no wall') then 'same' else 'differs' end x from was) z;
insert into dry select 'Z2 the reminders and the bookings of before are all there', n || ' ' || a, c || ' ' || b, c = n and b = a from was, (select count(*) c from clinic_reception.follow_ups where kind = 'date' and note is distinct from 'تجربة تراجع') y, (select count(*) b from clinic_reception.appointments q join public.admins g on g.id = q.created_by where coalesce(g.email, '') !~ '^(keep|wall)-.*@invalid\.test$') z;
select step, expected, actual, case when ok then 'PASS' when ok is null and expected = 'INFO' then 'INFO' else 'FAIL' end result from dry order by case when ok then 2 when ok is null and expected = 'INFO' then 1 else 0 end, step;
rollback;
