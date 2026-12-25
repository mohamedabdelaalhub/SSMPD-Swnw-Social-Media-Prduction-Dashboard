-- Follow-up plans (owner 2026-12-24 «موافق على الخمسة»; requests 27 and question 10 of the medical director): repeated visits, a surgery with its follow-ups, the physiotherapy plan with its
-- reminder, laser / cosmetic every 21 days, the automatic consultation after two weeks, the services a doctor asks for that are done at the centre, and the patient's adherence to the plan.
-- Built on 20261224360000: every item is a row of clinic_reception.follow_ups, so «متابعات مطلوبة», the usual booking window and the links to bookings stay the one place. A plan has its own record.
-- WHAT IS AUTOMATIC IS ONLY A PROPOSAL: no slot of a doctor is taken, no booking, order or price is written and nothing is sent to a patient. Reception confirms with the patient and books in the
-- usual window. Nothing is created for old patients by this file (section 9 is a separate function for the super admin, dry-run by default).
-- The defaults, all in clinic_reception.care_defaults(): consultation after 14 days (only after a «كشف» finished with no follow-up and without «لا حاجة إلى متابعة»); physiotherapy without a plan: 3 sessions
-- a week for 4 weeks; laser / cosmetic: 21 days after the last session done, a missed one moves 7 days, twice at most, then reception is asked to call; reception sees an item 14 days before its day.
-- 1. follow_ups + plan_id, kind, title, place, seq, undated, auto, moves, needs_call, missed_on, with_plan, source_ref;  table care_plans (RLS on, no grants)
-- 2. public.doctor_day: a wrapper (previous body = clinic_reception.doctor_day_before_care): «care» in note_save / done / the new action care; «patient» + care {auto, plans, requests, adherence}
-- 3. public.clinic_reception_follow_ups: scope 'waiting' = «يحتاج متابعة» (due within 14 days or late, late first, one patient together); a proposal can be moved by reception, a date the doctor wrote cannot
-- 4. triggers, each of which never blocks the work it follows: a session done → the next laser proposal / the physiotherapy plan; a missed laser session → moved; a surgery booked on another day → its follow-ups move
-- Adherence = items done ÷ items due, of what this doctor asked for. Due = its confirmed day passed, it was missed, or the patient declined it. Not due yet, not confirmed by reception, or done outside
-- with no result on file: shown with their counts and never lower the number; a day that passed with nobody confirming it is a warning beside the number. Medicines taken at home are not in it (they have their own percentage, rx_adherence).
-- Rollback: supabase/rollbacks/20261224440000_followup_plans.rollback.sql   PGlite: tests/followup-plans-sql.cjs   Live dry-run: tests/followup-plans-live-rollback.sql
begin;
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
commit;
