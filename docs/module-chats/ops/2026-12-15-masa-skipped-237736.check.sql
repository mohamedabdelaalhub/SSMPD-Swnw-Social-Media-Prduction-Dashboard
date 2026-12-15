-- READ-ONLY (ROLLBACK; only a session temp table is written) — why Masa booking 237736 (12-14, file 12648, receipt 4144) was
-- «skipped — محجوزله على السيستم», and the same patient's other 12-14 appointments. No names / phones printed: ids, roles, times only.
--   1. the external_bookings row of 237736: state / review_kind / reason / day_only / who resolved it (role) / when, and the audit row
--      'auto_booking_dismissed' (the reason text is typed by the person who pressed «تجاهل» — there is no automatic rule with that text);
--   2. the patient it points to (public_patient_id / candidate_patient_id → reception patient) and EVERY appointment of that patient on
--      12-14 (time, doctor, service, status, source, created by role, and the Masa booking it came from if any);
--   3. every other Masa booking / invoice / receipt of file 12648 on 12-13..15 (official ids, doctor, state, appointment).
begin;
set local statement_timeout = '60s';
create temp table t(n serial, k text, v text) on commit drop;
do $$
declare e clinic_reception.external_bookings%rowtype; rp uuid[]; pp uuid[];
begin
  select * into e from clinic_reception.external_bookings where source = 'masa' and official_booking_id = '237736' order by updated_at desc limit 1;
  insert into t(k, v) values ('1 external 237736', case when e.id is null then 'NOT FOUND' else jsonb_build_object('state', e.state, 'review_kind', e.review_kind, 'reason', e.reason,
    'day', e.day, 'day_only', e.day_only, 'starts', to_char(e.starts_at at time zone 'Africa/Cairo', 'HH24:MI'), 'masa_doctor', e.masa_doctor_id, 'attempts', e.attempts,
    'resolved_by_role', (select role from public.admins where id = e.resolved_by), 'created', to_char(e.created_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'),
    'updated', to_char(e.updated_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'), 'has_public_patient', e.public_patient_id is not null,
    'has_candidate', e.candidate_patient_id is not null, 'has_reception_patient', e.reception_patient_id is not null)::text end);
  insert into t(k, v) select '1 audit', a.action || ' by ' || coalesce((select role from public.admins where id = a.actor_id), '?') || ' at ' ||
      to_char(a.created_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI') || ' ' || coalesce(a.detail->>'reason', '')
    from clinic_reception.audit a where a.entity_id = e.id order by a.created_at;
  -- the patient: reception patient(s) behind the external row (direct, or via the archive file)
  select array_agg(distinct x) into rp from (
    select e.reception_patient_id x union all
    select p.id from clinic_reception.patients p where p.patient_id in (e.public_patient_id, e.candidate_patient_id) and p.workspace_id in (select id from clinic_reception.workspaces where mode = 'live')
    union all
    select ee.reception_patient_id from clinic_reception.external_bookings ee where ee.source = 'masa' and ee.official_booking_id in (
      select official_booking_id from clinic_finance.masa_invoices where masa_patient_id = '12648' union select official_booking_id from clinic_finance.masa_receipts where masa_patient_id = '12648')) s where x is not null;
  insert into t(k, v) values ('2 reception patients found', coalesce(array_length(rp, 1), 0)::text);
  insert into t(k, v) select '2 appointment 12-14', jsonb_build_object('appointment', a.id, 'at', to_char(a.starts_at at time zone 'Africa/Cairo', 'HH24:MI'),
      'doctor', pr.name, 'service', s.name, 'status', a.status, 'source', a.source, 'by_role', (select role from public.admins where id = a.created_by),
      'from_masa_booking', (select ee.official_booking_id from clinic_reception.external_bookings ee where ee.appointment_id = a.id and ee.source = 'masa' limit 1),
      'visit_status', (select v.status from clinic_reception.visits v where v.appointment_id = a.id))::text
    from clinic_reception.appointments a left join clinic_reception.providers pr on pr.id = a.provider_id left join clinic_reception.services s on s.id = a.service_id
   where a.patient_id = any(coalesce(rp, '{}')) and (a.starts_at at time zone 'Africa/Cairo')::date = date '2026-12-14' order by a.starts_at;
  insert into t(k, v) select '3 masa booking of 12648', jsonb_build_object('booking', b, 'external_state', (select ee.state from clinic_reception.external_bookings ee where ee.source = 'masa' and ee.official_booking_id = b order by ee.updated_at desc limit 1),
      'appointment', (select ee.appointment_id from clinic_reception.external_bookings ee where ee.source = 'masa' and ee.official_booking_id = b and ee.appointment_id is not null limit 1),
      'mirror', (select jsonb_build_object('doctor', m.masa_doctor_id, 'starts', to_char(m.starts_at at time zone 'Africa/Cairo', 'MM-DD HH24:MI'), 'day_only', m.day_only, 'status', m.status, 'service', m.needed_service)
                   from clinic_reception.masa_bookings m where m.official_booking_id = b))::text
    from (select official_booking_id b from clinic_finance.masa_invoices where masa_patient_id = '12648' and day between date '2026-12-13' and date '2026-12-15'
          union select official_booking_id from clinic_finance.masa_receipts where masa_patient_id = '12648' and day between date '2026-12-13' and date '2026-12-15'
          union select '237736') q where b is not null;
end $$;
select n, k, v from t order by n;
rollback;
