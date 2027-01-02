-- «تشغيل اليوم — التمريض»: one nurse per patient (owner 2027-01-01: «وأول ما ممرض يستلم مريض يختفي من عند البقية عشان محدش يفتح مريض مرتين»).
-- Before: «استلام المريض» was only a mark of the prep list. Nobody held the patient: he stayed in every nurse's list and two nurses could open the same check.
-- Now: a nurse who receives a patient, opens his check or opens his supplies HOLDS him (action hold_take, one winner when two press together):
--   · 'day' leaves him out of the other nurses' list on the server and says only how many are with colleagues («with_others», per section, no names);
--     hold_find answers a typed name or file number; the holder gets held.mine; head nursing and the managers get every row with who holds it.
--   · prep_set, triage_save (a draft too) and hold_take of another nurse are refused while he is held (hint nursing_hold).
--   · the hold ends: on «حفظ وإبلاغ الدكتور»; on hold_return; when the supplies of her sections are saved; and, worked out on read with no timer
--     (nursing_hold_over): 15 minutes with nothing saved, the visit ended or was cancelled, or she punched out after her last touch.
--     A late save is accepted when nobody else took him. Head nursing and the managers may return him or move him to a present nurse (hold_move).
--   · an old open page still sends prep_set «استلام المريض»: here it is a take. A draft saved without a take is a take too.
--   · every take / return / move / end is written in nursing_hold_log (who, when). An end by time is written when the next action meets it, with its own time.
-- Unchanged: who may use the screen, what a doctor reads or does (never blocked), the merge of two saves (20261231950000, second line of defence),
--   the check's rules, «تنفيذ وتسجيل المستلزمات» (the server already refuses one service twice), money, signatures, grants, search_path. No old row is changed.
-- Where: public.nursing_before_doctor_scope calls clinic_reception.nursing_with_holds instead of public.nursing_before_cost (one word), and
--   public.clinic_reception_performer tells the hold after a service was recorded (one line). Both are md5 checked; nursing_before_cost and
--   nursing_before_vitals are not touched, so 20270101100000 (no empty check) applies before or after this file.
-- Rollback: supabase/rollbacks/20261231990000_nurse_holds_patient.rollback.sql — test: tests/nurse-holds-patient-sql.cjs
begin;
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
notify pgrst, 'reload schema';
commit;
