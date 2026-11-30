-- Live rollback test for 20261201090000_lead_phone_link.sql («ربط الحجز بالليد بنفس رقم التليفون», owner 2026-11-30, rule 9).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept (no lead, patient, booking,
-- attribution, dismissal, and the one-time backfill is rolled back too; its count is printed as the first step for the owner).
-- With the REAL roles (public RPCs only), on rolled-back test patients and leads (letters-only names, random 010 numbers):
--   A) one open lead WITHOUT a patient file, phone = the patient's → Mazen books (book RPC, no lead_id) → linked automatically by
--      phone, lead booked_on_system + gets the patient file, link_by = phone;
--   B) two open leads with the same phone → Mazen books → NOT linked; the suggestion shows to Mazen for both and to the
--      customer_service owner of B1; B1's owner confirms («نعم، اربط…») → linked, link_by = phone_confirmed with the confirmer;
--      B2's suggestion is gone;
--   C) «ليس هو»: Mazen dismisses a suggestion → it does not show again;
--   D) the customer_service account cannot see the suggestion of a lead that is not assigned to it (grant switched off in-txn when
--      it has the leads-archive grant, triggers skipped for that one row, then restored and checked);
--   E) the rollback body restores the file-only trigger.
-- Output: one table (step, ok, detail); a step that did not run = false. No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.phone10(text)') is not null then
    raise exception '20261201090000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;
-- the backfill count (before the body runs: what it WILL link)
create temp table _bf as
  select count(*) n from (
    select a.id from clinic_reception.appointments a
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
      join clinic_reception.patients p on p.id = a.patient_id
      join public.leads x on right(regexp_replace(coalesce(x.phone_normalized, x.phone_raw, ''), '\D', '', 'g'), 10) = right(regexp_replace(p.phone, '\D', '', 'g'), 10)
                         and length(regexp_replace(p.phone, '\D', '', 'g')) >= 10
                         and x.current_status in ('new', 'in_progress', 'booked', 'booked_on_system', 'interested_undecided', 'no_response', 'missing_data')
                         and not coalesce(x.do_not_contact, false) and (x.patient_id is null or x.patient_id = p.patient_id)
                         and x.created_at <= a.created_at and x.created_at >= a.created_at - interval '30 days'
     where a.status <> 'cancelled' and a.created_at >= now() - interval '30 days'
       and not exists (select 1 from clinic_reception.attributions t where t.appointment_id = a.id and (t.lead_id is not null or t.source <> 'unknown'))
       and not exists (select 1 from public.patient360_contacts c where c.lead_id = x.id and c.do_not_contact)
     group by a.id having count(distinct x.id) = 1) q;

-- ===== migration body (20261201090000_lead_phone_link.sql) =====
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

create function clinic_reception.lead_visible(l public.leads) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and public.can_access_leads() and (public.is_super() or public.has_role('general_manager') or public.has_role('reception')
         or (public.has_role('customer_service') and coalesce(l.assigned_to = public.my_admin_id(), false)) or public.has_leads_archive_grant())
$$;
revoke all on function clinic_reception.lead_visible(public.leads) from public, anon, authenticated;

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

-- ===== end of migration body =====
insert into _r(step, ok, detail) select 'backfill: bookings it links on apply (rolled back here)', true, n::text from _bf;
insert into _r(step, ok, detail) select 'backfill: links made = the count above', (select count(*) from clinic_reception.attributions where notes = 'ربط بأثر رجعي — نفس رقم التليفون') = n, (select count(*) from clinic_reception.attributions where notes = 'ربط بأثر رجعي — نفس رقم التليفون')::text from _bf;

do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; pr uuid; svc uuid; cs record; cs2 record;
  slots timestamptz[]; slot timestamptz; r jsonb; x jsonb; err text; last text; st text; had boolean;
  phA text := '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); phB text := '011' || lpad((floor(random() * 1e8))::bigint::text, 8, '0');
  phC text := '012' || lpad((floor(random() * 1e8))::bigint::text, 8, '0');
  pA uuid; pB uuid; pC uuid; rA uuid; rB uuid; rC uuid; lA uuid; lB1 uuid; lB2 uuid; lC uuid; apA uuid; apB uuid; apC uuid;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = mazen;
  insert into _r(step, ok, detail) values ('live workspace + Mazen (reception)', w is not null and me is not null and exists (select 1 from public.admins where id = me and role = 'reception'), null);
  -- the owning customer_service account: customer_service as the main role OR in admin_extra_roles (has_role checks both), and no
  -- manager / reception role in either; prefer one without the archive grant so the check is the assigned_to rule itself.
  -- Fallback (none found): a reception account other than Mazen (reception reads every lead), reported in the detail.
  select a.id, a.user_id, coalesce(a.has_leads_archive_access, false) grant_, 'customer_service' kind into cs from public.admins a
   where a.active and a.user_id is not null
     and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service'))
     and a.role not in ('super_admin', 'general_manager', 'reception')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'reception'))
   order by coalesce(a.has_leads_archive_access, false), a.name limit 1;
  if cs.id is null then
    select a.id, a.user_id, coalesce(a.has_leads_archive_access, false) grant_, 'reception (no customer_service account)' kind into cs from public.admins a
     where a.active and a.user_id is not null and a.id <> me
       and (a.role = 'reception' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'reception'))
       and a.role not in ('super_admin', 'general_manager')
     order by a.name limit 1;
  end if;
  -- the refused account: another customer_service without the grant if one exists, else a role without leads (page_manager …)
  select a.id, a.user_id, a.role into cs2 from public.admins a
   where a.active and a.user_id is not null and a.id is distinct from cs.id and a.id <> me and coalesce(a.has_leads_archive_access, false) = false
     and a.role in ('customer_service', 'page_manager', 'designer', 'approver', 'nursing')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'reception'))
     and (a.role = 'customer_service' or not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service'))
   order by (a.role = 'customer_service') desc, (a.role = 'page_manager') desc, a.name limit 1;
  insert into _r(step, ok, detail) values ('customer_service account (lead owner)', cs.id is not null, cs.kind || case when cs.grant_ then ' — has the leads-archive grant' else '' end);
  insert into _r(step, ok, detail) values ('refused account found', cs2.id is not null, cs2.role);
  -- a real active doctor + a service he serves + free slots in the next 14 days
  select p.id into pr from clinic_reception.providers p
   where p.workspace_id = w and p.active
     and exists (select 1 from clinic_reception.availability av where av.provider_id = p.id and av.ends_at > now() + interval '2 hours' and av.starts_at < now() + interval '14 days')
     and exists (select 1 from clinic_reception.services s where s.workspace_id = w and s.active and s.price > 0 and clinic_reception.serves_service(p.id, s.department, s.code))
   order by p.name limit 1;
  select s.id into svc from clinic_reception.services s where s.workspace_id = w and s.active and s.price > 0 and clinic_reception.serves_service(pr, s.department, s.code)
   order by s.price limit 1;
  select array_agg(gs order by gs) into slots from (select gs from clinic_reception.availability av,
      generate_series(greatest(av.starts_at, now() + interval '1 hour'), av.ends_at - interval '30 minutes', interval '15 minutes') gs
     where av.provider_id = pr and av.ends_at > now() and av.starts_at < now() + interval '14 days' order by gs limit 120) q;
  insert into _r(step, ok, detail) values ('doctor + service + free slots', pr is not null and svc is not null and coalesce(array_length(slots, 1), 0) > 2, coalesce(array_length(slots, 1), 0)::text || ' slots');
  if pr is null or svc is null or cs.id is null then return; end if;
  -- rolled-back test patients (archive file + reception file) and leads WITHOUT a patient file
  insert into public.patients(full_name, phone, age, created_by) values ('تجربة ربط تليفون أول', phA, 30, me) returning id into pA;
  insert into public.patients(full_name, phone, age, created_by) values ('تجربة ربط تليفون تاني', phB, 31, me) returning id into pB;
  insert into public.patients(full_name, phone, age, created_by) values ('تجربة ربط تليفون تالت', phC, 32, me) returning id into pC;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'PH-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = pA returning id into rA;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'PH-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = pB returning id into rB;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'PH-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = pC returning id into rC;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to) values ('تجربة', phA, '+2' || phA, 'whatsapp', 'new', cs.id) returning id into lA;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to) values ('تجربة', phB, '+2' || phB, 'whatsapp', 'new', cs.id) returning id into lB1;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to) values ('تجربة', phB, phB, 'messenger', 'no_response', null) returning id into lB2;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to) values ('تجربة', phC, phC, 'whatsapp', 'new', null) returning id into lC;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to) values ('تجربة', phC, phC, 'whatsapp', 'in_progress', null);

  -- Mazen books A, B and C from the reception screen (no lead_id)
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  foreach slot in array coalesce(slots, '{}') loop
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rA, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash'), gen_random_uuid()); apA := (r->>'id')::uuid; exit;
    exception when others then last := sqlerrm; end;
  end loop;
  foreach slot in array coalesce(slots, '{}') loop
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rB, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash'), gen_random_uuid()); apB := (r->>'id')::uuid; exit;
    exception when others then last := sqlerrm; end;
  end loop;
  foreach slot in array coalesce(slots, '{}') loop
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rC, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash'), gen_random_uuid()); apC := (r->>'id')::uuid; exit;
    exception when others then last := sqlerrm; end;
  end loop;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('Mazen books 3 test patients (book RPC)', apA is not null and apB is not null and apC is not null, case when apA is null or apB is null or apC is null then last end);
  if apA is null or apB is null or apC is null then return; end if;
  set constraints clinic_reception.reception_auto_link_lead immediate;   -- what the commit does

  -- A) automatic by phone
  select current_status into st from public.leads where id = lA;
  insert into _r(step, ok, detail) values ('A: one open lead, same phone → linked automatically',
    st = 'booked_on_system' and exists (select 1 from clinic_reception.attributions where appointment_id = apA and lead_id = lA and snapshot->>'by' = 'phone')
    and (select patient_id from public.leads where id = lA) = pA, st);
  -- B) two leads → no auto, suggestions
  insert into _r(step, ok, detail) values ('B: two leads, same phone → NOT linked automatically',
    not exists (select 1 from clinic_reception.attributions where appointment_id = apB and lead_id is not null), null);
  begin execute 'set local role authenticated';
    x := public.lead_phone_booking_suggestion(lB2); r := to_jsonb(public.lead_phone_booking_suggestions(array[lA, lB1, lB2])); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('B: Mazen sees the suggestion (B2) and the list marks B1 + B2 only', err is null and x->>'appointment_id' = apB::text
      and r @> to_jsonb(array[lB1, lB2]) and not r @> to_jsonb(array[lA]) and x->>'patient_masked' is not null and x->>'patient_masked' not like '%تجربة ربط%',
    coalesce(err, (x - 'appointment_id' - 'file_no')::text));
  -- the customer_service owner of B1 confirms
  perform set_config('request.jwt.claims', json_build_object('sub', cs.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cs.user_id::text, true);
  begin execute 'set local role authenticated';
    x := public.lead_phone_booking_suggestion(lB1);
    r := public.lead_link_booking_by_phone(lB1, apB); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('B: customer_service owner confirms «نعم، اربط…»', err is null and r->>'appointment_id' = apB::text and r->>'link_by' = 'phone_confirmed'
      and r->>'confirmed_by' is not null and (select patient_id from public.leads where id = lB1) = pB
      and (select current_status from public.leads where id = lB1) = 'booked_on_system', coalesce(err, (r - 'appointment_id' - 'workspace_id' - 'service' - 'doctor')::text));
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  begin execute 'set local role authenticated'; x := public.lead_phone_booking_suggestion(lB2); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('B: B2 suggestion gone after the link', err is null and (x->>'found')::boolean = false, coalesce(err, x::text));
  -- C) «ليس هو»
  begin execute 'set local role authenticated';
    x := public.lead_phone_booking_suggestion(lC); r := public.lead_dismiss_booking_suggestion(lC, apC); st := public.lead_phone_booking_suggestion(lC)->>'found';
    execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('C: Mazen «ليس هو» → saved, not shown again', err is null and x->>'appointment_id' = apC::text and (r->>'dismissed')::boolean and st = 'false'
      and exists (select 1 from public.lead_booking_dismissals where lead_id = lC and appointment_id = apC and dismissed_by = me), coalesce(err, st));
  -- D) customer_service on a lead not assigned to it (grant off in this transaction only)
  if cs.grant_ then
    begin set local session_replication_role = replica; update public.admins set has_leads_archive_access = false where id = cs.id; set local session_replication_role = origin;
    exception when others then null; end;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', cs.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cs.user_id::text, true);
  begin execute 'set local role authenticated'; x := public.lead_phone_booking_suggestion(lB2); execute 'reset role'; err := 'not refused';
  exception when insufficient_privilege then execute 'reset role'; err := null; when others then execute 'reset role'; err := sqlerrm; end;
  if err is null then
    begin execute 'set local role authenticated'; r := public.lead_link_booking_by_phone(lB2, apC); execute 'reset role'; err := 'link not refused';
    exception when insufficient_privilege then execute 'reset role'; err := null; when others then execute 'reset role'; err := sqlerrm; end;
  end if;
  insert into _r(step, ok, detail) values ('D: customer_service refused on a lead not assigned to it (suggestion + link)', err is null, coalesce(err, 'refused'));
  if cs.grant_ then
    begin set local session_replication_role = replica; update public.admins set has_leads_archive_access = true where id = cs.id; set local session_replication_role = origin;
    exception when others then null; end;
    select coalesce(has_leads_archive_access, false) into had from public.admins where id = cs.id;
    insert into _r(step, ok, detail) values ('grant and triggers back as they were', had and current_setting('session_replication_role') = 'origin', 'grant=' || had);
  end if;
end $t$;

-- E) rollback body works on top of it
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

insert into _r(step, ok, detail) values ('E: rollback body restores the file-only trigger', to_regprocedure('clinic_reception.phone10(text)') is null
  and to_regprocedure('public.lead_link_booking_by_phone(uuid,uuid)') is null and to_regclass('public.lead_booking_dismissals') is null
  and to_regprocedure('clinic_reception.auto_link_lead_booking()') is not null
  and position('phone' in pg_get_functiondef('clinic_reception.auto_link_lead_booking()'::regprocedure)) = 0, null);

insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['backfill: bookings it links on apply (rolled back here)', 'backfill: links made = the count above',
    'live workspace + Mazen (reception)', 'customer_service account (lead owner)', 'doctor + service + free slots', 'Mazen books 3 test patients (book RPC)',
    'A: one open lead, same phone → linked automatically', 'B: two leads, same phone → NOT linked automatically',
    'B: Mazen sees the suggestion (B2) and the list marks B1 + B2 only', 'B: customer_service owner confirms «نعم، اربط…»',
    'B: B2 suggestion gone after the link', 'C: Mazen «ليس هو» → saved, not shown again',
    'D: customer_service refused on a lead not assigned to it (suggestion + link)', 'E: rollback body restores the file-only trigger']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
