-- Live rollback test for 20261201100000_lead_link_from_lead_only.sql («الليد هو اللي بيتحوّل لحجز — مش العكس», owner 2026-11-30, rule 9).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept.
-- With the REAL roles (public RPCs only) on rolled-back test patients and leads (letters-only names, random 010 numbers):
--   A) Mazen (reception) books a patient whose file has an OPEN lead, from the reception screen (no lead_id) → NOT linked
--      (before this file the trigger linked it); the lead stays as it was;
--   B) a booking made FROM the lead (book with lead_id, as «احجز للمريض» does) → linked, lead booked_on_system;
--   C) Mazen records «لم يرد» twice on B (no_answer) → two lead attempts (no_answer); on A → nothing on any lead;
--   D) Mazen cancels B → lead back to in_progress (kept behaviour);
--   E) the rollback body re-attaches the old trigger.
-- Output: one table (step, ok, detail); a step that did not run = false. No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.lead_booking_no_answer()') is not null then
    raise exception '20261201100000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;

-- ===== migration body (20261201100000_lead_link_from_lead_only.sql) =====
do $$ begin
  if to_regprocedure('clinic_reception.auto_link_lead_booking()') is null or to_regprocedure('clinic_reception.lead_booking_status_follow()') is null then
    raise exception 'طبّق ربط الليدز بالحجز (20261129170000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.lead_booking_no_answer()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'appointments' and column_name = 'no_answer_count') then
    raise exception 'عمود no_answer_count غير موجود';
  end if;
end $$;

drop trigger if exists reception_auto_link_lead on clinic_reception.appointments;

create function clinic_reception.lead_booking_no_answer() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare lid uuid; doc text;
begin
  if new.no_answer_count is not distinct from old.no_answer_count or coalesce(new.no_answer_count, 0) <= coalesce(old.no_answer_count, 0) then return new; end if;
  if not exists (select 1 from clinic_reception.workspaces where id = new.workspace_id and mode = 'live') then return new; end if;
  select lead_id into lid from clinic_reception.attributions where appointment_id = new.id and lead_id is not null;
  if lid is null then return new; end if;
  select name into doc from clinic_reception.providers where id = new.provider_id;
  insert into public.lead_attempts(lead_id, employee_id, result, notes)
    values (lid, coalesce(public.my_admin_id(), new.last_no_answer_by, new.created_by), 'no_answer',
            'الاستقبال اتصل لتأكيد الحجز ولم يرد (المحاولة ' || new.no_answer_count || '): ' || coalesce(doc, '') || ' — '
            || to_char(new.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'));
  return new;
end $$;
revoke all on function clinic_reception.lead_booking_no_answer() from public, anon, authenticated;

create trigger reception_lead_booking_no_answer after update of no_answer_count on clinic_reception.appointments
  for each row execute function clinic_reception.lead_booking_no_answer();

-- ===== end of migration body =====
insert into _r(step, ok, detail) values ('reception-side auto-link trigger detached', not exists (select 1 from pg_trigger where tgname = 'reception_auto_link_lead'), null);

do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; pr uuid; svc uuid; cs record; cs2 record;
  slots timestamptz[]; slot timestamptz; r jsonb; err text; last text; st text; n int;
  pA uuid; pB uuid; rA uuid; rB uuid; lA uuid; lB uuid; apA uuid; apB uuid;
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
  if pr is null or svc is null then return; end if;
  insert into public.patients(full_name, phone, age, created_by) values ('تجربة من الليد أول', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, me) returning id into pA;
  insert into public.patients(full_name, phone, age, created_by) values ('تجربة من الليد تاني', '011' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 31, me) returning id into pB;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'LL-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = pA returning id into rA;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'LL-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = pB returning id into rB;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to, patient_id)
    select 'تجربة', phone, phone, 'whatsapp', 'in_progress', cs.id, id from public.patients where id = pA returning id into lA;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to, patient_id)
    select 'تجربة', phone, phone, 'whatsapp', 'in_progress', cs.id, id from public.patients where id = pB returning id into lB;

  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  foreach slot in array coalesce(slots, '{}') loop   -- A) from the reception screen
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rA, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash'), gen_random_uuid()); apA := (r->>'id')::uuid; exit;
    exception when others then last := sqlerrm; end;
  end loop;
  foreach slot in array coalesce(slots, '{}') loop   -- B) from the lead (lead_id, like «احجز للمريض»)
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rB, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash', 'lead_id', lB), gen_random_uuid()); apB := (r->>'id')::uuid; exit;
    exception when others then last := sqlerrm; end;
  end loop;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('Mazen books A (reception) and B (from the lead)', apA is not null and apB is not null, case when apA is null or apB is null then last end);
  if apA is null or apB is null then return; end if;
  set constraints all immediate;   -- what the commit does

  select current_status into st from public.leads where id = lA;
  insert into _r(step, ok, detail) values ('A: reception booking NOT linked to the open lead of the same file',
    not exists (select 1 from clinic_reception.attributions where appointment_id = apA and lead_id is not null) and st = 'in_progress', st);
  select current_status into st from public.leads where id = lB;
  insert into _r(step, ok, detail) values ('B: booking from the lead linked, lead booked_on_system',
    exists (select 1 from clinic_reception.attributions where appointment_id = apB and lead_id = lB) and st = 'booked_on_system', st);

  -- C) «لم يرد»
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(w, 'no_answer', jsonb_build_object('id', apB), gen_random_uuid());
    r := public.clinic_reception_command(w, 'no_answer', jsonb_build_object('id', apB), gen_random_uuid());
    r := public.clinic_reception_command(w, 'no_answer', jsonb_build_object('id', apA), gen_random_uuid());
    execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select count(*) into n from public.lead_attempts where lead_id = lB and result = 'no_answer' and notes like 'الاستقبال اتصل لتأكيد الحجز ولم يرد%';
  insert into _r(step, ok, detail) values ('C: «لم يرد» ×2 on B → 2 lead attempts; A → none', err is null and n = 2
      and not exists (select 1 from public.lead_attempts where lead_id = lA and notes like 'الاستقبال اتصل لتأكيد الحجز%'), coalesce(err, n::text));
  -- D) cancel B → in_progress
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(w, 'cancel', jsonb_build_object('id', apB, 'appointment_id', apB, 'reason', 'اختبار تراجع'), gen_random_uuid());
    execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select current_status into st from public.leads where id = lB;
  insert into _r(step, ok, detail) values ('D: Mazen cancels B → lead in_progress', err is null and st = 'in_progress', coalesce(err, st));
end $t$;

-- E) rollback body
drop trigger if exists reception_lead_booking_no_answer on clinic_reception.appointments;
drop function if exists clinic_reception.lead_booking_no_answer();
drop trigger if exists reception_auto_link_lead on clinic_reception.appointments;
create constraint trigger reception_auto_link_lead after insert on clinic_reception.appointments
  deferrable initially deferred for each row execute function clinic_reception.auto_link_lead_booking();
insert into _r(step, ok, detail) values ('E: rollback body re-attaches the old trigger', exists (select 1 from pg_trigger where tgname = 'reception_auto_link_lead')
  and to_regprocedure('clinic_reception.lead_booking_no_answer()') is null, null);

insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['reception-side auto-link trigger detached', 'live workspace + Mazen (reception)',
    'doctor + service + free slots', 'Mazen books A (reception) and B (from the lead)',
    'A: reception booking NOT linked to the open lead of the same file', 'B: booking from the lead linked, lead booked_on_system',
    'C: «لم يرد» ×2 on B → 2 lead attempts; A → none', 'D: Mazen cancels B → lead in_progress', 'E: rollback body re-attaches the old trigger']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
