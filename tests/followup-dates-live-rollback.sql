-- Live dry-run of 20261224360000_doctor_followup_dates.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. The only booking made is an invented one that goes too, nothing is sent, and no patient,
-- phone, note or doctor is read out: the INFO rows are COUNTS only. The doctor's save is tried on ONE booking of today that belongs to a plain doctor account, chosen inside and never printed
-- (its rows vanish with the ROLLBACK); when there is none today, those steps say so.
-- Output: ONE table, FAILURES FIRST. tests/followup-dates-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
savepoint followup_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
create temp table was as select md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) dd, md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) fu, md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) || ' ' || coalesce(md5(pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)'))), 'no wall') fw,
  md5(pg_get_functiondef('clinic_reception.follow_up_link_booking()'::regprocedure)) lk, (select count(*) from clinic_reception.follow_ups) n;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.doctor_day_before_followups(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.follow_ups') is null or to_regprocedure('clinic_reception.follow_up_link_booking()') is null or to_regprocedure('public.doctor_day(text,jsonb)') is null
     or to_regprocedure('clinic_reception.doctor_day_own(uuid)') is null or to_regprocedure('public.report_my_doctor_keys()') is null or to_regclass('clinic_reception.commands') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

alter table clinic_reception.follow_ups add column if not exists doctor_request boolean not null default false;
create index if not exists follow_ups_source_idx on clinic_reception.follow_ups(source_appointment_id) where doctor_request;
create index if not exists follow_ups_booked_idx on clinic_reception.follow_ups(booked_appointment_id) where booked_appointment_id is not null;
alter table clinic_reception.follow_up_events drop constraint if exists follow_up_events_kind_check;
alter table clinic_reception.follow_up_events add constraint follow_up_events_kind_check check (kind in ('created', 'attempt', 'postponed', 'booked', 'closed', 'reopened', 'note'));

-- the reason stored when the doctor himself takes a date off (it then shows nowhere; the row and its events stay)
create function clinic_reception.doctor_follow_up_removed() returns text language sql immutable set search_path = pg_catalog as $$ select 'ألغاه الطبيب'::text $$;

-- one follow-up ↔ one booking of the same patient and doctor
create function clinic_reception.follow_up_link(p_id uuid, p_appointment uuid, p_me uuid) returns boolean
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

-- the dates of ONE visit as the doctor's sheet shows them
create function clinic_reception.doctor_follow_ups(p_appointment uuid) returns jsonb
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

create function clinic_reception.doctor_follow_ups_save(p_appointment uuid, p jsonb, p_me uuid) returns void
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

-- ---------------------------------------------------------------- the doctor's sheet
alter function public.doctor_day(text, jsonb) rename to doctor_day_before_followups;
alter function public.doctor_day_before_followups(text, jsonb) set schema clinic_reception;
create function public.doctor_day(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); r jsonb; appt uuid; has_f boolean := p_action in ('note_save', 'done') and jsonb_typeof(coalesce(p_payload, '{}')->'follow_ups') = 'object';
begin
  begin appt := nullif(p->>'appointment_id', '')::uuid; exception when others then appt := null; end;
  if has_f then perform clinic_reception.doctor_follow_ups_save(appt, p->'follow_ups', public.my_admin_id()); end if;   -- one transaction with what follows: all or nothing
  if has_f and p_action = 'note_save' and btrim(coalesce(p->>'note', '') || coalesce(p->>'diagnosis', '')) = ''
     and (not (p ? 'note' or p ? 'diagnosis') or not exists (select 1 from clinic_reception.doctor_visit_notes n where n.appointment_id = appt)) then
    r := '{"ok": true}';   -- dates only, no note written
  else
    r := clinic_reception.doctor_day_before_followups(p_action, p - 'follow_ups');
  end if;
  if has_f or p_action = 'patient' then r := coalesce(r, '{}') || jsonb_build_object('follow_ups', clinic_reception.doctor_follow_ups(appt)); end if;
  return r;
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;

-- ---------------------------------------------------------------- reception and customer service
-- the wall's mask knows names and phones; what a doctor or reception WROTE (reason, note, why it was closed) is hidden here from the same account, unless the owner opened «بيانات المرضى» for it
create function clinic_reception.follow_up_text_hidden() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare h boolean := false;
begin
  if to_regprocedure('public.ro_is_sup_user()') is not null and to_regprocedure('public.sup_patients()') is not null then execute 'select public.ro_is_sup_user() and not public.sup_patients()' into h; end if;
  return coalesce(h, false);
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
  if sch = 'public' then
    revoke all on function public.clinic_reception_follow_ups(uuid, text, jsonb) from public, anon;
    grant execute on function public.clinic_reception_follow_ups(uuid, text, jsonb) to authenticated;
  end if;
end $wall$;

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

-- booked from the follow-up in the usual window: the command's own payload says which one
create function clinic_reception.follow_up_link_command() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.action = 'book' and new.payload ? 'doctor_follow_up_id' and new.response->>'id' is not null then
    perform clinic_reception.follow_up_link(nullif(new.payload->>'doctor_follow_up_id', '')::uuid, (new.response->>'id')::uuid, new.actor_id);
  end if;
  return new;
exception when others then
  raise warning 'follow-up link skipped: %', sqlerrm;   -- never block a booking
  return new;
end $$;
create trigger follow_up_link_command after insert on clinic_reception.commands for each row execute function clinic_reception.follow_up_link_command();

-- the booking is cancelled → the doctor's date waits again; the cancellation is undone → booked again
create function clinic_reception.follow_up_booking_status() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  if new.status = 'cancelled' then
    with x as (update clinic_reception.follow_ups set status = 'open', booked_appointment_id = null, updated_at = now() where booked_appointment_id = new.id and doctor_request and status = 'booked' returning id)
      insert into clinic_reception.follow_up_events(follow_up_id, kind, note, actor_id) select id, 'reopened', new.id::text, public.my_admin_id() from x;
  elsif old.status = 'cancelled' then
    select e.follow_up_id into v from clinic_reception.follow_up_events e where e.kind = 'reopened' and e.note = new.id::text order by e.id desc limit 1;
    if v is not null then perform clinic_reception.follow_up_link(v, new.id, public.my_admin_id()); end if;
  end if;
  return new;
exception when others then
  raise warning 'follow-up status skipped: %', sqlerrm;   -- never block a cancellation
  return new;
end $$;
create trigger follow_up_booking_status after update of status on clinic_reception.appointments for each row
  when (old.status is distinct from new.status and (new.status = 'cancelled' or old.status = 'cancelled')) execute function clinic_reception.follow_up_booking_status();

revoke all on function clinic_reception.doctor_day_before_followups(text, jsonb) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_follow_up_removed() from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_link(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_follow_ups(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_follow_ups_save(uuid, jsonb, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_link_booking() from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_link_command() from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_booking_status() from public, anon, authenticated;
revoke all on function clinic_reception.follow_up_text_hidden() from public, anon, authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END migration body <<<
insert into dry select 'A1 anon refused, staff allowed', 'false true', x, x = 'false true' from (select bool_or(has_function_privilege('anon', f, 'execute'))::text || ' ' || bool_and(has_function_privilege('authenticated', f, 'execute'))::text x from unnest(array['public.doctor_day(text,jsonb)', 'public.clinic_reception_follow_ups(uuid,text,jsonb)']) f) z;
insert into dry select 'A2 the helpers are closed to staff', '0', count(*)::text, count(*) = 0 from unnest(array['clinic_reception.doctor_day_before_followups(text,jsonb)', 'clinic_reception.follow_up_link(uuid,uuid,uuid)', 'clinic_reception.doctor_follow_ups(uuid)', 'clinic_reception.doctor_follow_ups_save(uuid,jsonb,uuid)']) f where has_function_privilege('authenticated', f, 'execute');
insert into dry select 'A3 the previous doctor_day is kept word for word', 'same', case when x then 'same' else 'differs' end, x from (select md5(replace(pg_get_functiondef('clinic_reception.doctor_day_before_followups(text,jsonb)'::regprocedure), 'clinic_reception.doctor_day_before_followups(', 'public.doctor_day(')) = dd x from was) z;
insert into dry select 'A4 the triggers are on', '3', count(*)::text, count(*) = 3 from pg_trigger where not tgisinternal and tgname in ('follow_up_link_booking', 'follow_up_link_command', 'follow_up_booking_status');
insert into dry select 'A5 no old reminder became a doctor''s date', '0', count(*)::text, count(*) = 0 from clinic_reception.follow_ups where doctor_request;
insert into dry select 'I1 follow-ups today: open / booked / closed', 'INFO', count(*) filter (where status = 'open') || ' / ' || count(*) filter (where status = 'booked') || ' / ' || count(*) filter (where status = 'closed'), null from clinic_reception.follow_ups;
insert into dry select 'I2 doctors with a linked account / doctors with no «follow-up» service in the live workspace', 'INFO', (select count(distinct doctor_key) from clinic_people.people where admin_id is not null and nullif(btrim(doctor_key), '') is not null) || ' / ' ||
  (select count(*) from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id where w.mode = 'live' and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null and clinic_reception.follow_up_service(p.workspace_id, p.id) is null), null;
-- the read-only wall (20261218610000). The role is only given to an account invented here, and the row it reads is invented too; whatever it can read is counted, never printed
create temp table vis(who text, body jsonb);
insert into dry select 'V1 public is still the masking wrapper, word for word, and the new body is behind it', 'wrapper same new', case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is null then 'NO WALL HERE' else x end, case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is null then null else x = 'wrapper same new' end
  from (select case when pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure) like '%ro_shape(''patients'', ro_inner.clinic_reception_follow_ups(%' then 'wrapper' else 'NOT the wrapper' end || case when split_part(fw, ' ', 1) = md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) then ' same' else ' differs' end
    || case when pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)')) like '%doctor_request%' and split_part(fw, ' ', 2) <> md5(pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)'))) then ' new' else ' OLD BODY' end x from was) z;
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
  insert into clinic_reception.follow_ups(workspace_id, patient_id, provider_id, due_date, note, close_reason, source_appointment_id, created_by, doctor_request) values (ws, pt, pv, t + 1, 'سر الكلام', 'سر السبب', ap, desk, true) returning id into fid;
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
  insert into dry values ('V4 reception still reads them', 'all', case when js::text like '%سر الاسم%' and js::text like '%سر الكلام%' and js::text like '%سر السبب%' and js::text like '%01900000000%' then 'all' else 'something is missing' end,
    js::text like '%سر الاسم%' and js::text like '%سر الكلام%' and js::text like '%سر السبب%' and js::text like '%01900000000%');
exception when others then reset role; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into dry values ('V3 the read-only supervisor: no name, phone, reason, note or title in the list and the board', 'tried', 'stopped: ' || sqlstate || ' ' || left(sqlerrm, 200), false);
end $$;
-- >>> v end
create function pg_temp.act(p_admin uuid) returns void language plpgsql as $$ declare u uuid; begin select user_id into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', u, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'ALLOWED'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
do $$
declare doc uuid; rec uuid; nur uuid; ap uuid; ws uuid; js jsonb; x text; fid uuid; d1 date := (now() at time zone 'Africa/Cairo')::date + 7; d2 date := (now() at time zone 'Africa/Cairo')::date + 14; n int;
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
  perform pg_temp.act(rec);
  set local role authenticated; js := public.clinic_reception_follow_ups(ws, 'list', '{"scope":"waiting"}'); reset role;
  insert into dry select 'R1 «waiting» = every open follow-up', c::text, (js#>>'{counts,waiting}'), (js#>>'{counts,waiting}')::int = c and jsonb_array_length(js->'rows') = c from (select count(*)::int c from clinic_reception.follow_ups where workspace_id = ws and status = 'open') z;
  set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_follow_ups(%L, ''board'', ''{}'')', ws)); reset role; insert into dry values ('R2 the today board answers', 'ALLOWED', x, x = 'ALLOWED');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''note_save'', jsonb_build_object(''appointment_id'', %L, ''follow_ups'', ''{"items":[]}''::jsonb))', coalesce(ap, gen_random_uuid()))); reset role; insert into dry values ('R3 reception cannot write the doctor''s dates', '42501', x, x like '42501%');
  if doc is null then insert into dry values ('I3 a plain doctor with a booking today', 'INFO', 'none today: the doctor steps were not run', null); return; end if;
  perform pg_temp.act(doc);
  set local role authenticated; js := public.doctor_day('note_save', jsonb_build_object('appointment_id', ap, 'follow_ups', jsonb_build_object('items', jsonb_build_array(jsonb_build_object('date', d1), jsonb_build_object('date', d2)), 'reason', 'تجربة تراجع'))); reset role;
  insert into dry select 'D1 the doctor saves two dates', '2', count(*)::text, count(*) = 2 and jsonb_array_length(js#>'{follow_ups,visit}') = 2 from clinic_reception.follow_ups where doctor_request and source_appointment_id = ap and status in ('open', 'booked');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''note_save'', jsonb_build_object(''appointment_id'', %L, ''follow_ups'', jsonb_build_object(''items'', jsonb_build_array(jsonb_build_object(''date'', current_date - 1)))))', ap)); reset role; insert into dry values ('D2 a past day is refused', 'refused', x, x <> 'ALLOWED');
  set local role authenticated; x := pg_temp.no(format('select public.doctor_day(''note_save'', jsonb_build_object(''appointment_id'', %L, ''follow_ups'', ''{"items":[]}''::jsonb))', gen_random_uuid())); reset role; insert into dry values ('D3 a visit that is not his', '42501', x, x like '42501%');
  select id into fid from clinic_reception.follow_ups where doctor_request and source_appointment_id = ap and status = 'open' order by due_date desc limit 1;
  if fid is not null then
    perform pg_temp.act(rec); set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_follow_ups(%L, ''postpone'', jsonb_build_object(''id'', %L, ''due_date'', %L))', ws, fid, d2 + 5)); reset role; insert into dry values ('D4 reception cannot move it', 'refused', x, x <> 'ALLOWED');
    if nur is not null then perform pg_temp.act(nur); set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_follow_ups(%L, ''close'', jsonb_build_object(''id'', %L, ''reason'', ''سبب تجربة''))', ws, fid)); reset role; insert into dry values ('D5 nursing cannot close it', '42501', x, x <> 'ALLOWED'); end if;
    perform pg_temp.act(rec); set local role authenticated; x := pg_temp.no(format('select public.clinic_reception_follow_ups(%L, ''close'', jsonb_build_object(''id'', %L, ''reason'', ''سبب تجربة''))', ws, fid)); reset role; insert into dry values ('D6 reception closes it with a reason', 'ALLOWED', x, x = 'ALLOWED');
  end if;
  perform pg_temp.act(null);
end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.doctor_day_before_notes(text,jsonb)') is not null and pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure) not like '%doctor_day_before_followups%' then
    raise exception 'فيه تغيير أحدث على doctor_day فوق ده — رجّعه الأول'; end if;
  if to_regprocedure('clinic_reception.doctor_day_before_followups(text,jsonb)') is not null then
    drop function public.doctor_day(text, jsonb);
    alter function clinic_reception.doctor_day_before_followups(text, jsonb) set schema public;
    alter function public.doctor_day_before_followups(text, jsonb) rename to doctor_day;
    revoke all on function public.doctor_day(text, jsonb) from public, anon;
    grant execute on function public.doctor_day(text, jsonb) to authenticated;
  end if;
end $$;
drop trigger if exists follow_up_link_command on clinic_reception.commands;
drop trigger if exists follow_up_booking_status on clinic_reception.appointments;
-- Behind the read-only wall (20261218610000) the body lives in ro_inner and public.clinic_reception_follow_ups is only the masking wrapper of «مشرف النظام»: then the body is written
-- THERE and the public wrapper, its rights and the rights of the body are not touched. Without the wall (a local database) the public function itself is written.
do $wall$
declare sch text := case when to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)') is not null then 'ro_inner' else 'public' end;
begin
  execute replace($def$create or replace function public.clinic_reception_follow_ups(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; f clinic_reception.follow_ups%rowtype; v_id uuid; d date; today date := (now() at time zone 'Africa/Cairo')::date;
  sc text := coalesce(nullif(p_payload->>'scope', ''), 'due');
begin
  if p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'view');
    return jsonb_build_object('today', today, 'rows', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'phone', p.phone, 'file_no', p.file_no,
        'provider_id', x.provider_id, 'doctor_name', pr.name, 'service_id', x.service_id, 'service_name', s.name, 'due_date', x.due_date,
        'days', x.due_date - today, 'note', x.note, 'status', x.status, 'close_reason', x.close_reason, 'attempts', x.attempts,
        'last_attempt_at', x.last_attempt_at, 'booked_appointment_id', x.booked_appointment_id, 'created_at', x.created_at)
        order by x.due_date, p.name)
      from clinic_reception.follow_ups x
      join clinic_reception.patients p on p.id = x.patient_id
      join clinic_reception.providers pr on pr.id = x.provider_id
      left join clinic_reception.services s on s.id = x.service_id
      where x.workspace_id = p_workspace and case sc
        when 'late' then x.status = 'open' and x.due_date < today
        when 'booked' then x.status = 'booked'
        when 'all' then true
        else x.status = 'open' and x.due_date <= today + 14 end), '[]'::jsonb),
      'counts', (select jsonb_build_object('late', count(*) filter (where due_date < today), 'today', count(*) filter (where due_date = today),
                  'soon', count(*) filter (where due_date > today and due_date <= today + 14))
                 from clinic_reception.follow_ups where workspace_id = p_workspace and status = 'open'));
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
  if f.status <> 'open' then raise exception 'المتابعة دي اتقفلت بالفعل'; end if;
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

create or replace function clinic_reception.follow_up_link_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  if new.status <> 'booked' then return new; end if;
  select id into v from clinic_reception.follow_ups
   where workspace_id = new.workspace_id and patient_id = new.patient_id and provider_id = new.provider_id and status = 'open'
     and (new.starts_at at time zone 'Africa/Cairo')::date between due_date - 30 and due_date + 60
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
drop function if exists clinic_reception.follow_up_link_command();
drop function if exists clinic_reception.follow_up_booking_status();
drop function if exists clinic_reception.doctor_follow_ups_save(uuid, jsonb, uuid);
drop function if exists clinic_reception.doctor_follow_ups(uuid);
drop function if exists clinic_reception.follow_up_link(uuid, uuid, uuid);
drop function if exists clinic_reception.follow_up_text_hidden();
drop function if exists clinic_reception.doctor_follow_up_removed();
notify pgrst, 'reload schema';
-- >>> END rollback body <<<
insert into dry select 'Z1 rollback: doctor_day, the follow-up RPC (the public wrapper AND the body behind it) and the link are the previous ones', 'same same same', x, x = 'same same same' from (select case when md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) = dd then 'same' else 'differs' end || ' ' ||
  case when md5(pg_get_functiondef('public.clinic_reception_follow_ups(uuid,text,jsonb)'::regprocedure)) || ' ' || coalesce(md5(pg_get_functiondef(to_regprocedure('ro_inner.clinic_reception_follow_ups(uuid,text,jsonb)'))), 'no wall') = fw then 'same' else 'differs' end || ' ' || case when md5(pg_get_functiondef('clinic_reception.follow_up_link_booking()'::regprocedure)) = lk then 'same' else 'differs' end x from was) z;
insert into dry select 'Z2 the reminders of before are all there', n::text, c::text, c = n from was, (select count(*) c from clinic_reception.follow_ups where not doctor_request) z;
select step, expected, actual, case when ok then 'PASS' when ok is null and expected = 'INFO' then 'INFO' else 'FAIL' end result from dry order by case when ok then 2 when ok is null and expected = 'INFO' then 1 else 0 end, step;
rollback;
