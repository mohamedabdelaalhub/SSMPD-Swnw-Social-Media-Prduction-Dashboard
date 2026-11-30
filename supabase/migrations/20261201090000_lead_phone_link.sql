-- «ربط الحجز بالليد بنفس رقم التليفون» (owner 2026-11-30; case: a lead with NO patient file — its patient had a file with the same
-- phone — so the file-only trigger of 20261129170000 found nothing; 14 such open-lead bookings in the last 7 days).
-- Owner: mockup docs/ui-references/mockups/lead-phone-match.html «موافق», then «وبعد كده عايز الربط يبقى اوتوماتيك من غير ما الموظف
-- يدور على رقم حجز وكلام كتير ملوش معنى»; the 14 past cases «نربطهم مرة واحدة».
--   * phone key = the last 10 digits (clinic_reception.phone10), only when the number has 10+ digits.
--   1) clinic_reception.auto_link_lead_booking (replaced; same trigger): the patient-file rule first, exactly as before. If it finds no
--      lead, the phone rule: the ONE open lead (same open statuses, not do_not_contact) whose phone10 = the reception patient's phone10
--      and that has no other patient file → linked automatically (attribution note «ربط تلقائي — نفس رقم التليفون», snapshot
--      by=phone) and the lead gets that patient file when it had none, so later bookings link by file. Two or more open leads with
--      that phone → nothing automatic: the staff member sees the suggestion (3).
--   2) the visit is already completed (a past booking linked later) → the lead becomes service_done, like visit_close does.
--   3) public.lead_phone_booking_suggestion(lead) / public.lead_phone_booking_suggestions(leads[]) — read: for a lead with no linked
--      booking, the newest live reception booking (not cancelled) of a patient with the same phone10 that is not linked to a lead
--      and not dismissed for this lead; masked patient name + file number. Same visibility as the leads list.
--   4) public.lead_link_booking_by_phone(lead, appointment) — «نعم، اربط الحجز بهذا العميل»: re-checks visibility, the phone, that
--      the booking has no lead yet; links it (note «ربط بتأكيد الموظف — نفس رقم التليفون», confirmed_by), sets the lead's patient
--      file when empty, status as 1)/2), attempt row. public.lead_dismiss_booking_suggestion(lead, appointment) — «ليس هو»:
--      public.lead_booking_dismissals (who / when); the suggestion never shows again for that pair.
--   5) one-time backfill (owner «نربطهم مرة واحدة»): live bookings of the last 30 days (not cancelled) with no lead, where exactly
--      ONE open lead has the same phone10 and was created at most 30 days before the booking (and not after it) → linked with
--      note «ربط بأثر رجعي — نفس رقم التليفون». Closed leads untouched; ambiguous ones stay suggestions. The count is raised as a NOTICE.
-- The manual «تم الحجز» no longer needs a typed booking number: edge function leads-update-status (same PR) drops that check.
-- Rollback: supabase/rollbacks/20261201090000_lead_phone_link.rollback.sql (keeps the links already made — they are history).
begin;

do $$ begin
  if to_regprocedure('clinic_reception.auto_link_lead_booking()') is null or to_regprocedure('public.lead_latest_booking(uuid)') is null then
    raise exception 'طبّق ربط الليدز بالحجز (20261129170000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.phone10(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.phone10(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when length(regexp_replace(coalesce(p, ''), '\D', '', 'g')) >= 10 then right(regexp_replace(p, '\D', '', 'g'), 10) end
$$;

create table public.lead_booking_dismissals(
  lead_id uuid not null references public.leads(id) on delete cascade,
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  dismissed_by uuid references public.admins(id),
  dismissed_at timestamptz not null default now(),
  primary key (lead_id, appointment_id));
alter table public.lead_booking_dismissals enable row level security;
revoke all on public.lead_booking_dismissals from public, anon, authenticated;

-- the lead may be seen by the caller (same rule as lead_latest_booking, NULL-safe)
create function clinic_reception.lead_visible(l public.leads) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and public.can_access_leads() and (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
         or (public.has_role('customer_service') and coalesce(l.assigned_to = public.my_admin_id(), false)) or public.has_leads_archive_grant())
$$;
revoke all on function clinic_reception.lead_visible(public.leads) from public, anon, authenticated;

-- link one booking to one lead (shared by the trigger, the confirm RPC and the backfill). Returns true when linked.
create function clinic_reception.link_lead_appointment(p_lead uuid, p_appointment uuid, p_note text, p_by text, p_actor uuid)
returns boolean language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; l public.leads%rowtype; att clinic_reception.attributions%rowtype; arch uuid; doc text; done boolean;
begin
  select * into a from clinic_reception.appointments where id = p_appointment;
  select * into l from public.leads where id = p_lead for update;
  if a.id is null or l.id is null or a.status = 'cancelled' then return false; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = a.workspace_id and mode = 'live') then return false; end if;
  select * into att from clinic_reception.attributions where appointment_id = a.id;
  if att.appointment_id is not null and (att.lead_id is not null or att.source <> 'unknown') then return false; end if;
  select patient_id into arch from clinic_reception.patients where id = a.patient_id;
  if att.appointment_id is null then
    insert into clinic_reception.attributions(appointment_id, workspace_id, lead_id, source, evidence, campaign_id, adset_id, ad_id, creative_id,
        utm_source, utm_medium, utm_campaign, notes, created_by, snapshot)
      values (a.id, a.workspace_id, l.id, l.source, 'unknown', l.meta_campaign_id, l.meta_adset_id, l.meta_ad_id, l.meta_creative_id,
        l.utm_source, l.utm_medium, l.utm_campaign, p_note, coalesce(p_actor, a.created_by),
        jsonb_build_object('auto', p_by <> 'phone_confirmed', 'by', p_by, 'source', l.source) || case when p_by = 'phone_confirmed' then jsonb_build_object('confirmed_by', p_actor) else '{}'::jsonb end)
      on conflict (appointment_id) do nothing;
  else
    update clinic_reception.attributions set lead_id = l.id, source = l.source, notes = p_note,
           snapshot = snapshot || jsonb_build_object('auto', p_by <> 'phone_confirmed', 'by', p_by, 'source', l.source)
             || case when p_by = 'phone_confirmed' then jsonb_build_object('confirmed_by', p_actor) else '{}'::jsonb end
     where appointment_id = a.id and lead_id is null and source = 'unknown';
  end if;
  if not exists (select 1 from clinic_reception.attributions where appointment_id = a.id and lead_id = l.id) then return false; end if;
  update clinic_reception.appointments set source = l.source where id = a.id and source = 'unknown';
  if l.patient_id is null and arch is not null then update public.leads set patient_id = arch where id = l.id and patient_id is null; end if;
  -- sync_lead_booking only upgrades new / in_progress / booked; the other open statuses are a booking too
  update public.leads set current_status = 'booked_on_system'
   where id = l.id and current_status in ('interested_undecided', 'no_response', 'missing_data');
  done := a.status = 'completed' or exists (select 1 from clinic_reception.visits v where v.appointment_id = a.id and v.status = 'completed');
  if done then
    update public.leads set current_status = 'service_done' where id = l.id and current_status in ('booked', 'booked_on_system');
  end if;
  select name into doc from clinic_reception.providers where id = a.provider_id;
  insert into public.lead_attempts(lead_id, employee_id, result, notes)
    values (l.id, coalesce(p_actor, a.created_by), 'other', p_note || ': ' || coalesce(doc, '') || ' — ' || to_char(a.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'));
  return true;
end $$;
revoke all on function clinic_reception.link_lead_appointment(uuid, uuid, text, text, uuid) from public, anon, authenticated;

-- 1) the trigger function: file rule (unchanged), then the phone rule
create or replace function clinic_reception.auto_link_lead_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; arch uuid; ph text; l public.leads%rowtype; att clinic_reception.attributions%rowtype;
        note text; doc text; n int; cand uuid;
begin
  select * into a from clinic_reception.appointments where id = new.id;
  if not found or a.status <> 'booked' then return null; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = a.workspace_id and mode = 'live') then return null; end if;
  select * into att from clinic_reception.attributions where appointment_id = a.id;
  if found and (att.lead_id is not null or att.source <> 'unknown') then return null; end if;
  select patient_id, clinic_reception.phone10(phone) into arch, ph from clinic_reception.patients where id = a.patient_id;
  -- a) same patient file (20261129170000, unchanged)
  if arch is not null then
    select * into l from public.leads x
     where x.patient_id = arch
       and x.current_status in ('new', 'in_progress', 'booked', 'booked_on_system', 'interested_undecided', 'no_response', 'missing_data')
       and not coalesce(x.do_not_contact, false)
       and not exists (select 1 from public.patient360_contacts c where c.lead_id = x.id and c.do_not_contact)
     order by x.created_at desc limit 1;
  end if;
  if l.id is not null then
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
    update public.leads set current_status = 'booked_on_system'
     where id = l.id and current_status in ('interested_undecided', 'no_response', 'missing_data');
    select name into doc from clinic_reception.providers where id = a.provider_id;
    note := 'حجز تلقائي من الاستقبال: ' || coalesce(doc, '') || ' — ' || to_char(a.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI');
    if not exists (select 1 from public.lead_attempts where lead_id = l.id and notes = note) then
      insert into public.lead_attempts(lead_id, employee_id, result, notes) values (l.id, a.created_by, 'other', note);
    end if;
    return null;
  end if;
  -- b) same phone: only when exactly ONE open lead has it (and no other patient file)
  if ph is null then return null; end if;
  select count(*), min(x.id::text)::uuid into n, cand from public.leads x
   where clinic_reception.phone10(coalesce(x.phone_normalized, x.phone_raw)) = ph
     and x.current_status in ('new', 'in_progress', 'booked', 'booked_on_system', 'interested_undecided', 'no_response', 'missing_data')
     and not coalesce(x.do_not_contact, false)
     and not exists (select 1 from public.patient360_contacts c where c.lead_id = x.id and c.do_not_contact)
     and (x.patient_id is null or x.patient_id = arch)
     and not exists (select 1 from public.lead_booking_dismissals d where d.lead_id = x.id and d.appointment_id = a.id);
  if n = 1 then
    perform clinic_reception.link_lead_appointment(cand, a.id, 'ربط تلقائي — نفس رقم التليفون', 'phone', a.created_by);
  end if;
  return null;
end $$;
revoke all on function clinic_reception.auto_link_lead_booking() from public, anon, authenticated;

-- 3) suggestions (read)
create function clinic_reception.phone_suggestion(p_lead uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select (select jsonb_build_object('appointment_id', a.id, 'number', upper(left(a.id::text, 8)), 'service', s.name, 'doctor', pr.name,
            'day', to_char(a.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'time', to_char(a.starts_at at time zone 'Africa/Cairo', 'HH24:MI'),
            'status', a.status, 'status_label', case a.status when 'booked' then 'محجوز' when 'arrived' then 'حضر' when 'completed' then 'تم التنفيذ'
                                                              when 'no_show' then 'لم يحضر' else a.status end,
            'patient_masked', (select string_agg(left(w, 1) || '***', ' ') from unnest(string_to_array(btrim(p.name), ' ')) w where w <> ''),
            'file_no', p.file_no)
      from clinic_reception.appointments a
      join clinic_reception.workspaces ws on ws.id = a.workspace_id and ws.mode = 'live'
      join clinic_reception.patients p on p.id = a.patient_id
      left join clinic_reception.services s on s.id = a.service_id
      left join clinic_reception.providers pr on pr.id = a.provider_id
     where a.status <> 'cancelled'
       and clinic_reception.phone10(p.phone) = clinic_reception.phone10(coalesce(l.phone_normalized, l.phone_raw))
       and not exists (select 1 from clinic_reception.attributions t where t.appointment_id = a.id and t.lead_id is not null)
       and not exists (select 1 from public.lead_booking_dismissals d where d.lead_id = l.id and d.appointment_id = a.id)
       and a.created_at >= l.created_at - interval '1 day'
     order by a.created_at desc limit 1)
    from public.leads l
   where l.id = p_lead and clinic_reception.phone10(coalesce(l.phone_normalized, l.phone_raw)) is not null
     and not exists (select 1 from clinic_reception.attributions t where t.lead_id = l.id)
$$;
revoke all on function clinic_reception.phone_suggestion(uuid) from public, anon, authenticated;

create function public.lead_phone_booking_suggestion(p_lead uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare l public.leads%rowtype;
begin
  select * into l from public.leads where id = p_lead;
  if not found or not clinic_reception.lead_visible(l) then raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501'; end if;
  return coalesce(clinic_reception.phone_suggestion(p_lead), jsonb_build_object('found', false)) || jsonb_build_object('found', clinic_reception.phone_suggestion(p_lead) is not null);
end $$;
revoke all on function public.lead_phone_booking_suggestion(uuid) from public, anon;
grant execute on function public.lead_phone_booking_suggestion(uuid) to authenticated;

create function public.lead_phone_booking_suggestions(p_leads uuid[]) returns uuid[]
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية' using errcode = '42501'; end if;
  if coalesce(array_length(p_leads, 1), 0) > 200 then raise exception 'عدد كبير'; end if;
  return coalesce((select array_agg(l.id) from public.leads l
    where l.id = any(p_leads) and clinic_reception.lead_visible(l) and clinic_reception.phone_suggestion(l.id) is not null), '{}');
end $$;
revoke all on function public.lead_phone_booking_suggestions(uuid[]) from public, anon;
grant execute on function public.lead_phone_booking_suggestions(uuid[]) to authenticated;

-- 4) confirm / dismiss
create function public.lead_link_booking_by_phone(p_lead uuid, p_appointment uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype; ph text;
begin
  select * into l from public.leads where id = p_lead for update;
  if not found or not clinic_reception.lead_visible(l) then raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501'; end if;
  if l.current_status in ('rejected', 'invalid_number') then raise exception 'الليد مقفول؛ افتحه الأول لو العميل رجع'; end if;
  select clinic_reception.phone10(p.phone) into ph from clinic_reception.appointments a join clinic_reception.patients p on p.id = a.patient_id where a.id = p_appointment;
  if ph is null or ph is distinct from clinic_reception.phone10(coalesce(l.phone_normalized, l.phone_raw)) then
    raise exception 'رقم تليفون الحجز مختلف عن رقم العميل';
  end if;
  if not clinic_reception.link_lead_appointment(p_lead, p_appointment, 'ربط بتأكيد الموظف — نفس رقم التليفون', 'phone_confirmed', me) then
    raise exception 'الحجز ده اتربط بعميل تاني أو اتلغى';
  end if;
  return public.lead_latest_booking(p_lead);
end $$;
revoke all on function public.lead_link_booking_by_phone(uuid, uuid) from public, anon;
grant execute on function public.lead_link_booking_by_phone(uuid, uuid) to authenticated;

create function public.lead_dismiss_booking_suggestion(p_lead uuid, p_appointment uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l public.leads%rowtype;
begin
  select * into l from public.leads where id = p_lead;
  if not found or not clinic_reception.lead_visible(l) then raise exception 'الليد ده مش متاح لحسابك' using errcode = '42501'; end if;
  if not exists (select 1 from clinic_reception.appointments where id = p_appointment) then raise exception 'الحجز غير موجود'; end if;
  insert into public.lead_booking_dismissals(lead_id, appointment_id, dismissed_by) values (p_lead, p_appointment, me) on conflict do nothing;
  return jsonb_build_object('dismissed', true);
end $$;
revoke all on function public.lead_dismiss_booking_suggestion(uuid, uuid) from public, anon;
grant execute on function public.lead_dismiss_booking_suggestion(uuid, uuid) to authenticated;

-- 6) «آخر حجز» also says HOW the booking was linked: link_by (patient_file / phone / phone_confirmed / phone_backfill) and who
--    confirmed it. Same body as 20261129200000 otherwise; the rollback restores that body.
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
         coalesce((t.snapshot->>'auto')::boolean, false) auto, (t.lead_id = l.id) via_lead, t.snapshot->>'by' link_by,
         (select coalesce(ad.name, ad.email) from public.admins ad where ad.id::text = t.snapshot->>'confirmed_by') confirmed_name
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
    'auto', coalesce(r.auto, false), 'linked', coalesce(r.via_lead, false),
    'link_by', case when r.via_lead then r.link_by end, 'confirmed_by', case when r.via_lead then r.confirmed_name end);
end $$;
revoke all on function public.lead_latest_booking(uuid) from public, anon;
grant execute on function public.lead_latest_booking(uuid) to authenticated;

-- 5) one-time backfill of the last 30 days
do $$
declare r record; n int := 0;
begin
  for r in
    select a.id appointment_id, (array_agg(x.id))[1] lead_id
      from clinic_reception.appointments a
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
      join clinic_reception.patients p on p.id = a.patient_id
      join public.leads x on clinic_reception.phone10(coalesce(x.phone_normalized, x.phone_raw)) = clinic_reception.phone10(p.phone)
                         and x.current_status in ('new', 'in_progress', 'booked', 'booked_on_system', 'interested_undecided', 'no_response', 'missing_data')
                         and not coalesce(x.do_not_contact, false)
                         and (x.patient_id is null or x.patient_id = p.patient_id)
                         and x.created_at <= a.created_at and x.created_at >= a.created_at - interval '30 days'
     where a.status <> 'cancelled' and a.created_at >= now() - interval '30 days' and clinic_reception.phone10(p.phone) is not null
       and not exists (select 1 from clinic_reception.attributions t where t.appointment_id = a.id and (t.lead_id is not null or t.source <> 'unknown'))
       and not exists (select 1 from public.patient360_contacts c where c.lead_id = x.id and c.do_not_contact)
     group by a.id
    having count(distinct x.id) = 1
     order by min(a.created_at)
  loop
    if clinic_reception.link_lead_appointment(r.lead_id, r.appointment_id, 'ربط بأثر رجعي — نفس رقم التليفون', 'phone_backfill', null) then n := n + 1; end if;
  end loop;
  raise notice 'lead phone backfill: % bookings linked', n;
end $$;

commit;
