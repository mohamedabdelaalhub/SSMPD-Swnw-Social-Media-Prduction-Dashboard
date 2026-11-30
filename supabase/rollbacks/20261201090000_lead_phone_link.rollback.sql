-- Rollback of 20261201090000_lead_phone_link: the trigger function goes back to the patient-file rule only (20261129170000 body),
-- lead_latest_booking back to the 20261129200000 body, the phone RPCs / helpers / dismissal table are dropped.
-- Links already made (attributions, lead statuses, attempts, leads.patient_id set by a phone link) are KEPT: they are history.
begin;
create or replace function clinic_reception.auto_link_lead_booking() returns trigger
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

create or replace function public.lead_latest_booking(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; r record;
begin
  if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  select * into l from public.leads where id = p_lead;
  if not found or not (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
                       or (public.has_role('customer_service') and coalesce(l.assigned_to = me, false)) or public.has_leads_archive_grant()) then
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

drop function if exists public.lead_dismiss_booking_suggestion(uuid, uuid);
drop function if exists public.lead_link_booking_by_phone(uuid, uuid);
drop function if exists public.lead_phone_booking_suggestions(uuid[]);
drop function if exists public.lead_phone_booking_suggestion(uuid);
drop function if exists clinic_reception.phone_suggestion(uuid);
drop function if exists clinic_reception.link_lead_appointment(uuid, uuid, text, text, uuid);
drop function if exists clinic_reception.lead_visible(public.leads);
drop table if exists public.lead_booking_dismissals;
drop function if exists clinic_reception.phone10(text);
commit;
