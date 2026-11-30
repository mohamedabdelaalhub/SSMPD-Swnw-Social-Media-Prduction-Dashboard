-- Live rollback test for 20261201110000_lead_service_done_credit.sql («تمت الخدمة» على الليد تتنسب لموظف خدمة العملاء اللي حجز,
-- owner 2026-11-30, rule 9). Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept.
-- On rolled-back test patients and leads (letters-only names, random 010/011 numbers), with the REAL roles:
--   A) the customer service owner of lead A books FROM the lead (book with lead_id, as «احجز للمريض» does); if that account
--      cannot book, Mazen books from the lead (the detail says so — the credit then comes from assigned_to);
--   B) the patient arrives, a completed service, Mazen (reception) closes the visit (real visit_close; if the live visit_close
--      refuses for an unrelated reason, the exact lead statement of visit_close runs with Mazen as the caller — the detail says so)
--      → lead A service_done; lead_status_log.changed_by = the CS employee (not Mazen); ONE lead attempt by the CS employee
--      «تمت الخدمة في الاستقبال — الحجز: … · قفل الزيارة: <Mazen> …»;
--   C) Mazen sets lead C (no visit) to service_done by hand → changed_by stays Mazen, no attempt (only reception closings move);
--   D) a real general manager reads lead_revenue_summary('agent') → lead A's booking sits under the CS employee;
--   E) the rollback body removes the trigger + helper and restores agent = assigned_to.
-- Output: one table (step, ok, detail); a step that did not run = false. No patient names.
do $g$ begin
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is not null then
    raise exception '20261201110000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
grant select, insert on _r to authenticated; grant usage on sequence _r_n_seq to authenticated;

-- ===== migration body (20261201110000_lead_service_done_credit.sql, without begin / commit) =====

do $$ begin
  if to_regprocedure('public.lead_revenue_summary(date,date,text)') is null or to_regprocedure('clinic_reception.lead_revenue_rows(date,date)') is null
     or to_regprocedure('public.effective_admin_id()') is null or to_regclass('clinic_reception.attributions') is null
     or to_regclass('public.admin_extra_roles') is null or to_regclass('public.lead_status_log') is null then
    raise exception 'طبّق إيرادات العملاء المحتملين (20261129200000) أولًا';
  end if;
  if to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.lead_booking_agent(p_appointment uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  with b as (
    select a.created_by, l.booked_by, l.assigned_to
      from clinic_reception.appointments a
      join clinic_reception.attributions t on t.appointment_id = a.id and t.lead_id is not null
      join public.leads l on l.id = t.lead_id
     where a.id = p_appointment),
  cs as (
    select ad.id from public.admins ad where ad.role = 'customer_service'
    union select e.admin_id from public.admin_extra_roles e where e.role = 'customer_service')
  select case when b.created_by in (select id from cs) then b.created_by
              when b.booked_by in (select id from cs) then b.booked_by
              else b.assigned_to end
    from b
$$;
revoke all on function clinic_reception.lead_booking_agent(uuid) from public, anon, authenticated;

create function clinic_reception.lead_service_done_credit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare appt uuid; doc text; day timestamptz; agent uuid; actor uuid := public.effective_admin_id(); note text;
begin
  if new.current_status is distinct from 'service_done' or old.current_status is not distinct from 'service_done' then return new; end if;
  select a.id, p.name, a.starts_at into appt, doc, day
    from clinic_reception.attributions t
    join clinic_reception.appointments a on a.id = t.appointment_id
    join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    join clinic_reception.visits v on v.appointment_id = a.id and v.status = 'completed'
    left join clinic_reception.providers p on p.id = a.provider_id
   where t.lead_id = new.id
   order by v.closed_at desc nulls last, a.starts_at desc
   limit 1;
  if appt is null then return new; end if;
  agent := clinic_reception.lead_booking_agent(appt);
  if agent is null or agent is not distinct from actor then return new; end if;
  update public.lead_status_log s set changed_by = agent
   where s.id = (select x.id from public.lead_status_log x
                  where x.lead_id = new.id and x.new_status = 'service_done' and x.changed_at >= now()
                  order by x.changed_at desc limit 1);
  note := 'تمت الخدمة في الاستقبال — الحجز: ' || coalesce((select name from public.admins where id = agent), '—')
          || coalesce(' · قفل الزيارة: ' || (select name from public.admins where id = actor), '')
          || ' · ' || coalesce(doc, '') || ' — ' || to_char(day at time zone 'Africa/Cairo', 'YYYY-MM-DD');
  if not exists (select 1 from public.lead_attempts where lead_id = new.id and notes = note) then
    insert into public.lead_attempts(lead_id, employee_id, result, notes, status_at_attempt) values (new.id, agent, 'other', note, 'service_done');
  end if;
  return new;
end $$;
revoke all on function clinic_reception.lead_service_done_credit() from public, anon, authenticated;

create trigger lead_service_done_credit after update of current_status on public.leads
  for each row execute function clinic_reception.lead_service_done_credit();

create or replace function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g text := coalesce(nullif(p_group, ''), 'agent'); v jsonb;
begin
  if public.my_admin_id() is null or not (public.is_super() or public.has_role('general_manager')) then
    raise exception 'إيرادات العملاء المحتملين متاحة للمدير العام ومدير النظام فقط' using errcode = '42501';
  end if;
  if g not in ('agent', 'department', 'source', 'campaign') then raise exception 'اختر التوزيع: الموظف أو القسم أو مصدر التواصل أو الحملة الإعلانية'; end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ النهاية قبل تاريخ البداية'; end if;
  with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),
  bk as (  -- bookings made from leads in the period (not cancelled)
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id is not null
       and (p_from is null or (a.created_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (a.created_at at time zone 'Africa/Cairo')::date <= p_to)),
  x as (
    select 'money' kind, r.lead_id, r.appointment_id, r.source, r.campaign, r.collected, r.doctor, r.referral, r.platform from r
    union all
    select 'booking', bk.lead_id, bk.appointment_id, bk.source, bk.campaign, 0, 0, 0, 0 from bk),
  k as (
    select case g when 'agent' then coalesce(clinic_reception.lead_booking_agent(x.appointment_id)::text, l.assigned_to::text, '')
                  when 'department' then coalesce(nullif(btrim(l.requested_department), ''), '')
                  when 'source' then coalesce(nullif(x.source, ''), nullif(l.source, ''), '')
                  else coalesce(x.campaign, nullif(to_jsonb(l)->>'utm_campaign', ''), nullif(to_jsonb(l)->>'meta_campaign_id', ''), '') end key,
           x.*
      from x join public.leads l on l.id = x.lead_id),
  gr as (
    select key, count(distinct appointment_id) filter (where kind = 'booking') bookings,
           round(sum(collected), 2) collected, round(sum(doctor), 2) doctor, round(sum(referral), 2) referral, round(sum(platform), 2) platform
      from k group by key)
  select jsonb_build_object(
    'group', g,
    'totals', jsonb_build_object(
      'bookings', (select count(distinct appointment_id) from bk),
      'leads', (select count(distinct lead_id) from bk),
      'collected', coalesce((select round(sum(collected), 2) from r), 0),
      'doctor', coalesce((select round(sum(doctor), 2) from r), 0),
      'referral', coalesce((select round(sum(referral), 2) from r), 0),
      'platform', coalesce((select round(sum(platform), 2) from r), 0),
      'net', coalesce((select round(sum(collected - doctor - referral - platform), 2) from r), 0)),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('key', gr.key,
        'label', case when gr.key = '' then case g when 'agent' then 'الاستقبال — دون موظف مسؤول' when 'department' then 'دون قسم محدد'
                                                    when 'source' then 'مصدر غير معروف' else 'دون حملة إعلانية' end
                      when g = 'agent' then coalesce(ad.name, ad.email, '—') else gr.key end,
        'bookings', gr.bookings, 'collected', coalesce(gr.collected, 0), 'doctor', coalesce(gr.doctor, 0),
        'referral', coalesce(gr.referral, 0), 'platform', coalesce(gr.platform, 0),
        'net', coalesce(gr.collected - gr.doctor - gr.referral - gr.platform, 0))
        order by gr.collected desc nulls last, gr.bookings desc, gr.key)
      from gr left join public.admins ad on g = 'agent' and ad.id::text = gr.key), '[]'::jsonb))
    into v;
  return v;
end $$;
revoke all on function public.lead_revenue_summary(date, date, text) from public, anon;
grant execute on function public.lead_revenue_summary(date, date, text) to authenticated;

-- ===== end of migration body =====
insert into _r(step, ok, detail) values ('migration body applied in this transaction', to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is not null
  and exists (select 1 from pg_trigger where tgname = 'lead_service_done_credit'), null);

do $t$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; pr uuid; svc uuid; cs record; gm record;
  slots timestamptz[]; slot timestamptz; r jsonb; err text; last text; st text; n int; who text := ''; how text := '';
  pA uuid; rA uuid; lA uuid; lC uuid; apA uuid; vis uuid; ord uuid; by_ uuid;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = mazen;
  insert into _r(step, ok, detail) values ('live workspace + Mazen (reception)', w is not null and me is not null and exists (select 1 from public.admins where id = me and role = 'reception'), null);
  -- a real customer_service account (main role or extra role), no manager / reception role
  select a.id, a.user_id, a.name into cs from public.admins a
   where a.active and a.user_id is not null
     and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service'))
     and a.role not in ('super_admin', 'general_manager', 'reception')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'general_manager', 'reception'))
   order by a.name limit 1;
  select a.id, a.user_id into gm from public.admins a where a.active and a.user_id is not null
     and (a.role = 'general_manager' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'general_manager'))
   order by (a.role = 'general_manager') desc, a.name limit 1;
  insert into _r(step, ok, detail) values ('customer_service account + general manager', cs.id is not null and gm.id is not null, null);
  if cs.id is null or gm.id is null then return; end if;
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
  insert into public.patients(full_name, phone, age, created_by) values ('تجربة خدمة العملاء', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, me) returning id into pA;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by)
    select w, id, coalesce(patient_code, 'LC-' || left(gen_random_uuid()::text, 8)), full_name, phone, me from public.patients where id = pA returning id into rA;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to, patient_id)
    select 'تجربة', phone, phone, 'whatsapp', 'in_progress', cs.id, id from public.patients where id = pA returning id into lA;
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, current_status, assigned_to)
    values ('تجربة', '011' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), null, 'messenger', 'booked', cs.id) returning id into lC;

  -- A) the CS owner books from the lead; fallback Mazen books from the lead
  perform set_config('request.jwt.claims', json_build_object('sub', cs.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cs.user_id::text, true);
  execute 'set local role authenticated';
  foreach slot in array coalesce(slots, '{}') loop
    begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rA, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash', 'lead_id', lA), gen_random_uuid());
      apA := (r->>'id')::uuid; who := 'booked by the customer service employee'; exit;
    exception when others then last := sqlerrm; if last !~ 'محجوز|متاح|وقت|slot|موعد' then exit; end if; end;
  end loop;
  execute 'reset role';
  if apA is null then
    who := 'customer service could not book (' || coalesce(left(last, 80), '?') || ') → Mazen booked from the lead';
    perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', mazen::text, true);
    execute 'set local role authenticated';
    foreach slot in array coalesce(slots, '{}') loop
      begin r := public.clinic_reception_command(w, 'book', jsonb_build_object('patient_id', rA, 'provider_id', pr, 'service_id', svc, 'starts_at', slot, 'payer_kind', 'cash', 'lead_id', lA), gen_random_uuid());
        apA := (r->>'id')::uuid; exit;
      exception when others then last := sqlerrm; end;
    end loop;
    execute 'reset role';
  end if;
  set constraints all immediate;
  select current_status into st from public.leads where id = lA;
  insert into _r(step, ok, detail) values ('A: booking from the lead linked, lead booked_on_system', apA is not null
    and exists (select 1 from clinic_reception.attributions where appointment_id = apA and lead_id = lA) and st = 'booked_on_system', who || ' · ' || coalesce(st, '-'));
  if apA is null then return; end if;
  insert into _r(step, ok, detail) values ('A: lead_booking_agent = the CS employee', clinic_reception.lead_booking_agent(apA) = cs.id, null);

  -- B) arrival + a completed service (fixture as postgres), then Mazen closes the visit
  update clinic_reception.appointments set status = 'arrived', arrived_at = now() where id = apA;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (w, apA, rA, me) returning id into vis;
  begin
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by, status, completed_at)
      select w, vis, s.id, pr, 1, s.price, to_jsonb(s), me, 'completed', now() from clinic_reception.services s where s.id = svc returning id into ord;
  exception when others then how := 'order fixture: ' || left(sqlerrm, 80) || ' · '; end;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(w, 'visit_close', jsonb_build_object('id', vis, 'missing_ack', true), gen_random_uuid());
    execute 'reset role'; how := how || 'real visit_close by Mazen';
  exception when others then execute 'reset role';
    how := how || 'visit_close refused (' || left(sqlerrm, 80) || ') → exact visit_close lead statement with Mazen as caller';
    update clinic_reception.visits set status = 'completed', closed_at = now() where id = vis;
    update public.leads l set current_status = 'service_done' from clinic_reception.attributions att join clinic_reception.visits v on v.appointment_id = att.appointment_id
     where v.id = vis and v.workspace_id = w and v.status = 'completed' and att.lead_id = l.id and l.current_status in ('booked', 'booked_on_system');
  end;
  select current_status into st from public.leads where id = lA;
  select changed_by into by_ from public.lead_status_log where lead_id = lA and new_status = 'service_done' order by changed_at desc limit 1;
  insert into _r(step, ok, detail) values ('B: lead service_done, status log credited to the CS employee (not Mazen)', st = 'service_done' and by_ = cs.id, how || ' · ' || coalesce(st, '-'));
  select count(*) into n from public.lead_attempts where lead_id = lA and employee_id = cs.id and status_at_attempt = 'service_done'
     and notes like 'تمت الخدمة في الاستقبال — الحجز: ' || cs.name || ' · قفل الزيارة: %';
  insert into _r(step, ok, detail) values ('B: one lead attempt «تمت الخدمة في الاستقبال — الحجز: <CS> · قفل الزيارة: <Mazen>»', n = 1
     and exists (select 1 from public.lead_attempts where lead_id = lA and notes like '%قفل الزيارة: ' || (select name from public.admins where id = me) || '%'), n::text);

  -- C) Mazen sets a lead without a visit to service_done by hand → unchanged behaviour
  update public.leads set current_status = 'service_done' where id = lC;
  select changed_by into by_ from public.lead_status_log where lead_id = lC and new_status = 'service_done' order by changed_at desc limit 1;
  insert into _r(step, ok, detail) values ('C: service_done without a lead visit → stays Mazen, no attempt', by_ = me
     and not exists (select 1 from public.lead_attempts where lead_id = lC and status_at_attempt = 'service_done'), null);

  -- D) general manager — revenue «حسب الموظف»
  perform set_config('request.jwt.claims', json_build_object('sub', gm.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm.user_id::text, true);
  begin execute 'set local role authenticated';
    r := public.lead_revenue_summary((now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date, 'agent');
    execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into _r(step, ok, detail) values ('D: general manager — revenue by employee lists the booking under the CS employee', err is null
     and exists (select 1 from jsonb_array_elements(r->'rows') e where e->>'key' = cs.id::text and (e->>'bookings')::int >= 1), coalesce(err, jsonb_array_length(r->'rows')::text || ' rows'));
end $t$;

-- E) rollback body (supabase/rollbacks/20261201110000_lead_service_done_credit.rollback.sql, without begin / commit)
drop trigger if exists lead_service_done_credit on public.leads;
drop function if exists clinic_reception.lead_service_done_credit();
create or replace function public.lead_revenue_summary(p_from date default null, p_to date default null, p_group text default 'agent') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g text := coalesce(nullif(p_group, ''), 'agent'); v jsonb;
begin
  if public.my_admin_id() is null or not (public.is_super() or public.has_role('general_manager')) then
    raise exception 'إيرادات العملاء المحتملين متاحة للمدير العام ومدير النظام فقط' using errcode = '42501';
  end if;
  if g not in ('agent', 'department', 'source', 'campaign') then raise exception 'اختر التوزيع: الموظف أو القسم أو مصدر التواصل أو الحملة الإعلانية'; end if;
  if p_from is not null and p_to is not null and p_to < p_from then raise exception 'تاريخ النهاية قبل تاريخ البداية'; end if;
  with r as (select * from clinic_reception.lead_revenue_rows(p_from, p_to)),
  bk as (  -- bookings made from leads in the period (not cancelled)
    select t.lead_id, a.id appointment_id, t.source, coalesce(nullif(t.utm_campaign, ''), nullif(t.campaign_id, '')) campaign
      from clinic_reception.attributions t
      join clinic_reception.appointments a on a.id = t.appointment_id and a.status <> 'cancelled'
      join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
     where t.lead_id is not null
       and (p_from is null or (a.created_at at time zone 'Africa/Cairo')::date >= p_from)
       and (p_to is null or (a.created_at at time zone 'Africa/Cairo')::date <= p_to)),
  x as (
    select 'money' kind, r.lead_id, r.appointment_id, r.source, r.campaign, r.collected, r.doctor, r.referral, r.platform from r
    union all
    select 'booking', bk.lead_id, bk.appointment_id, bk.source, bk.campaign, 0, 0, 0, 0 from bk),
  k as (
    select case g when 'agent' then coalesce(l.assigned_to::text, '')
                  when 'department' then coalesce(nullif(btrim(l.requested_department), ''), '')
                  when 'source' then coalesce(nullif(x.source, ''), nullif(l.source, ''), '')
                  else coalesce(x.campaign, nullif(to_jsonb(l)->>'utm_campaign', ''), nullif(to_jsonb(l)->>'meta_campaign_id', ''), '') end key,
           x.*
      from x join public.leads l on l.id = x.lead_id),
  gr as (
    select key, count(distinct appointment_id) filter (where kind = 'booking') bookings,
           round(sum(collected), 2) collected, round(sum(doctor), 2) doctor, round(sum(referral), 2) referral, round(sum(platform), 2) platform
      from k group by key)
  select jsonb_build_object(
    'group', g,
    'totals', jsonb_build_object(
      'bookings', (select count(distinct appointment_id) from bk),
      'leads', (select count(distinct lead_id) from bk),
      'collected', coalesce((select round(sum(collected), 2) from r), 0),
      'doctor', coalesce((select round(sum(doctor), 2) from r), 0),
      'referral', coalesce((select round(sum(referral), 2) from r), 0),
      'platform', coalesce((select round(sum(platform), 2) from r), 0),
      'net', coalesce((select round(sum(collected - doctor - referral - platform), 2) from r), 0)),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('key', gr.key,
        'label', case when gr.key = '' then case g when 'agent' then 'الاستقبال — دون موظف مسؤول' when 'department' then 'دون قسم محدد'
                                                    when 'source' then 'مصدر غير معروف' else 'دون حملة إعلانية' end
                      when g = 'agent' then coalesce(ad.name, ad.email, '—') else gr.key end,
        'bookings', gr.bookings, 'collected', coalesce(gr.collected, 0), 'doctor', coalesce(gr.doctor, 0),
        'referral', coalesce(gr.referral, 0), 'platform', coalesce(gr.platform, 0),
        'net', coalesce(gr.collected - gr.doctor - gr.referral - gr.platform, 0))
        order by gr.collected desc nulls last, gr.bookings desc, gr.key)
      from gr left join public.admins ad on g = 'agent' and ad.id::text = gr.key), '[]'::jsonb))
    into v;
  return v;
end $$;
revoke all on function public.lead_revenue_summary(date, date, text) from public, anon;
grant execute on function public.lead_revenue_summary(date, date, text) to authenticated;
drop function if exists clinic_reception.lead_booking_agent(uuid);
insert into _r(step, ok, detail) values ('E: rollback body removes trigger + helper, agent = assigned_to again',
  not exists (select 1 from pg_trigger where tgname = 'lead_service_done_credit') and to_regprocedure('clinic_reception.lead_booking_agent(uuid)') is null
  and (select position('coalesce(l.assigned_to::text, '''')' in prosrc) > 0 from pg_proc where oid = 'public.lead_revenue_summary(date,date,text)'::regprocedure), null);

insert into _r(step, ok, detail)
  select x, false, 'did not run' from unnest(array['migration body applied in this transaction', 'live workspace + Mazen (reception)',
    'customer_service account + general manager', 'doctor + service + free slots', 'A: booking from the lead linked, lead booked_on_system',
    'A: lead_booking_agent = the CS employee', 'B: lead service_done, status log credited to the CS employee (not Mazen)',
    'B: one lead attempt «تمت الخدمة في الاستقبال — الحجز: <CS> · قفل الزيارة: <Mazen>»',
    'C: service_done without a lead visit → stays Mazen, no attempt',
    'D: general manager — revenue by employee lists the booking under the CS employee',
    'E: rollback body removes trigger + helper, agent = assigned_to again']) x
  where not exists (select 1 from _r where step = x);
select step, ok, detail from _r order by n;
rollback;
