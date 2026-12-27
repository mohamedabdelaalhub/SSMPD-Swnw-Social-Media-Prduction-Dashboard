-- «مرضى محتاجين رد» — the end-of-shift list (owner 2026-12-24 «ابني التلاتة», third picture; docs/owner-decisions/01-look-and-use).
-- Bookings whose time has passed and nobody said «جه» or «ماجاش» stay «محجوز» for ever. The cashier with an open shift gets them as a
-- list with one tap each. The list never blocks the hand-over, and it is not a new approval step.
-- ONE new function; no table, no change to any existing function:
--   public.clinic_reception_shift_replies(p_workspace, p_action, p_payload, p_token)
--     list   : read-only. The caller's own OPEN shift on the LIVE workspace → bookings still «محجوز» whose time has passed, from the start of
--              the working day the shift was opened in, plus the caller's own «ماجاش» of this shift that can still be taken back.
--              No open shift, or a trial workspace → shift null and no rows.
--     came   : «جه» → the existing public.clinic_reception_journey_command('arrive') (same role check, same visit, same queue). Only on a booking
--              still «محجوز». When it is recorded more than an hour after the booked time, the «وصلت، انت في الانتظار» messages (patient and
--              doctor) that this step queues are cancelled in the same transaction: they would arrive hours late.
--     undo   : «رجّعها، دوست غلط» → a mistaken «ماجاش» goes back to «محجوز». Only the caller's OWN no-show, recorded during the caller's
--              shift that is still open, and only while nothing else happened to the booking. It gives back what the no-show took: the queue
--              entry, the held follow-up, the lead's «محجوز على السيستم». Messages the no-show cancelled stay cancelled (the time has passed) and
--              the «تم تأكيد حجزك» message a return to «محجوز» queues is cancelled in the same transaction. Written in the audit and the journey.
--   «ماجاش» and «اتأجل» use the existing clinic_reception_journey_command('no_show') and clinic_reception_journey_reschedule as they are.
-- Rollback: supabase/rollbacks/20261224210000_shift_replies.rollback.sql — live dry-run: tests/shift-replies-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.business_day(timestamptz)') is null then
    raise exception 'clinic_reception_journey_command / access / business_day غير موجودة'; end if;
end $$;

create function public.clinic_reception_shift_replies(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb, p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := clinic_reception.access(p_workspace, 'view');
  sh clinic_reception.shifts%rowtype; a clinic_reception.appointments%rowtype; v_day date; v_rows jsonb; r jsonb;
  v_at timestamptz; v_key text; v_lead uuid; v_note record; v_held record;
begin
  if not (public.has_role('reception') or public.has_role('super_admin') or public.has_role('general_manager')) then
    raise exception 'القايمة دي لموظف الاستقبال' using errcode = '42501'; end if;
  if p_action not in ('list', 'came', 'undo') then raise exception 'إجراء غير معروف'; end if;
  select s.* into sh from clinic_reception.shifts s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
   where s.workspace_id = p_workspace and s.cashier_id = me and s.status = 'open' order by s.opened_at desc limit 1;

  if p_action = 'list' then
    if sh.id is null then return jsonb_build_object('shift', null, 'rows', '[]'::jsonb); end if;
    v_day := clinic_reception.business_day(sh.opened_at);
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'service', x.service, 'provider', x.provider, 'starts_at', x.starts_at,
             'day', (x.starts_at at time zone 'Africa/Cairo')::date, 'needs_service', x.service_later, 'state', x.state) order by x.starts_at, x.id), '[]'::jsonb)
      into v_rows from (
        select b.id, p.name, coalesce(s.name, '') as service, coalesce(pr.name, '') as provider, b.starts_at, b.service_later, b.status as state
          from clinic_reception.appointments b
          join clinic_reception.patients p on p.id = b.patient_id
          left join clinic_reception.services s on s.id = b.service_id
          left join clinic_reception.providers pr on pr.id = b.provider_id
         where b.workspace_id = p_workspace and b.starts_at <= now() and b.starts_at > sh.opened_at - interval '24 hours'
           and clinic_reception.business_day(b.starts_at) >= v_day
           and (b.status = 'booked'
                or (b.status = 'no_show' and exists (select 1 from clinic_reception.audit u where u.workspace_id = p_workspace and u.entity_id = b.id
                      and u.action = 'no_show' and u.actor_id = me and u.created_at >= sh.opened_at)))) x;
    return jsonb_build_object('shift', sh.id, 'rows', v_rows);
  end if;

  if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'طلب غير صالح'; end if;
  v_key := case when p_action = 'undo' then 'no-show-undo:' || p_token::text else p_token::text end;
  select b.* into a from clinic_reception.appointments b where b.id = nullif(p_payload->>'id', '')::uuid and b.workspace_id = p_workspace for update;
  if not found then raise exception 'الحجز غير متاح'; end if;
  -- the same tap sent twice (lost connection): the first answer stands
  if exists (select 1 from clinic_reception.journey_events e where e.workspace_id = p_workspace and e.idempotency_key = v_key and e.appointment_id = a.id) then
    return jsonb_build_object('id', a.id, 'state', a.status, 'duplicate', true); end if;
  if sh.id is null then raise exception 'مفيش وردية مفتوحة باسمك'; end if;

  if p_action = 'came' then
    if a.status <> 'booked' then raise exception 'الحجز ده اتسجّل له رد خلاص. اقفل القايمة وافتحها تاني.'; end if;
    if a.starts_at > now() then raise exception 'ميعاد المريض لسه ما جاش'; end if;
    r := public.clinic_reception_journey_command(p_workspace, 'arrive', jsonb_build_object('appointment_id', a.id, 'method', 'reception',
           'metadata', jsonb_build_object('from', 'shift_replies')), p_token);
    if a.starts_at < now() - interval '1 hour' then
      update clinic_reception.outbox o set status = 'cancelled'
       where o.workspace_id = p_workspace and o.appointment_id = a.id and o.created_at = now() and o.status in ('draft', 'approved');
    end if;
    return jsonb_build_object('id', a.id, 'state', 'arrived', 'visit_id', r->>'visit_id');
  end if;

  -- undo
  select max(u.created_at) into v_at from clinic_reception.audit u
   where u.workspace_id = p_workspace and u.entity_id = a.id and u.action = 'no_show' and u.actor_id = me and u.created_at >= sh.opened_at;
  if a.status <> 'no_show' or v_at is null then raise exception 'ينفع ترجّع «ماجاش» اللي انت سجّلتها في ورديتك دي بس'; end if;
  begin
    update clinic_reception.appointments set status = 'booked', cancel_reason = null where id = a.id;
  exception when unique_violation or exclusion_violation then
    raise exception 'الميعاد ده اتحجز لمريض تاني. اعمل للمريض حجز جديد.';
  end;
  update clinic_reception.outbox o set status = 'cancelled'
   where o.workspace_id = p_workspace and o.appointment_id = a.id and o.created_at = now() and o.status in ('draft', 'approved');
  update clinic_reception.queue_entries q set status = 'expected', updated_by = me, updated_at = now()
   where q.appointment_id = a.id and q.status in ('no_show', 'expected');
  -- the follow-up this no-show released (same moment), unless another booking took it since
  for v_held in select f.follow_up_id from clinic_reception.follow_up_uses f where f.appointment_id = a.id and f.status = 'released' and f.updated_at = v_at loop
    if clinic_reception.follow_up_left(v_held.follow_up_id, a.id) < 1 then raise exception 'المتابعة دي اتحجزت في ميعاد تاني. اعمل للمريض حجز جديد.'; end if;
    update clinic_reception.follow_up_uses set status = 'held', updated_at = now() where appointment_id = a.id;
  end loop;
  -- the lead this no-show moved (its note was written at the same moment)
  select t.lead_id into v_lead from clinic_reception.attributions t where t.appointment_id = a.id;
  if v_lead is not null then
    select n.id, n.notes into v_note from public.lead_attempts n
     where n.lead_id = v_lead and n.attempt_date = v_at and n.notes like 'المريض ماجاش للحجز: %' limit 1;
    if found then
      update public.leads l set current_status = 'booked_on_system', booking_reference = 'RX-' || a.id::text,
             booking_date = (a.starts_at at time zone 'Africa/Cairo')::date
       where l.id = v_lead and l.current_status in ('in_progress', 'booked_on_system');
      update public.lead_attempts set notes = 'اترجعت (اتسجّلت بالغلط): ' || v_note.notes where id = v_note.id;
    end if;
  end if;
  update clinic_reception.journey_events e set metadata = e.metadata || jsonb_build_object('mistaken', true)
   where e.appointment_id = a.id and e.event_type = 'appointment.no_show' and e.event_at = v_at;
  insert into clinic_reception.journey_events(workspace_id, appointment_id, patient_id, provider_id, event_type, actor_id, source, idempotency_key, metadata)
    values (p_workspace, a.id, a.patient_id, a.provider_id, 'appointment.no_show_undone', me, 'dashboard', v_key, jsonb_build_object('mistaken', true));
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'no_show_undo', a.id, jsonb_build_object('shift_id', sh.id, 'reason_was', a.cancel_reason));
  return jsonb_build_object('id', a.id, 'state', 'booked');
end $$;
revoke all on function public.clinic_reception_shift_replies(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_shift_replies(uuid, text, jsonb, uuid) to authenticated;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
