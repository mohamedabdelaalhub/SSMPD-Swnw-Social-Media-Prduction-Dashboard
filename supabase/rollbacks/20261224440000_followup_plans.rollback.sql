-- Rollback of 20261224440000_followup_plans.sql: the functions of 20261224360000 come back word for word. The plans and their items are kept (table, columns): items still waiting are paused as
-- «متوقفة مؤقتًا (رجوع نسخة)», booked ones stay booked; applying the migration again makes the paused ones wait again. The dates the doctors wrote are untouched.
begin;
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
commit;
