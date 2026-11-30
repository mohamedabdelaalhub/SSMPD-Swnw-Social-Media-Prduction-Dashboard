-- «ربط الليدز بالحجز» (owner 2026-11-29: «لو الريسبشن عمل حجز للخدمة دي المفروض يسجل اوتوماتيك على الليدز ان الليد ده حجز خدمة
-- … ورقم الحجز الاخير بتاع الليد ده يظهر له اوتوماتيك، ما يقعدش يدور عليه عند الريسبشن»). Main chat 7 approved the plan:
-- cancel → «قيد المتابعة», link by the patient file only (no phone matching), no age limit on the lead.
--
--   1) clinic_reception.auto_link_lead_booking — DEFERRABLE INITIALLY DEFERRED constraint trigger AFTER INSERT on appointments.
--      Runs at commit, after the whole booking command (so a booking that came from the lead keeps its own lead_link and is
--      skipped). Live workspace only; the appointment must still be 'booked' and must have no attribution with a lead_id.
--      The lead = the newest OPEN lead whose leads.patient_id = clinic_reception.patients.patient_id of that appointment.
--      Open = new / in_progress / booked / booked_on_system / interested_undecided / no_response / missing_data.
--      Never touched: rejected (خسران), invalid_number, service_done (بقى مريض), or a lead marked do_not_contact (leads.do_not_contact
--      or patient360_contacts). A manual attribution without a lead (e.g. فيزيتا) is NOT overwritten.
--      It writes the attribution's lead_id (new row, or fills lead_id on an existing row that has none and source 'unknown');
--      the existing trigger clinic_reception.sync_lead_booking then sets booked_on_system + booking_reference + booking_date,
--      and trg_log_lead_status_change writes lead_status_log. A lead attempt «حجز تلقائي من الاستقبال: …» is added by the
--      booking employee. The phone is NOT used (reception_system_bridge: «لا تستنتج الربط من الهاتف»).
--   2) clinic_reception.lead_booking_status_follow — AFTER UPDATE OF status, starts_at on appointments (live only):
--      cancelled / no_show and the lead is still booked_on_system and has no other active booking (booked/arrived/completed)
--      → lead back to in_progress + attempt «الحجز اتلغى من الاستقبال …» / «المريض ماجاش …»; if another active booking exists
--      the lead stays booked and booking_reference/booking_date move to it. A reschedule refreshes booking_date.
--   3) public.lead_latest_booking(p_lead) — read-only. Same visibility as the leads RLS (super admin, general manager,
--      reception, customer service on their own assigned lead, the leads-archive grant). Returns the newest booking of the
--      lead (via its attributions, else via its linked patient file): short number, service, doctor, day + time, status,
--      whether the link was automatic, and the workspace (for «افتح الحجز»).
-- Nothing existing is removed: the manual status select, «احجز للمريض», lead_link, sync_lead_booking stay as they are.
-- Rollback: supabase/rollbacks/20261129170000_lead_auto_booking_link.rollback.sql
begin;

do $$ begin
  if to_regclass('clinic_reception.attributions') is null or to_regclass('clinic_reception.appointments') is null
     or to_regprocedure('clinic_reception.sync_lead_booking()') is null or to_regclass('public.lead_attempts') is null
     or to_regprocedure('public.has_leads_archive_grant()') is null or to_regclass('public.patient360_contacts') is null then
    raise exception 'مكونات الحجز أو الليدز غير موجودة';
  end if;
  if to_regprocedure('clinic_reception.auto_link_lead_booking()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.auto_link_lead_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; arch uuid; l public.leads%rowtype; att clinic_reception.attributions%rowtype;
        note text; doc text;
begin
  select * into a from clinic_reception.appointments where id = new.id;
  if not found or a.status <> 'booked' then return null; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = a.workspace_id and mode = 'live') then return null; end if;
  select * into att from clinic_reception.attributions where appointment_id = a.id;
  if found and (att.lead_id is not null or att.source <> 'unknown') then return null; end if;
  select patient_id into arch from clinic_reception.patients where id = a.patient_id;
  if arch is null then return null; end if;
  select * into l from public.leads x
   where x.patient_id = arch
     and x.current_status in ('new', 'in_progress', 'booked', 'booked_on_system', 'interested_undecided', 'no_response', 'missing_data')
     and not coalesce(x.do_not_contact, false)
     and not exists (select 1 from public.patient360_contacts c where c.lead_id = x.id and c.do_not_contact)
   order by x.created_at desc limit 1;
  if not found then return null; end if;
  if att.appointment_id is null then
    insert into clinic_reception.attributions(appointment_id, workspace_id, lead_id, source, evidence, campaign_id, adset_id, ad_id,
        creative_id, utm_source, utm_medium, utm_campaign, notes, created_by, snapshot)
      values (a.id, a.workspace_id, l.id, l.source, 'unknown', l.meta_campaign_id, l.meta_adset_id, l.meta_ad_id, l.meta_creative_id,
        l.utm_source, l.utm_medium, l.utm_campaign, 'ربط تلقائي من حجز الاستقبال — نفس ملف المريض', a.created_by,
        jsonb_build_object('auto', true, 'by', 'patient_file', 'source', l.source))
      on conflict (appointment_id) do nothing;
  else
    update clinic_reception.attributions set lead_id = l.id, source = l.source,
           notes = 'ربط تلقائي من حجز الاستقبال — نفس ملف المريض',
           snapshot = snapshot || jsonb_build_object('auto', true, 'by', 'patient_file', 'source', l.source)
     where appointment_id = a.id and lead_id is null and source = 'unknown';
  end if;
  if not exists (select 1 from clinic_reception.attributions where appointment_id = a.id and lead_id = l.id) then return null; end if;
  update clinic_reception.appointments set source = l.source where id = a.id and source = 'unknown';
  -- sync_lead_booking only upgrades new / in_progress / booked; the other open statuses are a booking too
  update public.leads set current_status = 'booked_on_system'
   where id = l.id and current_status in ('interested_undecided', 'no_response', 'missing_data');
  select name into doc from clinic_reception.providers where id = a.provider_id;
  note := 'حجز تلقائي من الاستقبال: ' || coalesce(doc, '') || ' — ' || to_char(a.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI');
  if not exists (select 1 from public.lead_attempts where lead_id = l.id and notes = note) then
    insert into public.lead_attempts(lead_id, employee_id, result, notes) values (l.id, a.created_by, 'other', note);
  end if;
  return null;
end $$;
revoke all on function clinic_reception.auto_link_lead_booking() from public, anon, authenticated;

create constraint trigger reception_auto_link_lead after insert on clinic_reception.appointments
  deferrable initially deferred for each row execute function clinic_reception.auto_link_lead_booking();

create function clinic_reception.lead_booking_status_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare lid uuid; other clinic_reception.appointments%rowtype; st text; doc text; note text;
begin
  if not exists (select 1 from clinic_reception.workspaces where id = new.workspace_id and mode = 'live') then return new; end if;
  select lead_id into lid from clinic_reception.attributions where appointment_id = new.id and lead_id is not null;
  if lid is null then return new; end if;
  if new.status in ('cancelled', 'no_show') and old.status is distinct from new.status and old.status not in ('cancelled', 'no_show') then
    select current_status into st from public.leads where id = lid;
    if st is distinct from 'booked_on_system' then return new; end if;
    select a.* into other from clinic_reception.attributions t join clinic_reception.appointments a on a.id = t.appointment_id
     where t.lead_id = lid and a.id <> new.id and a.status in ('booked', 'arrived', 'completed')
     order by a.starts_at desc limit 1;
    select name into doc from clinic_reception.providers where id = new.provider_id;
    note := case new.status when 'cancelled' then 'الحجز اتلغى من الاستقبال: ' else 'المريض ماجاش للحجز: ' end
            || coalesce(doc, '') || ' — ' || to_char(new.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI');
    if other.id is null then
      update public.leads set current_status = 'in_progress' where id = lid and current_status = 'booked_on_system';
      note := note || ' — الليد رجع «قيد المتابعة»';
    else
      update public.leads set booking_reference = 'RX-' || other.id::text,
             booking_date = (other.starts_at at time zone 'Africa/Cairo')::date where id = lid;
    end if;
    if not exists (select 1 from public.lead_attempts where lead_id = lid and notes = note) then
      insert into public.lead_attempts(lead_id, employee_id, result, notes) values (lid, coalesce(public.my_admin_id(), new.created_by), 'other', note);
    end if;
  elsif new.starts_at is distinct from old.starts_at and new.status = 'booked' then
    update public.leads set booking_date = (new.starts_at at time zone 'Africa/Cairo')::date
     where id = lid and booking_reference = 'RX-' || new.id::text;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.lead_booking_status_follow() from public, anon, authenticated;

create trigger reception_lead_booking_follow after update of status, starts_at on clinic_reception.appointments
  for each row execute function clinic_reception.lead_booking_status_follow();

create function public.lead_latest_booking(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; r record;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and l.assigned_to = me) or public.has_leads_archive_grant()) then
    raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501';
  end if;
  select a.id, a.workspace_id, a.starts_at, a.status, s.name service, pr.name doctor,
         coalesce((t.snapshot->>'auto')::boolean, false) auto, (t.lead_id = l.id) via_lead
    into r
    from clinic_reception.appointments a
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    left join clinic_reception.attributions t on t.appointment_id = a.id
    left join clinic_reception.services s on s.id = a.service_id
    left join clinic_reception.providers pr on pr.id = a.provider_id
   where t.lead_id = l.id
      or (l.patient_id is not null and a.patient_id in (select p.id from clinic_reception.patients p where p.patient_id = l.patient_id))
   order by a.created_at desc limit 1;
  if r.id is null then return jsonb_build_object('found', false); end if;
  return jsonb_build_object('found', true, 'appointment_id', r.id, 'workspace_id', r.workspace_id,
    'number', upper(left(r.id::text, 8)), 'service', r.service, 'doctor', r.doctor,
    'day', to_char(r.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
    'time', to_char(r.starts_at at time zone 'Africa/Cairo', 'HH24:MI'), 'status', r.status,
    'status_label', case r.status when 'booked' then 'محجوز' when 'arrived' then 'حضر' when 'completed' then 'تم التنفيذ'
                                  when 'cancelled' then 'ملغي' when 'no_show' then 'ماجاش' else r.status end,
    'auto', coalesce(r.auto, false), 'linked', coalesce(r.via_lead, false));
end $$;
revoke all on function public.lead_latest_booking(uuid) from public, anon;
grant execute on function public.lead_latest_booking(uuid) to authenticated;

commit;
