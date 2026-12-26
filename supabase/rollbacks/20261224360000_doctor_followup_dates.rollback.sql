-- Rollback of 20261224360000_doctor_followup_dates.sql: the previous doctor_day, follow-up RPC and link trigger come back word for word. The dates the doctors asked for are kept: they stay
-- in «متابعات مطلوبة» as ordinary reminders (column doctor_request and the wider event list stay, so applying the migration again finds them).
begin;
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
commit;
