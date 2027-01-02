-- Rollback of 20270104404000_shift_times_from_day: one set of hours per shift again (the ones in force today), for every day, past days too.
-- The kept hours of past days are removed with their table; clinic_people.audit still holds every edit.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_people.attendance_eval_before_day_shifts(date,timestamptz)') is null or md5(pg_get_functiondef('clinic_people.attendance_eval_before_day_shifts(date,timestamptz)'::regprocedure)) <> '0295a0e7c43a975cefc3738106003e6a' then raise exception 'نص الدالة clinic_people.attendance_eval_before_day_shifts على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('clinic_people.swap_first_start(clinic_people.shift_swaps)') is null or md5(pg_get_functiondef('clinic_people.swap_first_start(clinic_people.shift_swaps)'::regprocedure)) <> '2dab9378b6b2c932e3ed7ef5fb16338a' then raise exception 'نص الدالة clinic_people.swap_first_start على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_shift_swaps_list()') is null or md5(pg_get_functiondef('public.hr_shift_swaps_list()'::regprocedure)) <> 'f385c4b110bcd2b7cff16857be5fd639' then raise exception 'نص الدالة public.hr_shift_swaps_list على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_shifts_workspace()') is null or md5(pg_get_functiondef('public.hr_shifts_workspace()'::regprocedure)) <> 'e74201d5c75b6c6ee5ff62fc8551ada5' then raise exception 'نص الدالة public.hr_shifts_workspace على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_shifts_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_shifts_command(text,jsonb)'::regprocedure)) <> 'ca26e12de9f5d1b583c9084d1f9bf88b' then raise exception 'نص الدالة public.hr_shifts_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
update clinic_people.shift_templates t set start_time = d.start_time, end_time = d.end_time, grace_minutes = d.grace_minutes
  from clinic_people.shift_templates_on((now() at time zone 'Africa/Cairo')::date) d where d.id = t.id and row(d.start_time, d.end_time, d.grace_minutes) is distinct from row(t.start_time, t.end_time, t.grace_minutes);
-- grant-decision: clinic_people.attendance_eval_before_day_shifts
-- grant-decision: clinic_people.swap_first_start
-- grant-decision: public.hr_shift_swaps_list
-- grant-decision: public.hr_shifts_workspace
-- grant-decision: public.hr_shifts_command
CREATE OR REPLACE FUNCTION clinic_people.attendance_eval_before_day_shifts(p_day date, p_now timestamp with time zone DEFAULT now())
 RETURNS TABLE(person_id uuid, template_id uuid, template_name text, color text, grace integer, exp_start timestamp with time zone, exp_end timestamp with time zone, device_user_id integer, first_in timestamp with time zone, status text, late_min integer, since_start integer, excused boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  with wk as (
    select distinct on (ps.person_id) ps.person_id, ps.template_id
    from clinic_people.person_shifts ps
    join clinic_people.people p on p.id = ps.person_id and p.status <> 'ended' and p.kind <> 'doctor'
    where ps.dow = extract(dow from p_day)::int and ps.valid_from <= p_day and (ps.valid_to is null or ps.valid_to >= p_day)
    order by ps.person_id, ps.valid_from desc, ps.id desc),
  ov as (
    select o.person_id, o.template_id
    from clinic_people.shift_overrides o
    join clinic_people.people p on p.id = o.person_id and p.status <> 'ended' and p.kind <> 'doctor'
    where o.day = p_day and o.active),
  pat as (
    select coalesce(ov.person_id, wk.person_id) as person_id,
      (ov.person_id is not null and ov.template_id is null) as swap_off,
      case when ov.person_id is null then wk.template_id
           when ov.template_id is null then wk.template_id      -- off by swap: keep his usual times for display
           else ov.template_id end as template_id
    from wk full join ov on ov.person_id = wk.person_id),
  sched as (
    select pat.person_id, pat.swap_off, t.id as template_id,
      case when pat.swap_off then 'إجازة بتبديل' else t.name end as template_name, t.color, t.grace_minutes as grace,
      ((p_day + t.start_time) at time zone 'Africa/Cairo') as exp_start,
      ((p_day + t.end_time + case when t.end_time <= t.start_time then interval '1 day' else interval '0' end) at time zone 'Africa/Cairo') as exp_end
    from pat join clinic_people.shift_templates t on t.id = pat.template_id),
  joined as (
    select s.*, m.device_user_id,
      (select min(d.ts) from clinic_people.device_punches d
        where d.device_id = m.device_id and d.device_user_id = m.device_user_id and d.punch in (0, 3, 4)
          and d.ts between s.exp_start - interval '3 hours' and s.exp_end) as first_in
    from sched s left join clinic_people.device_user_map m on m.person_id = s.person_id),
  lv as (
    select r.person_id, bool_or(r.kind = 'leave') as leave, bool_or(r.kind = 'permission') as perm
    from clinic_people.requests r
    where r.status = 'approved' and r.kind in ('leave', 'permission') and p_day between r.from_date and r.to_date
    group by r.person_id)
  select j.person_id, j.template_id, j.template_name, j.color, j.grace, j.exp_start, j.exp_end, j.device_user_id, j.first_in,
    case
      when j.swap_off then 'leave'
      when coalesce(lv.leave, false) then 'leave'
      when j.device_user_id is null then 'unmapped'
      when j.first_in is not null then case when j.first_in > j.exp_start + make_interval(mins => j.grace) then 'late' else 'on_time' end
      when p_now < j.exp_start then 'upcoming'
      when p_now <= j.exp_start + make_interval(mins => j.grace) then 'waiting'
      else 'absent' end,
    case when not j.swap_off and j.first_in is not null and j.first_in > j.exp_start then floor(extract(epoch from (j.first_in - j.exp_start)) / 60)::integer else 0 end,
    case when p_now > j.exp_start then floor(extract(epoch from (p_now - j.exp_start)) / 60)::integer else null end,
    coalesce(lv.perm, false)
  from joined j left join lv on lv.person_id = j.person_id
$function$;
CREATE OR REPLACE FUNCTION clinic_people.swap_first_start(s clinic_people.shift_swaps)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select min((x.day + t.start_time) at time zone 'Africa/Cairo')
  from (select p.person_id, p.day, p.template_id as tid from clinic_people.swap_plan(s) p
        union all select p.person_id, p.day, (clinic_people.weekly_slot(p.person_id, p.day)).template_id from clinic_people.swap_plan(s) p) x
  join clinic_people.shift_templates t on t.id = x.tid
$function$;
CREATE OR REPLACE FUNCTION public.hr_shift_swaps_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); hr boolean := clinic_people.manage(); mine uuid; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  select id into mine from clinic_people.people where admin_id = me;
  return jsonb_build_object('can_manage', hr, 'me', me, 'my_person_id', mine, 'today', today,
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'full_name', p.full_name, 'code', p.code, 'department', p.department) order by p.full_name), '[]'::jsonb)
       from clinic_people.people p where p.status <> 'ended' and p.kind <> 'doctor' and exists (select 1 from clinic_people.person_shifts s where s.person_id = p.id)),
    'swaps', (select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object(
        'requester_name', r.full_name, 'partner_name', q.full_name, 'partner_admin', q.admin_id, 'requester_admin', r.admin_id,
        'plan', (select coalesce(jsonb_agg(jsonb_build_object('person_id', o.person_id, 'day', o.day, 'off', o.template_id is null,
                   'shift', (select t.name || ' ' || to_char(t.start_time, 'HH24:MI') || '–' || to_char(t.end_time, 'HH24:MI') from clinic_people.shift_templates t where t.id = o.template_id))
                   order by o.day), '[]'::jsonb) from clinic_people.shift_overrides o where o.swap_id = x.id))
        order by x.created_at desc), '[]'::jsonb)
       from clinic_people.shift_swaps x join clinic_people.people r on r.id = x.requester_id left join clinic_people.people q on q.id = x.partner_id
       where hr or r.admin_id = me or q.admin_id = me),
    'credits', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'person_id', c.person_id, 'full_name', p.full_name, 'earned_day', c.earned_day,
        'expires_on', c.expires_on, 'state', case when c.voided then 'voided' when c.used_swap_id is not null then 'used' when c.expires_on < today then 'expired' else 'available' end)
        order by c.expires_on), '[]'::jsonb)
       from clinic_people.shift_credits c join clinic_people.people p on p.id = c.person_id where hr or p.admin_id = me));
end $function$;
CREATE OR REPLACE FUNCTION public.hr_shifts_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'تحتاج إدارة الموارد البشرية'; end if;
  return jsonb_build_object(
    'can_manage', true,
    'today', (now() at time zone 'Africa/Cairo')::date,
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'start_time', to_char(t.start_time, 'HH24:MI'), 'end_time', to_char(t.end_time, 'HH24:MI'),
        'grace_minutes', t.grace_minutes, 'color', t.color, 'active', t.active, 'overnight', t.end_time <= t.start_time) order by t.start_time, t.name), '[]'::jsonb) from clinic_people.shift_templates t),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'code', p.code, 'full_name', p.full_name, 'department', p.department, 'job_title', p.job_title,
        'since', cur.since, 'days', coalesce(cur.days, '{}'::jsonb), 'flex', exists (select 1 from clinic_people.flex_links fl where fl.person_id = p.id and (fl.valid_to is null or fl.valid_to >= (now() at time zone 'Africa/Cairo')::date))) order by p.department nulls last, p.full_name), '[]'::jsonb)
      from clinic_people.people p
      left join lateral (
        select max(x.valid_from) as since, jsonb_object_agg(x.dow::text, x.template_id) as days
        from (select distinct on (ps.dow) ps.dow, ps.template_id, ps.valid_from from clinic_people.person_shifts ps
              where ps.person_id = p.id and ps.valid_from <= (now() at time zone 'Africa/Cairo')::date and (ps.valid_to is null or ps.valid_to >= (now() at time zone 'Africa/Cairo')::date)
              order by ps.dow, ps.valid_from desc, ps.id desc) x) cur on true
      where p.status <> 'ended' and p.kind <> 'doctor'));
end $function$;
CREATE OR REPLACE FUNCTION public.hr_shifts_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); tid uuid; pid uuid; today date := (now() at time zone 'Africa/Cairo')::date; from_d date; k text; v text; nm text; st time; en time; gr integer; colr text;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'تحتاج إدارة الموارد البشرية'; end if;
  if jsonb_typeof(p_payload) <> 'object' then raise exception 'بيانات غير صالحة'; end if;
  perform pg_advisory_xact_lock(712261113);
  if p_action = 'template_save' then
    nm := trim(coalesce(p_payload->>'name', ''));
    if length(nm) < 2 or length(nm) > 40 then raise exception 'اكتب اسم الوردية (2 إلى 40 حرفًا)'; end if;
    begin st := (p_payload->>'start_time')::time; en := (p_payload->>'end_time')::time; exception when others then raise exception 'راجع وقت البداية والنهاية'; end;
    if st is null or en is null or st = en then raise exception 'وقت البداية والنهاية لازم يختلفوا'; end if;
    gr := coalesce(nullif(p_payload->>'grace_minutes', '')::integer, 10);
    if gr < 0 or gr > 120 then raise exception 'السماح من 0 إلى 120 دقيقة'; end if;
    colr := coalesce(nullif(p_payload->>'color', ''), '#0F369D');
    if colr !~ '^#[0-9A-Fa-f]{6}$' then raise exception 'لون غير صالح'; end if;
    tid := nullif(p_payload->>'id', '')::uuid;
    if tid is null then
      insert into clinic_people.shift_templates(name, start_time, end_time, grace_minutes, color, created_by) values (nm, st, en, gr, colr, me) returning id into tid;
    else
      update clinic_people.shift_templates set name = nm, start_time = st, end_time = en, grace_minutes = gr, color = colr,
        active = coalesce((p_payload->>'active')::boolean, active) where id = tid;
      if not found then raise exception 'الوردية غير موجودة'; end if;
    end if;
    insert into clinic_people.audit(actor_id, action, record_id, after_data) values (me, 'shift_template', tid, p_payload);
    return tid;
  elsif p_action = 'schedule_save' then
    pid := (p_payload->>'person_id')::uuid;
    if not exists (select 1 from clinic_people.people where id = pid and status <> 'ended' and kind <> 'doctor') then raise exception 'اختر موظفًا إداريًا مستمرًا'; end if;
    from_d := coalesce(nullif(p_payload->>'valid_from', '')::date, today);
    if from_d < today - 31 then raise exception 'لا يمكن تعديل جدول أقدم من 31 يومًا'; end if;
    if jsonb_typeof(p_payload->'days') <> 'object' then raise exception 'راجع أيام الأسبوع'; end if;
    for k in select g::text from generate_series(0, 6) g loop
      if not (p_payload->'days' ? k) then raise exception 'يجب تحديد كل أيام الأسبوع (الراحة = فارغ)'; end if;
      v := nullif(p_payload->'days'->>k, '');
      if v is not null and not exists (select 1 from clinic_people.shift_templates where id = v::uuid and active) then raise exception 'وردية غير موجودة أو متوقفة'; end if;
    end loop;
    update clinic_people.person_shifts set valid_to = from_d - 1 where person_id = pid and valid_from < from_d and (valid_to is null or valid_to >= from_d);
    delete from clinic_people.person_shifts where person_id = pid and valid_from >= from_d;
    for k in select g::text from generate_series(0, 6) g loop
      insert into clinic_people.person_shifts(person_id, dow, template_id, valid_from, created_by) values (pid, k::smallint, nullif(p_payload->'days'->>k, '')::uuid, from_d, me);
    end loop;
    insert into clinic_people.audit(actor_id, action, record_id, after_data) values (me, 'shift_schedule', pid, p_payload);
    return pid;
  else raise exception 'إجراء غير متاح';
  end if;
end $function$;
drop function clinic_people.shift_templates_on(date);
drop table clinic_people.shift_template_past;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
