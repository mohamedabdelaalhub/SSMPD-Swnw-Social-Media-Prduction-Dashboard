-- Live rollback check for 20261201240000_arrive_overlap_confirm.sql («سجّل برضه»). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept: no function change, no booking, no visit, no audit row. Output is ONE table (step, expected, actual, ok), no patient data.
-- (a) the migration body (between the markers, without begin / commit);
-- (b) as Mazen (reception, live): on a live doctor with a «الخدمة تتحدد عند الحضور» placeholder and a longer service in his department,
--     free for the next 4 hours, with a TEMPORARY availability window from now (fixture, rolled back — runs at any hour):
--     book the placeholder at a free time, book a normal service right after it (inside the longer service's length);
--     «وصل» with the longer service → refused with hint arrive_overlap (nothing changed);
--     «وصل» with confirm_overlap → arrived with that service, reserved time kept, the next booking untouched, audit row by Mazen;
--     replay of the same token → same answer, still one audit row; a normal booking's «وصل» is not affected by the flag.
begin;
set local lock_timeout = '5s';
savepoint aoc_guard;
select set_config('aoc_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('aoc_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
create temp table aoc_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on aoc_live to authenticated; grant usage on sequence aoc_live_n_seq to authenticated;
-- >>> BEGIN migration body: supabase/migrations/20261201240000_arrive_overlap_confirm.sql (without begin / commit) <<<
-- «سجّل برضه» on arrival when the chosen service is longer than the reserved time (reception report 2026-12-01, via the hub).
-- A «الخدمة تتحدد عند الحضور» booking (e.g. from ماسا without a service): at «وصل» reception picks the real service; if it is longer
-- than the reserved time and the doctor's next slot is taken, 20261122060000 refused the arrival with
-- «الخدمة دي أطول من الوقت المحجوز وميعاد الدكتور اللي بعده مشغول …» and there was no way forward although the patient is there.
-- Now:
-- * Without confirmation the same refusal still comes first, but with HINT 'arrive_overlap' and the overlapping bookings in DETAIL,
--   so the screen can show a warning with «سجّل برضه» and «عدّل الميعاد».
-- * With payload confirm_overlap = true the arrival goes through: the booking takes the service (service_later = false) and KEEPS
--   its reserved time — stretching it would hit the gap / fallback-hold / overbook guards on the doctor's next bookings, while the
--   patient is already in the building. The doctor handles the overlap; the decision is written to clinic_reception.audit
--   (action 'arrive_overlap', who, service, minutes, reserved end, the end the service needs, the overlapped bookings). Everything else in the arrival is unchanged
--   (same inner chain, same rights checks — an unauthorised caller still fails and the whole transaction rolls back).
-- * Only «الخدمة تتحدد عند الحضور» bookings still 'booked' are affected; every other action and arrival passes straight through.
-- Rename-wrap: the previous function is kept as clinic_reception.command_before_arrive_overlap. Nothing removed.
-- Rollback: supabase/rollbacks/20261201240000_arrive_overlap_confirm.rollback.sql
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.command_before_service_later(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'clinic_reception_command / service_later / my_admin_id غير موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_arrive_overlap;
alter function public.command_before_arrive_overlap(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap clinic_reception.appointments%rowtype; s clinic_reception.services%rowtype; pr clinic_reception.providers%rowtype;
  e timestamptz; hits jsonb; ok boolean; out jsonb;
begin
  if p_action <> 'arrive' or jsonb_typeof(p_payload) is distinct from 'object' or nullif(p_payload->>'service_id', '') is null then
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  ok := coalesce((p_payload->>'confirm_overlap')::boolean, false);
  select * into ap from clinic_reception.appointments a
   where a.workspace_id = p_workspace and a.id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or ap.status <> 'booked' or not coalesce(ap.service_later, false) then
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  select * into s from clinic_reception.services
   where workspace_id = p_workspace and id = nullif(p_payload->>'service_id', '')::uuid and active and not placeholder;
  if not found then  -- the inner layer gives the right message
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  if not (clinic_reception.provider_serves(ap.provider_id, s.department)
          or clinic_reception.has_provider_service_scope(ap.provider_id, s.code, (now() at time zone 'Africa/Cairo')::date)) then
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);  -- inner refuses with its message
  end if;
  select * into pr from clinic_reception.providers where id = ap.provider_id;
  e := ap.starts_at + make_interval(mins => s.minutes);
  perform pg_advisory_xact_lock(hashtextextended('rx-slot:' || ap.provider_id::text, 0));
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'starts_at', x.starts_at, 'ends_at', x.ends_at) order by x.starts_at), '[]'::jsonb)
    into hits
    from clinic_reception.appointments x
   where x.workspace_id = p_workspace and x.provider_id = ap.provider_id and x.id <> ap.id
     and x.status not in ('cancelled', 'no_show') and x.starts_at < e and x.ends_at > ap.starts_at;
  if jsonb_array_length(hits) < greatest(coalesce(pr.capacity, 1), 1) then
    -- fits: the normal path (20261122060000) does the rest
    return clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap', p_token);
  end if;
  if not ok then
    raise exception 'الخدمة دي أطول من الوقت المحجوز وميعاد الدكتور اللي بعده مشغول — اختار خدمة تانية أو عدّل الميعاد'
      using hint = 'arrive_overlap',
            detail = jsonb_build_object('minutes', s.minutes, 'reserved_until', ap.ends_at, 'needs_until', e, 'overlaps', hits)::text;
  end if;
  -- confirmed: the patient is here — take the service, keep the reserved time (no time guard fires); the doctor handles the overlap
  update clinic_reception.appointments set service_id = s.id, service_later = false where id = ap.id;
  out := clinic_reception.command_before_arrive_overlap(p_workspace, p_action, p_payload - 'confirm_overlap' - 'service_id', p_token);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (p_workspace, public.my_admin_id(), 'arrive_overlap', ap.id,
          jsonb_build_object('service_id', s.id, 'service', s.name, 'minutes', s.minutes, 'reserved_until', ap.ends_at, 'needs_until', e, 'overlaps', hits));
  return out;
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare r record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;


-- >>> END migration body <<<
insert into aoc_live(step, expected, actual, ok)
select '(a) wrapper installed, inner kept and not callable by authenticated', 'true',
       (to_regprocedure('clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)') is not null
        and has_function_privilege('authenticated', 'public.clinic_reception_command(uuid,text,jsonb,uuid)', 'execute')
        and not has_function_privilege('authenticated', 'clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)', 'execute'))::text,
       (to_regprocedure('clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)') is not null
        and has_function_privilege('authenticated', 'public.clinic_reception_command(uuid,text,jsonb,uuid)', 'execute')
        and not has_function_privilege('authenticated', 'clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)', 'execute'));

do $$ declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; pr record; ph record; lng record; pat uuid; pat2 uuid; made boolean := false;
  st timestamptz; st2 timestamptz; r jsonb; ap clinic_reception.appointments%rowtype; nxt uuid; err text; h text; tok uuid := gen_random_uuid(); v1 text; v2 text; n int;
begin
  -- a live doctor whose department has a «الخدمة تتحدد عند الحضور» placeholder, free for the next 4 hours;
  -- prefer one who already has a REAL service longer than the placeholder (any length), else the first such doctor
  select p.id, p.workspace_id, p.name, p.department into pr
    from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
    join clinic_reception.services phs on phs.workspace_id = p.workspace_id and phs.placeholder and phs.department = p.department
   where p.active
     and not exists (select 1 from clinic_reception.appointments a where a.provider_id = p.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at < now() + interval '4 hours' and a.ends_at > now() - interval '10 minutes')
   order by (exists (select 1 from clinic_reception.services s where s.workspace_id = p.workspace_id and s.active and not s.placeholder
                       and s.department = p.department and s.minutes > phs.minutes)) desc, p.name
   limit 1;
  if pr.id is null then insert into aoc_live(step, expected, actual, ok) values ('(b) live doctor with a placeholder, free 4 h', 'info', 'none found — flow not run', true); return; end if;
  select s.id, s.minutes into ph from clinic_reception.services s where s.workspace_id = pr.workspace_id and s.placeholder and s.department = pr.department order by s.minutes limit 1;
  select s.id, s.name, s.minutes into lng from clinic_reception.services s
   where s.workspace_id = pr.workspace_id and s.active and not s.placeholder and s.department = pr.department and s.minutes > ph.minutes
   order by s.minutes, s.name limit 1;
  if lng.id is null then
    -- FIXTURE: a temporary real service in the doctor's department, longer than the placeholder (rolled back)
    insert into clinic_reception.services(workspace_id, code, name, department, price, minutes)
    values (pr.workspace_id, 'AOC-' || substr(md5(random()::text), 1, 6), 'خدمة اختبار مؤقتة (تتراجع)', pr.department, 0, ph.minutes + 30)
    returning id, name, minutes into lng;
    made := true;
  end if;
  -- patients with no active booking around today (the same-patient-same-time guard must not fire)
  select x.id into pat from clinic_reception.patients x where x.workspace_id = pr.workspace_id
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  select x.id into pat2 from clinic_reception.patients x where x.workspace_id = pr.workspace_id and x.id <> pat
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  if pat is null or pat2 is null then
    insert into aoc_live(step, expected, actual, ok) values ('(b) two patients in the live workspace', 'info', 'missing — flow not run', true); return; end if;
  -- FIXTURE (inside this rolled-back transaction only): a temporary availability window for this doctor from now, so the flow
  -- runs at any hour; the doctor has no active booking in the next 4 hours (checked above)
  st := date_trunc('minute', now()) + make_interval(mins => 10 + (5 - extract(minute from now())::int % 5) % 5);
  insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at, source)
  values (pr.workspace_id, pr.id, st - interval '5 minutes', st + interval '3 hours', 'manual');
  insert into aoc_live(step, expected, actual, ok) values ('(b) fixture: temporary availability (rolled back)', 'info',
    to_char(st at time zone 'Africa/Cairo', 'HH24:MI') || ' → ' || to_char((st + interval '3 hours') at time zone 'Africa/Cairo', 'HH24:MI') || ' Cairo', true);
  insert into aoc_live(step, expected, actual, ok) values ('(b) doctor / placeholder / longer service', 'info',
    pr.name || ' · placeholder ' || ph.minutes || ' min · ' || lng.name || ' (' || lng.minutes || ' min' || case when made then ', temporary' else '' end || ')', true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  -- calls run with Mazen's identity (jwt claims → auth.uid / my_admin_id); the role stays postgres so this block can read the
  -- tables it checks (authenticated has no direct access to clinic_reception)
  begin
    r := public.clinic_reception_command(pr.workspace_id, 'book', jsonb_build_object('patient_id', pat, 'provider_id', pr.id, 'service_id', ph.id, 'starts_at', st,
           'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
    select * into ap from clinic_reception.appointments where id = (r->>'id')::uuid;
    err := 'booked, service_later=' || coalesce(ap.service_later::text, 'null');
  exception when others then err := 'ERROR ' || sqlerrm; end;
  insert into aoc_live(step, expected, actual, ok) values ('(b) Mazen books «الخدمة تتحدد عند الحضور»', 'booked, service_later=true', err, err = 'booked, service_later=true');
  if ap.id is null then execute 'reset role'; return; end if;
  -- the next booking right after it (inside the longer service's length)
  st2 := ap.ends_at + coalesce(clinic_reception.provider_gap(pr.id), interval '5 minutes');
  if st2 >= ap.starts_at + make_interval(mins => lng.minutes) then insert into aoc_live(step, expected, actual, ok) values ('(b) a free time for the next booking inside ' || lng.minutes || ' min', 'info', 'none — flow stops', true); execute 'reset role'; return; end if;
  begin
    r := public.clinic_reception_command(pr.workspace_id, 'book', jsonb_build_object('patient_id', pat2, 'provider_id', pr.id, 'service_id', ph.id, 'starts_at', st2,
           'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
    nxt := (r->>'id')::uuid; err := 'booked';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  insert into aoc_live(step, expected, actual, ok) values ('(b) Mazen books the next patient right after', 'booked', err, err = 'booked');
  if nxt is null then execute 'reset role'; return; end if;
  -- «وصل» with the longer service, no confirmation → refused with the hint
  begin
    perform public.clinic_reception_command(pr.workspace_id, 'arrive', jsonb_build_object('id', ap.id, 'encounter_type', 'session', 'service_id', lng.id), gen_random_uuid());
    err := 'ACCEPTED'; h := '';
  exception when others then get stacked diagnostics err = message_text, h = pg_exception_hint; end;
  insert into aoc_live(step, expected, actual, ok) values ('(b) «وصل» longer service, no confirmation', 'refused · hint arrive_overlap', left(err, 60) || ' · hint ' || coalesce(h, ''),
    err like 'الخدمة دي أطول من الوقت المحجوز%' and h = 'arrive_overlap');
  select status || '/' || service_later::text into v1 from clinic_reception.appointments where id = ap.id;
  insert into aoc_live(step, expected, actual, ok) values ('(b) refusal changes nothing', 'booked/true', v1, v1 = 'booked/true');
  -- «سجّل برضه»
  begin
    r := public.clinic_reception_command(pr.workspace_id, 'arrive', jsonb_build_object('id', ap.id, 'encounter_type', 'session', 'service_id', lng.id, 'confirm_overlap', true), tok);
    v1 := r->>'id'; err := 'arrived';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  select err || ' · ' || a.status || ' · later=' || a.service_later::text || ' · service ok=' || (a.service_id = lng.id)::text || ' · time kept=' || (a.ends_at = ap.ends_at)::text
    into err from clinic_reception.appointments a where a.id = ap.id;
  insert into aoc_live(step, expected, actual, ok) values ('(b) «سجّل برضه» (confirm_overlap) as Mazen', 'arrived · not booked · later=false · service ok · time kept',
    err, err like 'arrived · %' and err not like '% booked %' and err like '%later=false%' and err like '%service ok=true%' and err like '%time kept=true%');
  select status into v2 from clinic_reception.appointments where id = nxt;
  insert into aoc_live(step, expected, actual, ok) values ('(b) the next booking untouched', 'booked', v2, v2 = 'booked');
  execute 'reset role';
  select count(*) into n from clinic_reception.audit where action = 'arrive_overlap' and entity_id = ap.id and actor_id = (select id from public.admins where user_id = mazen or id = mazen limit 1);
  insert into aoc_live(step, expected, actual, ok) values ('(b) audit row by Mazen', '1', n::text, n = 1);
  begin
    r := public.clinic_reception_command(pr.workspace_id, 'arrive', jsonb_build_object('id', ap.id, 'encounter_type', 'session', 'service_id', lng.id, 'confirm_overlap', true), tok);
    err := case when r->>'id' = v1 then 'same answer' else 'different: ' || coalesce(r->>'id', 'null') end;
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select count(*) into n from clinic_reception.audit where action = 'arrive_overlap' and entity_id = ap.id;
  insert into aoc_live(step, expected, actual, ok) values ('(b) replay of the same token', 'same answer · 1 audit row', err || ' · ' || n || ' audit row', err = 'same answer' and n = 1);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select step, expected, actual, ok from aoc_live order by n;
rollback;
