-- Live rollback test for 20261129170000_lead_auto_booking_link.sql («ربط الليدز بالحجز», owner 2026-11-29, rule 9).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — no booking, lead, attempt or attribution kept.
-- Applies the migration inside the txn (body below = the migration without begin/commit/comments), then on the LIVE workspace:
--   rolled-back test patients (archive file) + their leads (one 'new' assigned to a real customer_service account, one 'rejected');
--   Mazen (reception, sub f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) books both with the real clinic_reception_command('book') from his
--   own screen (no lead_id) → SET CONSTRAINTS … IMMEDIATE fires the deferred trigger like a commit would →
--   open lead = booked_on_system + lead_status_log by Mazen + attempt + auto attribution; rejected lead unchanged;
--   lead_latest_booking: the owning customer_service ok (number/service/doctor/day/time/status/auto), another CS (or a role without leads) refused,
--   Mazen (reception) ok; Mazen cancels ('cancel') → lead back to in_progress + attempt; the rollback body removes everything.
-- The impersonated users call the public RPCs only (like the browser). Output: one table (step, ok, detail); a step that did not run = false. No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.auto_link_lead_booking()') is not null then
    raise exception '20261129170000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;

-- ===== migration body (20261129170000_lead_auto_booking_link.sql) =====
--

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
-- ===== end of migration body =====

do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; pr uuid; svc uuid; p1 uuid; p2 uuid; rp1 uuid; rp2 uuid;
  cs record; cs2 record; l1 uuid; l2 uuid; slots timestamptz[]; slot timestamptz; r jsonb; ap1 uuid; ap2 uuid; last text; booked boolean;
  st text; n int; x jsonb; err text;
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
  -- rolled-back test patients with archive files + leads (as postgres)
  insert into public.patients(full_name, phone, age, created_by) values ('مريض اختبار تراجع ليد ١', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, me) returning id into p1;
  insert into public.patients(full_name, phone, age, created_by) values ('مريض اختبار تراجع ليد ٢', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 31, me) returning id into p2;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'LAB-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = p1 returning id into rp1;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'LAB-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = p2 returning id into rp2;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to, patient_id)
    select full_name, phone, phone, 'whatsapp', 'new', cs.id, id from public.patients where id = p1 returning id into l1;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to, patient_id)
    select full_name, phone, phone, 'whatsapp', 'rejected', cs.id, id from public.patients where id = p2 returning id into l2;

  -- 1) Mazen books both from the reception screen (no lead_id)
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  booked := false;
  foreach slot in array coalesce(slots, '{}') loop
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rp1, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash'), gen_random_uuid()); booked := true; exit;
    exception when others then last := sqlerrm; end;
  end loop;
  ap1 := (r->>'id')::uuid; r := null;
  foreach slot in array coalesce(slots, '{}') loop
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rp2, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash'), gen_random_uuid()); exit;
    exception when others then last := sqlerrm; end;
  end loop;
  ap2 := (r->>'id')::uuid;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('Mazen books both patients (book RPC)', ap1 is not null and ap2 is not null, case when ap1 is null or ap2 is null then last end);
  if ap1 is null then return; end if;
  set constraints clinic_reception.reception_auto_link_lead immediate;   -- what the commit does

  select current_status into st from public.leads where id = l1;
  insert into _r(step, ok, detail) values ('open lead → booked_on_system automatically', st = 'booked_on_system', st);
  insert into _r(step, ok, detail) values ('lead booking_reference = the booking', exists (select 1 from public.leads where id = l1 and booking_reference = 'RX-' || ap1::text and booking_date is not null), null);
  insert into _r(step, ok, detail) values ('lead_status_log new → booked_on_system', exists (select 1 from public.lead_status_log where lead_id = l1 and new_status = 'booked_on_system'), null);
  insert into _r(step, ok, detail) values ('lead attempt «حجز تلقائي من الاستقبال» by Mazen', exists (select 1 from public.lead_attempts where lead_id = l1 and employee_id = me and notes like 'حجز تلقائي من الاستقبال:%'), null);
  insert into _r(step, ok, detail) values ('attribution auto + lead_id', exists (select 1 from clinic_reception.attributions where appointment_id = ap1 and lead_id = l1 and (snapshot->>'auto')::boolean), null);
  select current_status into st from public.leads where id = l2;
  insert into _r(step, ok, detail) values ('rejected lead NOT changed', st = 'rejected' and not exists (select 1 from clinic_reception.attributions where appointment_id = ap2 and lead_id is not null), st);

  -- 2) «آخر حجز» in the lead file
  perform set_config('request.jwt.claims', json_build_object('sub', cs.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cs.user_id::text, true);
  begin execute 'set local role authenticated'; x := public.lead_latest_booking(l1); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('lead_latest_booking as the owning customer_service', err is null and x->>'appointment_id' = ap1::text and (x->>'auto')::boolean
     and x->>'status' = 'booked' and x->>'number' = upper(left(ap1::text, 8)) and x->>'service' is not null and x->>'doctor' is not null and x->>'time' ~ '^[0-9]{2}:[0-9]{2}$',
     coalesce(err, (x - 'workspace_id' - 'appointment_id' - 'service' - 'doctor')::text));
  if cs2.id is null then
    insert into _r(step, ok, detail) values ('another account is refused', false, 'no account to test with');
  else
    perform set_config('request.jwt.claims', json_build_object('sub', cs2.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', cs2.user_id::text, true);
    begin execute 'set local role authenticated'; x := public.lead_latest_booking(l1); execute 'reset role'; err := 'not refused';
    exception when insufficient_privilege then execute 'reset role'; err := null; when others then execute 'reset role'; err := sqlerrm; end;
    insert into _r(step, ok, detail) values ('another account is refused', err is null, cs2.role || coalesce(' — ' || err, ''));
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  begin execute 'set local role authenticated'; x := public.lead_latest_booking(l1); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('lead_latest_booking as Mazen (reception)', err is null and x->>'appointment_id' = ap1::text, err);

  -- 3) Mazen cancels → back to «قيد المتابعة»
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(w, 'cancel', jsonb_build_object('id', ap1, 'appointment_id', ap1, 'reason', 'اختبار تراجع'), gen_random_uuid());
    execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select current_status into st from public.leads where id = l1;
  insert into _r(step, ok, detail) values ('Mazen cancels → lead in_progress + attempt', err is null and st = 'in_progress'
     and exists (select 1 from public.lead_attempts where lead_id = l1 and notes like 'الحجز اتلغى من الاستقبال:%'), coalesce(err, st));
end $t$;

-- every expected step that did not run is reported as false
insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['live workspace + Mazen (reception)', 'customer_service account (lead owner)', 'refused account found',
    'doctor + service + free slots', 'Mazen books both patients (book RPC)', 'open lead → booked_on_system automatically', 'lead booking_reference = the booking',
    'lead_status_log new → booked_on_system', 'lead attempt «حجز تلقائي من الاستقبال» by Mazen', 'attribution auto + lead_id', 'rejected lead NOT changed',
    'lead_latest_booking as the owning customer_service', 'another account is refused', 'lead_latest_booking as Mazen (reception)',
    'Mazen cancels → lead in_progress + attempt']) x
  where not exists (select 1 from _r where step = x);

-- rollback body works on top of it
drop trigger if exists reception_auto_link_lead on clinic_reception.appointments;
drop trigger if exists reception_lead_booking_follow on clinic_reception.appointments;
drop function if exists clinic_reception.auto_link_lead_booking();
drop function if exists clinic_reception.lead_booking_status_follow();
drop function if exists public.lead_latest_booking(uuid);
insert into _r(step, ok, detail) values ('rollback body removes it', to_regprocedure('clinic_reception.auto_link_lead_booking()') is null
  and to_regprocedure('public.lead_latest_booking(uuid)') is null and to_regprocedure('clinic_reception.sync_lead_booking()') is not null, null);
select step, ok, detail from _r order by n;
rollback;
