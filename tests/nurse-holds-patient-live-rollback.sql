-- Live dry-run of 20261231990000_nurse_holds_patient.sql: one nurse per patient. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Invented only: nurses, head nursing, a manager, reception, a doctor, a patient, a service and bookings made here. No real person, booking or check is printed.
-- Made by hand from the migration and the rollback; tests/nurse-holds-patient-live-sql.cjs fails if the two bodies below differ from the files.
-- Two nurses pressing at the very same moment need two connections: tests/nurse-holds-patient-sql.cjs (HOLD_LAB). Here they press one after the other.
begin;
set local statement_timeout = '120s';
savepoint hold_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n int generated always as identity, step text, ok boolean, actual text);
create temp table defs as select p.oid, p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) h, p.proacl::text acl, p.proowner from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f';
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.nursing_holds') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.nursing_before_doctor_scope(uuid,text,jsonb)') is null or to_regprocedure('public.clinic_reception_performer(uuid,text,jsonb)') is null
     or md5(pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure)) <> '4c57bb53b6886778944e4db36b991874'
     or md5(pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure)) <> 'b80906f39edc94780651632899bb9591' then
    raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ 1. who holds whom now, and the log
create table clinic_reception.nursing_holds(
  appointment_id uuid primary key references clinic_reception.appointments(id) on delete cascade,
  workspace_id uuid not null,
  nurse_id uuid not null references public.admins(id) on delete cascade,
  stage text not null default 'check' check (stage in ('check', 'supplies')),
  taken_at timestamptz not null default now(),
  touched_at timestamptz not null default now());   -- the take or the last thing she saved
create table clinic_reception.nursing_hold_log(
  id bigint generated always as identity primary key,
  appointment_id uuid not null, workspace_id uuid not null,
  action text not null check (action in ('take', 'saved', 'return', 'move', 'expire', 'visit_ended', 'clocked_out')),
  stage text, nurse_id uuid, to_nurse_id uuid, actor_id uuid, at timestamptz not null default now());
create index nursing_hold_log_appointment on clinic_reception.nursing_hold_log(appointment_id, id);
alter table clinic_reception.nursing_holds enable row level security;
alter table clinic_reception.nursing_hold_log enable row level security;
revoke all on clinic_reception.nursing_holds, clinic_reception.nursing_hold_log from public, anon, authenticated;

-- why this hold no longer counts; null = it counts
create function clinic_reception.nursing_hold_over(h clinic_reception.nursing_holds) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pr jsonb;
begin
  if not exists (select 1 from clinic_reception.appointments a left join clinic_reception.queue_entries q on q.appointment_id = a.id
                  where a.id = h.appointment_id and a.status in ('booked', 'arrived') and coalesce(q.status, '') not in ('completed', 'no_show', 'cancelled')) then
    return 'visit_ended'; end if;
  if h.touched_at <= clock_timestamp() - interval '15 minutes'
     or not exists (select 1 from public.admins where id = h.nurse_id and active) then return 'expire'; end if;
  pr := clinic_reception.nurse_presence(h.nurse_id, clinic_reception.today());
  if pr->>'state' = 'out' and (pr->>'last_out')::timestamptz > h.touched_at then return 'clocked_out'; end if;
  return null;
end $$;

create function clinic_reception.nursing_hold_end(h clinic_reception.nursing_holds, p_why text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  delete from clinic_reception.nursing_holds where appointment_id = h.appointment_id;
  insert into clinic_reception.nursing_hold_log(appointment_id, workspace_id, action, stage, nurse_id, actor_id, at)
    values (h.appointment_id, h.workspace_id, p_why, h.stage, h.nurse_id, case when p_why in ('saved', 'return') then public.my_admin_id() end,
            case when p_why = 'expire' then least(h.touched_at + interval '15 minutes', clock_timestamp()) else clock_timestamp() end);
  -- nothing was recorded: the next nurse starts from the first step again
  if p_why in ('return', 'expire', 'clocked_out') and h.stage = 'check' and not exists (select 1 from clinic_reception.visit_triage where appointment_id = h.appointment_id) then
    delete from clinic_reception.nursing_prep where appointment_id = h.appointment_id and item = 'استلام المريض'; end if;
end $$;

-- one action at a time per patient; the hold that counts now (an ended one is closed in the log first), else an empty row
create function clinic_reception.nursing_hold_lock(p_appointment uuid) returns clinic_reception.nursing_holds
language plpgsql security definer set search_path = pg_catalog, public as $$
declare h clinic_reception.nursing_holds; why text;
begin
  perform pg_advisory_xact_lock(hashtextextended('nursing_hold:' || p_appointment, 0));
  select * into h from clinic_reception.nursing_holds where appointment_id = p_appointment;
  if h.nurse_id is null then return null; end if;
  why := clinic_reception.nursing_hold_over(h);
  if why is null then return h; end if;
  perform clinic_reception.nursing_hold_end(h, why);
  return null;
end $$;

-- she holds him from now. A general nurse who takes a patient of physio or dental also gets the received mark: it is what keeps him in her list
-- (taken_by_general) when a nurse of that section clocks in meanwhile.
create function clinic_reception.nursing_hold_put(p_workspace uuid, p_appointment uuid, p_nurse uuid, p_stage text) returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into clinic_reception.nursing_holds(appointment_id, workspace_id, nurse_id, stage, taken_at, touched_at)
    values (p_appointment, p_workspace, p_nurse, p_stage, clock_timestamp(), clock_timestamp())
  on conflict (appointment_id) do update set nurse_id = excluded.nurse_id, stage = excluded.stage, touched_at = excluded.touched_at,
    taken_at = case when nursing_holds.nurse_id = excluded.nurse_id then nursing_holds.taken_at else excluded.taken_at end;
  insert into clinic_reception.nursing_prep(appointment_id, item, done_by)
    select a.id, 'استلام المريض', p_nurse from clinic_reception.appointments a
     where a.id = p_appointment and clinic_reception.appointment_section(a.provider_id) <> 'general' and clinic_reception.nurse_section(p_nurse) = 'general'
  on conflict (appointment_id, item) do update set done_by = excluded.done_by, done_at = now() where nursing_prep.done_by is distinct from excluded.done_by $$;

-- the patients of today's list that are with another nurse now (ids), and the same list without them
create function clinic_reception.nursing_day_holds(p_day jsonb, p_me uuid, p_boss boolean) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare x jsonb; rows jsonb := '[]'; hid jsonb := '[]'; n jsonb := '{}'; h clinic_reception.nursing_holds; why text;
begin
  for x in select * from jsonb_array_elements(coalesce(p_day->'appointments', '[]')) loop
    select * into h from clinic_reception.nursing_holds where appointment_id = (x->>'id')::uuid;
    if found then
      why := clinic_reception.nursing_hold_over(h);
      if why is not null then
        if why <> 'visit_ended' and h.stage = 'check' and x->>'triage' = 'none' then x := jsonb_set(x, '{prep}', coalesce(x->'prep', '[]') - 'استلام المريض'); end if;
      elsif h.nurse_id = p_me then x := x || jsonb_build_object('held', jsonb_build_object('mine', true, 'stage', h.stage));
      elsif p_boss then x := x || jsonb_build_object('held', jsonb_build_object('mine', false, 'stage', h.stage, 'at', h.taken_at, 'nurse_id', h.nurse_id,
                                    'by', (select coalesce(nullif(name, ''), email) from public.admins where id = h.nurse_id)));
      else
        hid := hid || jsonb_build_array(x); n := n || jsonb_build_object(x->>'section', coalesce((n->>(x->>'section'))::int, 0) + 1);
        continue;
      end if;
    end if;
    rows := rows || jsonb_build_array(x);
  end loop;
  return jsonb_build_object('day', p_day || jsonb_build_object('appointments', rows, 'with_others', n, 'holds', true), 'hidden', hid);
end $$;

create function clinic_reception.nursing_hold_key(t text) returns text language sql immutable set search_path = pg_catalog as $$
  select btrim(translate(lower(coalesce(t, '')), 'أإآةى٠١٢٣٤٥٦٧٨٩', 'اااهي0123456789')) $$;

-- ------------------------------------------------------------------------------------------------ 2. the door: every action of the nursing screen passes here
create function clinic_reception.nursing_with_holds(p_workspace uuid, p_action text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid; nrs boolean; boss boolean; ap uuid; a clinic_reception.appointments; h clinic_reception.nursing_holds;
  r jsonb; k text; who uuid; pr jsonb; going boolean; got constant text := 'استلام المريض';
begin
  if p_action not in ('day', 'prep_set', 'triage_save', 'hold_take', 'hold_return', 'hold_move', 'hold_find') then
    return public.nursing_before_cost(p_workspace, p_action, p_payload); end if;
  me := clinic_reception.access(p_workspace, 'view');
  nrs := clinic_reception.is_nurse(me) or clinic_reception.is_doctor_assistant(me);
  boss := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('head_nursing');

  if p_action = 'day' then
    return clinic_reception.nursing_day_holds(public.nursing_before_cost(p_workspace, 'day', p_payload), me, boss)->'day';

  elsif p_action = 'hold_find' then   -- «مع زميلك الآن»: only for who is in her own sections, and only what she typed or the one she asked about
    if boss then return jsonb_build_object('found', '[]'::jsonb); end if;
    k := clinic_reception.nursing_hold_key(p->>'q');
    return jsonb_build_object('found', coalesce((select jsonb_agg(jsonb_build_object('patient_name', x->>'patient_name', 'file_no', x->>'file_no', 'section', x->>'section'))
      from jsonb_array_elements(clinic_reception.nursing_day_holds(public.nursing_before_cost(p_workspace, 'day', '{}'), me, false)->'hidden') x
     where x->>'id' = p->>'appointment_id' or x->>'archive_patient_id' = p->>'archive_patient_id'
        or length(k) >= 2 and position(k in clinic_reception.nursing_hold_key((x->>'patient_name') || ' ' || coalesce(x->>'file_no', ''))) > 0), '[]'));
  end if;

  if not (nrs or boss) then raise exception 'للتمريض فقط' using errcode = '42501'; end if;
  ap := nullif(p->>'appointment_id', '')::uuid;
  select * into a from clinic_reception.appointments where id = ap and workspace_id = p_workspace;
  if not found then raise exception 'الحجز غير موجود'; end if;
  h := clinic_reception.nursing_hold_lock(ap);
  going := a.status in ('booked', 'arrived');

  if p_action = 'hold_return' then
    if h.nurse_id is null then return jsonb_build_object('ok', true, 'held', false); end if;
    if h.nurse_id <> me and not boss then raise exception 'هذا المريض مع زميلك الآن.' using hint = 'nursing_hold'; end if;
    perform clinic_reception.nursing_hold_end(h, 'return');
    return jsonb_build_object('ok', true, 'held', false);

  elsif p_action = 'hold_move' then
    if not boss then raise exception 'نقل المريض لرئيس التمريض والمدير فقط' using errcode = '42501'; end if;
    if not going then raise exception 'الزيارة انتهت، لا يوجد ما يُنقل.'; end if;
    who := nullif(p->>'to', '')::uuid;
    if who is null or not clinic_reception.is_nurse(who) then raise exception 'اختر ممرضًا من القائمة'; end if;
    pr := clinic_reception.nurse_presence(who, clinic_reception.today());
    if not (pr->>'state' in ('present', 'unmapped', 'no_hr') or pr->>'state' = 'off' and pr->>'punch_in' is not null) then
      raise exception 'هذا الممرض غير حاضر الآن. اختر ممرضًا حاضرًا.'; end if;
    if clinic_reception.nurse_section(who) not in ('general', clinic_reception.appointment_section(a.provider_id)) then raise exception 'هذا الممرض من قسم آخر، ولن يظهر له المريض.'; end if;
    perform clinic_reception.nursing_hold_put(p_workspace, ap, who, coalesce(h.stage, 'check'));
    insert into clinic_reception.nursing_hold_log(appointment_id, workspace_id, action, stage, nurse_id, to_nurse_id, actor_id)
      values (ap, p_workspace, 'move', coalesce(h.stage, 'check'), h.nurse_id, who, me);
    return jsonb_build_object('ok', true, 'held', who = me);
  end if;

  if h.nurse_id <> me then
    if p_action = 'hold_take' and boss then   -- they read as before; to record they return him or move him first
      return jsonb_build_object('ok', true, 'held', false, 'by', (select coalesce(nullif(name, ''), email) from public.admins where id = h.nurse_id)); end if;
    raise exception '%', case p_action when 'triage_save' then 'هذا المريض مع زميلك الآن، ولم يُحفظ ما كتبته. راجع زميلك قبل الإغلاق.'
      else 'استلم زميلك هذا المريض الآن. اختر مريضًا آخر من القائمة.' end using hint = 'nursing_hold';
  end if;

  if p_action = 'hold_take' then
    if not nrs or not going then return jsonb_build_object('ok', true, 'held', false); end if;
    k := case when p->>'stage' = 'supplies' then 'supplies' else 'check' end;
  else
    r := public.nursing_before_cost(p_workspace, p_action, p_payload);
    if p_action = 'triage_save' then
      if r->>'status' = 'recorded' then
        if h.nurse_id is not null then perform clinic_reception.nursing_hold_end(h, 'saved'); end if;
        return r;
      end if;
      k := case when nrs and going then 'check' end;
    elsif p->>'item' = got and not coalesce((p->>'done')::boolean, true) then
      if h.nurse_id is not null then perform clinic_reception.nursing_hold_end(h, 'return'); end if;
      return r;
    else k := case when h.nurse_id is not null then h.stage when p->>'item' = got and nrs and going then 'check' end; end if;
  end if;
  if k is not null then
    perform clinic_reception.nursing_hold_put(p_workspace, ap, me, k);
    if h.nurse_id is null or h.stage <> k then
      insert into clinic_reception.nursing_hold_log(appointment_id, workspace_id, action, stage, nurse_id, actor_id, at) values (ap, p_workspace, 'take', k, me, me, clock_timestamp()); end if;
  end if;
  return coalesce(r, jsonb_build_object('ok', true)) || case when p_action = 'hold_take' then jsonb_build_object('held', true) else '{}' end;
end $$;

-- a service was recorded (from step 3 or from «تنفيذ وتسجيل المستلزمات»): nothing left for her sections = the supplies step is over.
-- Never in the way of the service: no waiting for a lock, no error (the 15 minutes end the hold anyway).
create function clinic_reception.nursing_hold_supplies(p_visit uuid, p_scope jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare h clinic_reception.nursing_holds; mine int; whole int;
begin
  select x.* into h from clinic_reception.nursing_holds x join clinic_reception.visits v on v.appointment_id = x.appointment_id where v.id = p_visit;
  if h.nurse_id is null or not pg_try_advisory_xact_lock(hashtextextended('nursing_hold:' || h.appointment_id, 0)) then return; end if;
  select count(*) filter (where clinic_reception.performer_dept_ok(p_scope, o.snapshot->>'department')), count(*) into mine, whole
    from clinic_reception.orders o where o.visit_id = p_visit and o.status = 'ordered'
     and not exists (select 1 from clinic_reception.order_done d where d.order_id = o.id and d.replayed_at is null);
  if h.stage = 'supplies' and (whole = 0 or mine = 0 and h.nurse_id = public.my_admin_id()) then perform clinic_reception.nursing_hold_end(h, 'saved');
  elsif h.nurse_id = public.my_admin_id() then update clinic_reception.nursing_holds set touched_at = clock_timestamp() where appointment_id = h.appointment_id; end if;
exception when others then return;
end $$;

revoke all on function clinic_reception.nursing_hold_over(clinic_reception.nursing_holds) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_hold_end(clinic_reception.nursing_holds, text) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_hold_lock(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_hold_put(uuid, uuid, uuid, text) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_day_holds(jsonb, uuid, boolean) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_hold_key(text) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_with_holds(uuid, text, jsonb) from public, anon, authenticated;
revoke all on function clinic_reception.nursing_hold_supplies(uuid, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 3. one word and one line in the two bodies
do $$ declare d text := pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure);
  e text := pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure); begin
  execute replace(d, 'public.nursing_before_cost(p_workspace', 'clinic_reception.nursing_with_holds(p_workspace');
  execute replace(e, E'    return coalesce(res, ''{}''::jsonb) || jsonb_build_object(''order_id'', o.id', E'    perform clinic_reception.nursing_hold_supplies(o.visit_id, sc);\n    return coalesce(res, ''{}''::jsonb) || jsonb_build_object(''order_id'', o.id');
  if md5(pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure)) <> '5669885fc0d70772da63492f49752bbc'
     or md5(pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure)) <> 'ca294f0a5579857292e729fd3121ee24' then
    raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into dry(step, ok, actual) select '01 two functions changed; their owner and rights as before', count(*) = 2 and bool_and(d.acl is not distinct from p.proacl::text and d.proowner = p.proowner), string_agg(d.f, ', ' order by d.f)
  from defs d join pg_proc p on p.oid = d.oid where d.h <> md5(pg_get_functiondef(d.oid));
insert into dry(step, ok, actual) select '02 the new functions are closed to users', count(*) = 8 and not bool_or(has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')), count(*)::text
  from pg_proc p where p.pronamespace = 'clinic_reception'::regnamespace and p.proname ~ '^nursing_(hold_|day_holds|with_holds)';
insert into dry(step, ok, actual) select '03 the two new tables are closed to users, and empty', count(*) = 2 and bool_and(c.relrowsecurity) and not bool_or(has_table_privilege('authenticated', c.oid, 'select') or has_table_privilege('anon', c.oid, 'select'))
  and not exists (select 1 from clinic_reception.nursing_holds) and not exists (select 1 from clinic_reception.nursing_hold_log), count(*)::text
  from pg_class c where c.relnamespace = 'clinic_reception'::regnamespace and c.relname in ('nursing_holds', 'nursing_hold_log');

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
end $f$;
-- the door the screen uses; a refusal comes back as {"error": …, "hint": …}
create function pg_temp.say(p_ws uuid, p_user uuid, p_action text, p_ap uuid, p jsonb default '{}') returns jsonb language plpgsql as $f$ declare h text; begin
  perform pg_temp.act_as(p_user);
  return public.clinic_reception_nursing(p_ws, p_action, p || case when p_ap is null then '{}' else jsonb_build_object('appointment_id', p_ap) end);
exception when others then get stacked diagnostics h = pg_exception_hint; return jsonb_build_object('error', sqlerrm, 'hint', h);
end $f$;
create function pg_temp.row_of(d jsonb, p_ap uuid) returns jsonb language sql as $f$ select x from jsonb_array_elements(d->'appointments') x where x->>'id' = p_ap::text $f$;
create function pg_temp.holder(p_ap uuid) returns uuid language sql as $f$ select nurse_id from clinic_reception.nursing_holds where appointment_id = p_ap $f$;
create function pg_temp.log_of(p_ap uuid) returns text language sql as $f$ select string_agg(action, ',' order by id) from clinic_reception.nursing_hold_log where appointment_id = p_ap $f$;
create function pg_temp.age(p_ap uuid, p_min int) returns void language sql as $f$ update clinic_reception.nursing_holds set touched_at = clock_timestamp() - make_interval(mins => p_min) where appointment_id = p_ap $f$;

do $$
declare at text := 'fixture'; ws uuid; u uuid[]; a uuid[] := '{}'; g uuid; i int; r jsonb; r2 jsonb; d jsonb; b int; others int; before_others int; t text; f0 text;
  pat uuid := gen_random_uuid(); prov uuid := gen_random_uuid(); svc uuid := gen_random_uuid(); vis uuid := gen_random_uuid(); ord uuid := gen_random_uuid(); ap uuid[] := '{}';
  got constant text := 'استلام المريض'; full_check constant jsonb := '{"status": "recorded", "bp_sys": 120, "bp_dia": 80, "vital_states": {"bp": "measured"}, "chronic_diseases": [], "base_revision": 0, "form_key": "x"}';
  draft constant jsonb := '{"status": "draft", "pulse": 80, "vital_states": {"pulse": "measured"}, "chronic_diseases": [], "base_revision": 0, "form_key": "x"}';
  nm constant text[] := array['ممرضة تجربة أولى', 'ممرضة تجربة ثانية', 'رئيسة تمريض تجربة', 'مديرة تجربة', 'استقبال تجربة', 'طبيبة تجربة']; rl constant text[] := array['nursing', 'nursing', 'head_nursing', 'general_manager', 'reception', 'sono_doctor'];
begin
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  for i in 1 .. 6 loop
    u[i] := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u[i], 'authenticated', 'authenticated', 'hold-' || left(u[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u[i], 'hold-' || left(u[i]::text, 8) || '@invalid.test', nm[i], rl[i], true) returning id into g; a[i] := g;
  end loop;
  -- the patient, the doctor, the service and the bookings: without their triggers, so that no message is prepared and no opening hour stops the run
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pat, ws, 'ZZ-HOLD-' || left(pat::text, 8), 'زمردة تجربة استلام', '', a[5]);
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(y) || jsonb_build_object('id', prov, 'name', 'طبيبة تجربة استلام', 'doctor_key', null, 'department', 'قسم تجربة'))).*
    from clinic_reception.providers y where y.workspace_id = ws order by y.id limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', svc, 'code', 'ZZ-HOLD-' || left(svc::text, 8), 'name', 'خدمة تجربة استلام', 'department', 'قسم تجربة', 'bom', '[]'::jsonb))).*
    from clinic_reception.services y where y.workspace_id = ws order by y.id limit 1;
  for i in 1 .. 9 loop
    g := gen_random_uuid(); ap := ap || g;
    insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (g, ws, pat, prov, svc, (clinic_reception.today() + time '12:00' + make_interval(mins => 20 * i)) at time zone 'Africa/Cairo', (clinic_reception.today() + time '12:15' + make_interval(mins => 20 * i)) at time zone 'Africa/Cairo', 'arrived', a[5]);
  end loop;
  insert into clinic_reception.visits(id, workspace_id, appointment_id, patient_id, opened_by) values (vis, ws, ap[8], pat, a[5]);
  insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by)
    values (ord, ws, vis, svc, prov, 0, jsonb_build_object('name', 'خدمة تجربة استلام', 'department', 'قسم تجربة', 'bom', '[]'::jsonb), a[5]);
  execute 'set local session_replication_role = origin';

  at := '10 take';
  d := pg_temp.say(ws, u[2], 'day', null); before_others := jsonb_array_length(d->'appointments');
  insert into dry(step, ok, actual) values ('10 both nurses see the waiting patients, and nobody holds any', pg_temp.row_of(d, ap[1]) is not null and pg_temp.row_of(pg_temp.say(ws, u[1], 'day', null), ap[9]) is not null and d->'with_others' = '{}' and pg_temp.row_of(d, ap[1])->'held' is null, d->>'error');
  r := pg_temp.say(ws, u[1], 'hold_take', ap[1]); d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('11 the first press takes the patient', coalesce((r->>'held')::boolean, false) and pg_temp.holder(ap[1]) = a[1], r::text);
  insert into dry(step, ok, actual) values ('12 that booking leaves the other nurse''s list at once; only a number is said', pg_temp.row_of(d, ap[1]) is null and jsonb_array_length(d->'appointments') = before_others - 1 and d->'with_others' = '{"general": 1}', d->>'with_others');
  d := pg_temp.say(ws, u[1], 'day', null);
  insert into dry(step, ok, actual) values ('13 the nurse who took keeps the patient in her list, marked hers', coalesce((pg_temp.row_of(d, ap[1])->'held'->>'mine')::boolean, false) and d->'with_others' = '{}', pg_temp.row_of(d, ap[1])->>'held');
  r := pg_temp.say(ws, u[2], 'hold_take', ap[1]);
  insert into dry(step, ok, actual) values ('14 the second press is refused with a clear sentence and no name', coalesce(r->>'hint' = 'nursing_hold' and r->>'error' like 'استلم زميلك%' and r->>'error' not like '%تجربة%', false) and pg_temp.holder(ap[1]) = a[1], r->>'error');
  r := pg_temp.say(ws, u[2], 'prep_set', ap[1], jsonb_build_object('item', got, 'done', true)); r2 := pg_temp.say(ws, u[2], 'triage_save', ap[1], draft); d := pg_temp.say(ws, u[2], 'triage_save', ap[1], full_check);
  insert into dry(step, ok, actual) values ('15 her mark, her draft and her final save are refused too; no check is written', coalesce(r->>'hint' = 'nursing_hold' and r2->>'hint' = 'nursing_hold' and d->>'hint' = 'nursing_hold', false)
    and not exists (select 1 from clinic_reception.visit_triage where appointment_id = ap[1]), d->>'error');
  r := pg_temp.say(ws, u[2], 'hold_find', null, '{"q": "زمردة تجربة"}'); r2 := pg_temp.say(ws, u[2], 'hold_find', null, '{"q": "ز"}');
  insert into dry(step, ok, actual) values ('16 a search by name says the patient is with a colleague; one letter says nothing', jsonb_array_length(r->'found') = 1 and jsonb_array_length(r2->'found') = 0, r->>'error');
  r := pg_temp.say(ws, u[2], 'hold_return', ap[1]); r2 := pg_temp.say(ws, u[2], 'hold_move', ap[1], jsonb_build_object('to', a[2]));
  insert into dry(step, ok, actual) values ('17 she can neither return nor move a colleague''s patient', r ? 'error' and r2 ? 'error' and pg_temp.holder(ap[1]) = a[1], r2->>'error');
  r := pg_temp.say(ws, u[6], 'triage_get', ap[1]);
  insert into dry(step, ok, actual) values ('18 the doctor reads the check as before while a nurse holds the patient', not (r ? 'error'), r->>'error');
  r := pg_temp.say(ws, u[1], 'triage_save', ap[1], full_check); d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('19 her save ends it: everybody sees the patient again, checked', coalesce(r->>'status' = 'recorded', false) and pg_temp.holder(ap[1]) is null and pg_temp.row_of(d, ap[1])->>'triage' = 'recorded' and pg_temp.log_of(ap[1]) = 'take,saved', coalesce(r->>'error', pg_temp.log_of(ap[1])));

  at := '20 the 15 minutes';
  perform pg_temp.say(ws, u[1], 'prep_set', ap[2], jsonb_build_object('item', got, 'done', true)); perform pg_temp.age(ap[2], 14); d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('20 after 14 minutes with nothing saved the patient is still hers', pg_temp.row_of(d, ap[2]) is null, null);
  perform pg_temp.age(ap[2], 16); d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('21 after 15 minutes the patient is back in every list, from the first step', pg_temp.row_of(d, ap[2]) is not null and not (pg_temp.row_of(d, ap[2])->'prep' ? got) and pg_temp.row_of(d, ap[2])->'held' is null, pg_temp.row_of(d, ap[2])->>'prep');
  r := pg_temp.say(ws, u[1], 'triage_save', ap[2], draft);
  insert into dry(step, ok, actual) values ('22 her late save is accepted when nobody took the patient meanwhile', coalesce((r->>'ok')::boolean, false) and pg_temp.holder(ap[2]) = a[1], r->>'error');
  perform pg_temp.age(ap[2], 16); r := pg_temp.say(ws, u[2], 'hold_take', ap[2]); r2 := pg_temp.say(ws, u[1], 'triage_save', ap[2], full_check);
  insert into dry(step, ok, actual) values ('23 … and refused when a colleague took the patient; the draft stays', coalesce((r->>'held')::boolean and r2->>'error' like '%لم يُحفظ ما كتبته%', false) and (select status from clinic_reception.visit_triage where appointment_id = ap[2]) = 'draft', r2->>'error');
  insert into dry(step, ok, actual) values ('24 the log says who and when, the end by time with its own time', pg_temp.log_of(ap[2]) = 'take,expire,take,expire,take' and not exists (select 1 from clinic_reception.nursing_hold_log l where l.appointment_id = ap[2] and l.action = 'expire' and l.at > clock_timestamp()), pg_temp.log_of(ap[2]));

  at := '30 clock-out';   -- the fingerprint answer is replaced for these three rows and put back word for word right after them
  f0 := pg_get_functiondef('clinic_reception.nurse_presence(uuid,date)'::regprocedure);
  perform pg_temp.say(ws, u[1], 'hold_take', ap[3]); d := pg_temp.say(ws, u[2], 'day', null); b := (d->'with_others'->>'general')::int;
  execute format($x$create or replace function clinic_reception.nurse_presence(p_admin uuid, p_day date) returns jsonb language sql stable security definer set search_path = pg_catalog, public as
    $y$ select case when p_admin = %L then jsonb_build_object('state', 'out', 'last_out', %L::timestamptz) else '{"state": "present"}' end $y$ $x$, a[1], clock_timestamp());
  d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('30 the nurse clocks out: her patient is back in the list', b = 1 and pg_temp.row_of(d, ap[3]) is not null, coalesce(b::text, 'none'));
  r := pg_temp.say(ws, u[3], 'hold_move', ap[3], jsonb_build_object('to', a[1]));
  insert into dry(step, ok, actual) values ('31 head nursing cannot move a patient to a nurse who left', coalesce(r->>'error' like '%غير حاضر%', false), r->>'error');
  r := pg_temp.say(ws, u[1], 'hold_take', ap[3]); d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('32 a take after the clock-out counts again', coalesce((r->>'held')::boolean, false) and pg_temp.row_of(d, ap[3]) is null and pg_temp.log_of(ap[3]) = 'take,clocked_out,take', pg_temp.log_of(ap[3]));
  execute f0;
  perform pg_temp.say(ws, u[1], 'hold_return', ap[3]);

  at := '40 an old open page';
  r := pg_temp.say(ws, u[2], 'prep_set', ap[4], jsonb_build_object('item', got, 'done', true)); r2 := pg_temp.say(ws, u[1], 'prep_set', ap[4], jsonb_build_object('item', got, 'done', true));
  insert into dry(step, ok, actual) values ('40 «استلام المريض» from an old page takes, and the colleague''s old page is refused', coalesce((r->>'ok')::boolean and r2->>'hint' = 'nursing_hold', false) and pg_temp.holder(ap[4]) = a[2], coalesce(r->>'error', r2->>'error'));
  perform pg_temp.say(ws, u[2], 'prep_set', ap[4], jsonb_build_object('item', got, 'done', false)); d := pg_temp.say(ws, u[1], 'day', null);
  insert into dry(step, ok, actual) values ('41 undoing it on the old page returns the patient', pg_temp.holder(ap[4]) is null and pg_temp.row_of(d, ap[4]) is not null, pg_temp.log_of(ap[4]));
  r := pg_temp.say(ws, u[2], 'triage_save', ap[4], full_check);
  insert into dry(step, ok, actual) values ('42 a check saved from an old page on a free patient goes through and holds nobody', coalesce((r->>'ok')::boolean, false) and pg_temp.holder(ap[4]) is null, r->>'error');
  r := pg_temp.say(ws, u[1], 'triage_save', ap[5], draft);
  insert into dry(step, ok, actual) values ('43 a draft with no take is a take', coalesce((r->>'ok')::boolean, false) and pg_temp.holder(ap[5]) = a[1], r->>'error');

  at := '50 head nursing and the managers';
  d := pg_temp.say(ws, u[3], 'day', null); r := pg_temp.say(ws, u[4], 'day', null);
  insert into dry(step, ok, actual) values ('50 they see every patient and who has each one', pg_temp.row_of(d, ap[5])->'held'->>'by' = nm[1] and pg_temp.row_of(r, ap[5])->'held'->>'by' = nm[1] and d->'with_others' = '{}', pg_temp.row_of(d, ap[5])->'held'->>'by');
  r := pg_temp.say(ws, u[3], 'triage_save', ap[5], full_check); r2 := pg_temp.say(ws, u[4], 'hold_take', ap[6]);
  insert into dry(step, ok, actual) values ('51 they do not write over a nurse who holds, and a manager who looks takes nobody', coalesce(r->>'hint' = 'nursing_hold' and not (r2->>'held')::boolean, false) and pg_temp.holder(ap[6]) is null, r->>'error');
  r := pg_temp.say(ws, u[3], 'hold_move', ap[5], jsonb_build_object('to', a[2])); d := pg_temp.say(ws, u[1], 'day', null);
  insert into dry(step, ok, actual) values ('52 head nursing moves a patient to a nurse who is here', coalesce((r->>'ok')::boolean, false) and pg_temp.holder(ap[5]) = a[2] and pg_temp.row_of(d, ap[5]) is null, r->>'error');
  r := pg_temp.say(ws, u[4], 'hold_return', ap[5]); d := pg_temp.say(ws, u[1], 'day', null);
  insert into dry(step, ok, actual) values ('53 a manager returns a patient to everybody; the draft stays', coalesce((r->>'ok')::boolean, false) and pg_temp.row_of(d, ap[5])->>'triage' = 'draft' and pg_temp.log_of(ap[5]) = 'take,move,return', coalesce(r->>'error', pg_temp.log_of(ap[5])));
  r := pg_temp.say(ws, u[5], 'hold_take', ap[6]); r2 := pg_temp.say(ws, u[6], 'hold_take', ap[6]);
  insert into dry(step, ok, actual) values ('54 reception and the doctor take nobody', r ? 'error' and r2 ? 'error' and pg_temp.holder(ap[6]) is null, r->>'error');

  at := '60 the end of the visit';
  perform pg_temp.say(ws, u[1], 'hold_take', ap[7]); execute 'set local session_replication_role = replica';
  update clinic_reception.appointments set status = 'completed' where id = ap[7]; execute 'set local session_replication_role = origin';
  d := pg_temp.say(ws, u[2], 'day', null); r := pg_temp.say(ws, u[2], 'hold_take', ap[7]);
  insert into dry(step, ok, actual) values ('60 a finished visit holds nobody', pg_temp.row_of(d, ap[7]) is not null and not coalesce((r->>'held')::boolean, true) and pg_temp.holder(ap[7]) is null, pg_temp.log_of(ap[7]));

  at := '61 supplies';
  r := pg_temp.say(ws, u[1], 'hold_take', ap[8], '{"stage": "supplies"}'); r2 := pg_temp.say(ws, u[2], 'hold_take', ap[8], '{"stage": "supplies"}');
  insert into dry(step, ok, actual) values ('61 the supplies step is taken the same way', coalesce((r->>'held')::boolean and r2->>'hint' = 'nursing_hold', false), coalesce(r->>'error', r2->>'error'));
  -- the service itself is marked done by hand (no money, no stock): only what the patched function calls after it is tried
  perform pg_temp.act_as(u[1]);
  execute 'set local session_replication_role = replica'; update clinic_reception.orders set status = 'completed', completed_at = now() where id = ord; execute 'set local session_replication_role = origin';
  perform clinic_reception.nursing_hold_supplies(vis, clinic_reception.performer_scope(ws)); d := pg_temp.say(ws, u[2], 'day', null);
  insert into dry(step, ok, actual) values ('62 when nothing is left to record the patient is free', pg_temp.holder(ap[8]) is null and pg_temp.row_of(d, ap[8]) is not null and pg_temp.log_of(ap[8]) = 'take,saved', pg_temp.log_of(ap[8]));
  insert into dry(step, ok, actual) select '70 no invoice and no payment came out of it', not exists (select 1 from clinic_reception.invoices where patient_id = pat) and not exists (select 1 from clinic_reception.payments where patient_id = pat), null;
exception when others then
  insert into dry(step, ok, actual) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm);
end;
  execute 'set local session_replication_role = origin';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure);
  e text := pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure); begin
  if md5(d) <> '5669885fc0d70772da63492f49752bbc' or md5(e) <> 'ca294f0a5579857292e729fd3121ee24' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(d, 'clinic_reception.nursing_with_holds(p_workspace', 'public.nursing_before_cost(p_workspace');
  execute replace(e, E'    perform clinic_reception.nursing_hold_supplies(o.visit_id, sc);\n', '');
  if md5(pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure)) <> '4c57bb53b6886778944e4db36b991874'
     or md5(pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure)) <> 'b80906f39edc94780651632899bb9591' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_reception.nursing_hold_supplies(uuid, jsonb);
drop function clinic_reception.nursing_with_holds(uuid, text, jsonb);
drop function clinic_reception.nursing_hold_key(text);
drop function clinic_reception.nursing_day_holds(jsonb, uuid, boolean);
drop function clinic_reception.nursing_hold_put(uuid, uuid, uuid, text);
drop function clinic_reception.nursing_hold_lock(uuid);
drop function clinic_reception.nursing_hold_end(clinic_reception.nursing_holds, text);
drop function clinic_reception.nursing_hold_over(clinic_reception.nursing_holds);
drop table clinic_reception.nursing_hold_log;
drop table clinic_reception.nursing_holds;
-- <<< rollback <<<
insert into dry(step, ok, actual) select '90 after the rollback file: every function as it was', count(*) = 0, count(*) || ' different' from defs d left join pg_proc p on p.oid = d.oid where p.oid is null or d.h <> md5(pg_get_functiondef(d.oid));
insert into dry(step, ok, actual) select '91 … and the new functions and tables are gone', to_regclass('clinic_reception.nursing_holds') is null and to_regclass('clinic_reception.nursing_hold_log') is null
  and not exists (select 1 from pg_proc p where p.pronamespace = 'clinic_reception'::regnamespace and p.proname ~ '^nursing_(hold_|day_holds|with_holds)'), null;
select step, case when ok then 'PASS' else 'FAIL' end result, actual from dry order by coalesce(ok, false), n;
rollback;
