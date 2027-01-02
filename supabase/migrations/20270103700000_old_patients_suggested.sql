-- Suggested visits for the patients from before the follow-up plans: laser / cosmetic and physiotherapy (medical director 2026-12-24, owner 2027-01-01).
-- A list for the reception, worked out from what is already recorded each time it is opened. It writes no plan, no follow-up, no booking and no price, and nothing is sent to a patient:
-- the employee calls him and books in the usual window, and then the plans of 20261224440000 go on by themselves after the session.
--   who      a laser / cosmetic or physiotherapy session done in the last window_days (90), or an active package with sessions left;
--            not: a coming booking of that kind (today included), an item of that kind already in «متابعات مطلوبة», a plan of that kind (unless his package still has sessions), or he declined
--   the day  laser / cosmetic: 21 days after the last session, never before tomorrow; physiotherapy: the next of the three weekly days; both on a working day of his doctor (clinic_reception.care_defaults, care_workday)
--   public.clinic_reception_old_visits(workspace, action, payload)
--     status                     whether the list is on, and the counts (while it is off: only for the general manager and the super admin: the preview before turning it on)
--     list                       the rows, and the patients who declined
--     attempt / decline / restore «called, no answer» / «does not want it» with a reason / back to the list; only these three write, in old_visit_events
--     switch {on}                general manager or super admin. OFF is the default; turning it off hides the list and keeps what was recorded
-- No row of any other table is changed, by this file or by these functions. public.care_old_patients_propose (20261224440000) stays as it is: a patient given a plan there leaves this list.
-- Rollback: supabase/rollbacks/20270103700000_old_patients_suggested.rollback.sql   PGlite: tests/old-visits-sql.cjs   Live dry-run: tests/old-visits-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.old_visit_events') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.care_session(text,text)') is null or to_regprocedure('clinic_reception.care_workday(uuid,date,date[])') is null or to_regprocedure('clinic_reception.care_defaults()') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null or to_regprocedure('clinic_reception.follow_up_text_hidden()') is null then raise exception 'طبّق «خطط المتابعة» (20261224440000) الأول'; end if;
end $$;

create table clinic_reception.old_visit_settings(
  workspace_id uuid primary key references clinic_reception.workspaces(id),
  enabled boolean not null default false,
  window_days int not null default 90 check (window_days between 30 and 730),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now()
);
create table clinic_reception.old_visit_events(
  id bigint generated always as identity primary key,
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  care text not null check (care in ('laser', 'physio')),
  kind text not null check (kind in ('attempt', 'decline', 'restore')),
  note text check (note is null or length(note) <= 200),
  actor_id uuid not null references public.admins(id),
  created_at timestamptz not null default now()
);
create index old_visit_events_patient_idx on clinic_reception.old_visit_events(patient_id, care, id);
alter table clinic_reception.old_visit_settings enable row level security;
alter table clinic_reception.old_visit_events enable row level security;
revoke all on clinic_reception.old_visit_settings, clinic_reception.old_visit_events from public, anon, authenticated;

-- who is on the list, without the suggested day (the counts need no more). Each test is worked out once for everybody, never once a patient or a service: a department is read once, not once a service version.
create function clinic_reception.old_visit_who(p_workspace uuid, p_care text, p_days int)
returns table(patient_id uuid, provider_id uuid, service_id uuid, last_day date, left_n int, expires_on date, declined boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with t as materialized (select (now() at time zone 'Africa/Cairo')::date d),
  names as materialized (select distinct s.department from clinic_reception.services s where s.workspace_id = p_workspace),
  dept as materialized (select names.department from names where clinic_reception.care_dept(names.department) = p_care),
  mine as materialized (select s.id, s.active, s.name from clinic_reception.services s where s.workspace_id = p_workspace and s.department in (select dept.department from dept)),
  words as materialized (select distinct mine.name from mine),
  sessions as materialized (select words.name from words where clinic_reception.consult_kind(words.name) is null),
  svc as materialized (select mine.id, mine.active from mine join sessions on sessions.name = mine.name),   -- the same services as care_session(department, name) = p_care
  done as materialized (select distinct on (v.patient_id) v.patient_id, o.provider_id, o.service_id, (o.completed_at at time zone 'Africa/Cairo')::date d from clinic_reception.orders o join svc on svc.id = o.service_id join clinic_reception.visits v on v.id = o.visit_id
            where o.workspace_id = p_workspace and o.status = 'completed' and o.completed_at is not null order by v.patient_id, o.completed_at desc, o.id),
  pack as materialized (select p.patient_id, sum(e.quantity - e.used)::int n, min(p.expires_on) e, (array_agg(e.service_id order by p.expires_on, e.visit_no, e.id))[1] service_id
             from clinic_reception.packages p join clinic_reception.entitlements e on e.package_id = p.id and e.quantity > e.used join svc on svc.id = e.service_id, t
            where p.workspace_id = p_workspace and p.status = 'active' and p.expires_on >= t.d group by 1),
  coming as materialized (select b.patient_id from clinic_reception.appointments b join svc on svc.id = b.service_id, t where b.workspace_id = p_workspace and b.status in ('booked', 'arrived') and b.starts_at >= t.d::timestamp at time zone 'Africa/Cairo'),
  waiting as materialized (select f.patient_id from clinic_reception.follow_ups f where f.workspace_id = p_workspace and f.kind = p_care and f.status = 'open'),
  plans as materialized (select c.patient_id, bool_or(c.status = 'declined') no from clinic_reception.care_plans c where c.workspace_id = p_workspace and c.kind = p_care group by 1),
  x as materialized (select coalesce(done.patient_id, pack.patient_id) patient_id, done.d, done.provider_id, pack.n, pack.e, coalesce(pack.service_id, done.service_id) service_id from done full join pack on pack.patient_id = done.patient_id),
  seen as materialized (select distinct on (a.patient_id) a.patient_id, a.provider_id from x join clinic_reception.appointments a on a.patient_id = x.patient_id and a.status <> 'cancelled' join svc on svc.id = a.service_id
            where x.provider_id is null order by a.patient_id, a.starts_at desc, a.id),   -- a package and no session yet: the doctor of his last booking
  y as materialized (select x.* from x cross join t left join plans on plans.patient_id = x.patient_id
         where (x.n is not null or x.d >= t.d - p_days) and not exists (select 1 from coming where coming.patient_id = x.patient_id) and not exists (select 1 from waiting where waiting.patient_id = x.patient_id)
           and (plans.patient_id is null or (x.n is not null and not plans.no)))
  select y.patient_id, pr.id, svc.id, y.d, y.n, y.e,
         coalesce((select e.kind = 'decline' and (y.d is null or (e.created_at at time zone 'Africa/Cairo')::date >= y.d) from clinic_reception.old_visit_events e
                    where e.patient_id = y.patient_id and e.care = p_care and e.kind <> 'attempt' order by e.id desc limit 1), false)
    from y left join svc on svc.id = y.service_id and svc.active
    left join seen on seen.patient_id = y.patient_id
    left join clinic_reception.providers pr on pr.active and pr.id = coalesce(y.provider_id, seen.provider_id)
$$;

-- the suggested day of one doctor; stops at the first day that suits
create function clinic_reception.old_visit_day(p_provider uuid, p_care text, p_from date) returns date
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date := p_from; days jsonb;
begin
  if p_care = 'laser' then return clinic_reception.care_workday(p_provider, p_from); end if;
  days := clinic_reception.care_defaults()->'physio_days';
  while d < p_from + 14 loop
    d := clinic_reception.care_workday(p_provider, d);      -- the next day he works, from d on
    exit when d >= p_from + 14;
    if days @> to_jsonb(extract(dow from d)::int) then return d; end if;
    d := d + 1;
  end loop;
  return clinic_reception.care_workday(p_provider, p_from);
end $$;

create function clinic_reception.old_visit_rows(p_workspace uuid, p_care text, p_days int)
returns table(patient_id uuid, provider_id uuid, service_id uuid, last_day date, left_n int, expires_on date, suggested date, declined boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with w as materialized (select z.*, case when p_care = 'laser' then greatest(coalesce(z.last_day + (clinic_reception.care_defaults()->>'laser_every')::int, t.d + 1), t.d + 1) else t.d + 1 end as day
                            from clinic_reception.old_visit_who(p_workspace, p_care, p_days) z cross join (select (now() at time zone 'Africa/Cairo')::date d) t),
  n as materialized (select u.provider_id, u.day, clinic_reception.old_visit_day(u.provider_id, p_care, u.day) suits from (select distinct w.provider_id, w.day from w) u)   -- once a doctor and a day, not once a patient
  select w.patient_id, w.provider_id, w.service_id, w.last_day, w.left_n, w.expires_on, n.suits, w.declined from w join n on n.provider_id is not distinct from w.provider_id and n.day = w.day
$$;

create function public.clinic_reception_old_visits(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; st clinic_reception.old_visit_settings%rowtype; boss boolean := public.has_role('general_manager') or public.has_role('super_admin'); hide boolean := clinic_reception.follow_up_text_hidden();
  today date := (now() at time zone 'Africa/Cairo')::date; k text := p_payload->>'care'; p uuid; why text := left(nullif(btrim(p_payload->>'reason'), ''), 200); gone boolean; v_on boolean;
begin
  me := case when p_action in ('status', 'list', 'switch') then clinic_reception.access(p_workspace, 'view') else clinic_reception.follow_up_can_change(p_workspace) end;
  select * into st from clinic_reception.old_visit_settings where workspace_id = p_workspace;
  v_on := coalesce(st.enabled, false);

  if p_action = 'switch' then
    if not boss then raise exception 'تشغيل القائمة وإيقافها للمدير العام' using errcode = '42501'; end if;
    if jsonb_typeof(p_payload->'on') is distinct from 'boolean' then raise exception 'حدّد التشغيل أو الإيقاف'; end if;
    insert into clinic_reception.old_visit_settings(workspace_id, enabled, updated_by) values (p_workspace, (p_payload->>'on')::boolean, me)
      on conflict (workspace_id) do update set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now();
    return jsonb_build_object('on', (p_payload->>'on')::boolean);
  end if;

  if p_action = 'status' then
    return jsonb_build_object('on', v_on, 'can_switch', boss, 'window_days', coalesce(st.window_days, 90)) || case when not (v_on or boss) then '{}'::jsonb else (
      select jsonb_build_object('counts', jsonb_object_agg(c.care, jsonb_build_object('patients', z.n, 'with_package', z.packs, 'without_a_doctor', z.nodoc))) from unnest(array['laser', 'physio']) c(care),
        lateral (select count(*) n, count(r.left_n) packs, count(*) filter (where r.provider_id is null) nodoc from clinic_reception.old_visit_who(p_workspace, c.care, coalesce(st.window_days, 90)) r where not r.declined) z) end;
  end if;

  if not v_on then raise exception 'قائمة المرضى السابقين متوقفة الآن'; end if;
  if p_action = 'list' then
    return jsonb_build_object('on', true, 'can_switch', boss, 'today', today, 'rows', (select coalesce(jsonb_agg(jsonb_build_object('care', c.care, 'patient_id', r.patient_id,
        'patient_name', case when hide then '••••' else pt.name end, 'phone', case when hide then '' else pt.phone end, 'file_no', case when hide then '••••' else pt.file_no end,
        'provider_id', r.provider_id, 'doctor_name', pr.name, 'service_id', r.service_id, 'service_name', s.name, 'last_day', r.last_day, 'left', r.left_n, 'expires_on', r.expires_on, 'suggested', r.suggested,
        'attempts', (select count(*) from clinic_reception.old_visit_events e where e.patient_id = r.patient_id and e.care = c.care and e.kind = 'attempt'),
        'last_attempt_at', (select max(e.created_at) from clinic_reception.old_visit_events e where e.patient_id = r.patient_id and e.care = c.care and e.kind = 'attempt'),
        'declined', r.declined, 'reason', case when r.declined then case when hide then '••••' else (select e.note from clinic_reception.old_visit_events e where e.patient_id = r.patient_id and e.care = c.care and e.kind = 'decline' order by e.id desc limit 1) end end)
        -- a package that ends first, then who came last
        order by c.care, r.declined, r.expires_on nulls last, r.last_day desc nulls last, r.patient_id), '[]')
      from unnest(array['laser', 'physio']) c(care) cross join lateral clinic_reception.old_visit_rows(p_workspace, c.care, coalesce(st.window_days, 90)) r
      join clinic_reception.patients pt on pt.id = r.patient_id left join clinic_reception.providers pr on pr.id = r.provider_id left join clinic_reception.services s on s.id = r.service_id));
  end if;

  if p_action not in ('attempt', 'decline', 'restore') then raise exception 'إجراء غير معروف'; end if;
  begin p := (p_payload->>'patient_id')::uuid; exception when others then p := null; end;
  if k is null or k not in ('laser', 'physio') then raise exception 'المريض غير موجود في القائمة'; end if;
  perform 1 from clinic_reception.patients where id = p and workspace_id = p_workspace for no key update;   -- two employees on one patient: one after the other
  if not found then raise exception 'المريض غير موجود في القائمة'; end if;
  select r.declined into gone from clinic_reception.old_visit_who(p_workspace, k, coalesce(st.window_days, 90)) r where r.patient_id = p;
  if gone is null then raise exception 'المريض لم يعد في القائمة: له موعد أو خطة الآن'; end if;
  if gone = (p_action = 'decline') and p_action <> 'attempt' then return jsonb_build_object('ok', true); end if;   -- pressed twice: once
  if p_action = 'attempt' and gone then raise exception 'المريض رفض الموعد. أعده إلى القائمة أولًا'; end if;
  if p_action = 'decline' and length(coalesce(why, '')) < 3 then raise exception 'اكتب سبب الرفض'; end if;
  insert into clinic_reception.old_visit_events(workspace_id, patient_id, care, kind, note, actor_id) values (p_workspace, p, k, p_action, case when p_action = 'decline' then why end, me);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function clinic_reception.old_visit_who(uuid, text, int) from public, anon, authenticated;
revoke all on function clinic_reception.old_visit_day(uuid, text, date) from public, anon, authenticated;
revoke all on function clinic_reception.old_visit_rows(uuid, text, int) from public, anon, authenticated;
revoke all on function public.clinic_reception_old_visits(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_old_visits(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
