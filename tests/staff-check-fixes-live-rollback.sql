-- LIVE dry-run of the staff files of the full check: 20270104400000 (switches, all off), 402000 (salary), 404000 (shift hours), 406000 (hidden amounts),
-- 408000 (leaver's file), 410000 (leave), and their rollbacks. ONE transaction ending in ROLLBACK: nothing is kept. Invented people only.
-- Real rows are only counted or compared; no name and no amount of theirs is printed. Run BEFORE any of the six is applied. Expected: 19 rows, all PASS.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _v(k text primary key, v uuid) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ select v from _v where k = p $f$;
create function pg_temp.say(p_step text, p_ok boolean, p_detail text default '') returns void language sql as $f$ insert into _r(step, ok, detail) values (p_step, coalesce(p_ok, false), left(p_detail, 300)) $f$;
-- one call as an invented person: the answer, or {"_error": "..."}
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; u text := pg_temp.v('u.' || p_who)::text; begin
  perform set_config('ssmpd.ro', '', true), set_config('ssmpd.ro_ws', '', true), set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true), set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 200)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claim.role', '', true);
  return coalesce(v, '{}'::jsonb); end $f$;
create function pg_temp.defs() returns table(sig text, d text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and n.nspname in ('public', 'clinic_people', 'clinic_finance') and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e') $f$;
create temp table _defs on commit drop as select * from pg_temp.defs();
-- the number of rows of every table of the staff and of the finance, before and after the files (counts only)
create function pg_temp.rows_() returns table(t text, c bigint) language plpgsql as $f$ declare x record; begin
  for x in select c.oid::regclass::text n from pg_class c join pg_namespace s on s.oid = c.relnamespace where c.relkind = 'r' and s.nspname in ('clinic_people', 'clinic_finance') and c.relname <> 'shift_template_past' and c.relname !~ '(saved|bak|backup)' loop
    t := x.n; execute 'select count(*) from ' || x.n into c; return next; end loop; end $f$;
create temp table _rows on commit drop as select * from pg_temp.rows_();
create temp table _att on commit drop as select g::date d, e.* from generate_series(current_date - 31, current_date, interval '1 day') g, lateral clinic_people.attendance_eval_before_day_shifts(g::date, date_trunc('day', now())) e;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('public.staff_rule_switches') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create table public.staff_rule_switches(
  id boolean primary key default true check (id),
  leave_cancel_whole boolean not null default false,
  request_withdraw boolean not null default false,
  leaver_collect_first boolean not null default false,
  leaver_lock_by_hr boolean not null default false,
  shift_past_days integer not null default 0 check (shift_past_days between 0 and 31),
  no_past_schedule boolean not null default false);
insert into public.staff_rule_switches default values;
alter table public.staff_rule_switches enable row level security;
revoke all on public.staff_rule_switches from public, anon, authenticated;
create function public.staff_rules() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select to_jsonb(s) - 'id' from public.staff_rule_switches s
$$;
revoke all on function public.staff_rules() from public, anon;
grant execute on function public.staff_rules() to authenticated;
-- grant-decision: public.staff_rules
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_people.payroll_before_flex_shifts(uuid,date)') is null or md5(pg_get_functiondef('clinic_people.payroll_before_flex_shifts(uuid,date)'::regprocedure)) <> '3bb95d8c15d5d6c5589c24670f367f70' then raise exception 'نص الدالة clinic_people.payroll_before_flex_shifts على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: clinic_people.payroll_before_flex_shifts
CREATE OR REPLACE FUNCTION clinic_people.payroll_before_flex_shifts(p_person uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare b jsonb; rate numeric; raw numeric; counted numeric; pay_on boolean; dt date; new_allow numeric; base numeric; old_ded numeric; gross numeric; ded numeric;
begin
  b := clinic_people.payroll_before_overtime_control(p_person, p_month);
  dt := (b->>'month')::date;
  select coalesce(r.overtime_hour, 0) into rate from clinic_people.pay_rules r where r.id = (b->>'rule_id')::uuid;
  raw := coalesce((b->>'overtime_hours')::numeric, 0);
  counted := round(clinic_people.overtime_counted_hours(p_person, dt, (dt + interval '1 month' - interval '1 day')::date), 2);
  select pay_enabled into pay_on from clinic_people.overtime_settings where id;
  new_allow := round(coalesce((b->>'bonus')::numeric, 0) + coalesce((b->>'commission')::numeric, 0) + case when pay_on then counted * coalesce(rate, 0) else 0 end, 2);
  base := coalesce((b->>'base')::numeric, 0);
  old_ded := coalesce((b->>'salary_deduction')::numeric, 0);
  gross := base + new_allow;
  ded := least(old_ded, gross);
  return b || jsonb_build_object('overtime_hours_recorded', raw, 'overtime_hours', counted, 'overtime_pay_enabled', coalesce(pay_on, false),
    'overtime_pay', case when pay_on then round(counted * coalesce(rate, 0), 2) else 0 end,
    'allowance', new_allow, 'salary_deduction', ded, 'pre_tax_net', gross - ded);
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_people.attendance_eval_before_day_shifts(date,timestamptz)') is null or md5(pg_get_functiondef('clinic_people.attendance_eval_before_day_shifts(date,timestamptz)'::regprocedure)) <> 'c4bf974dee34ceb4ce7a277f228ac242' then raise exception 'نص الدالة clinic_people.attendance_eval_before_day_shifts على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('clinic_people.swap_first_start(clinic_people.shift_swaps)') is null or md5(pg_get_functiondef('clinic_people.swap_first_start(clinic_people.shift_swaps)'::regprocedure)) <> '40c8f09a74d69cde3ac4fee378187996' then raise exception 'نص الدالة clinic_people.swap_first_start على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_shift_swaps_list()') is null or md5(pg_get_functiondef('public.hr_shift_swaps_list()'::regprocedure)) <> '12cb5d2274b75e54ab0ee4c518800d12' then raise exception 'نص الدالة public.hr_shift_swaps_list على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_shifts_workspace()') is null or md5(pg_get_functiondef('public.hr_shifts_workspace()'::regprocedure)) <> 'be48df21fa794525708dabad5e8201a8' then raise exception 'نص الدالة public.hr_shifts_workspace على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_shifts_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_shifts_command(text,jsonb)'::regprocedure)) <> '90d7b57c8d9fe9255afcc2daf02d6ad8' then raise exception 'نص الدالة public.hr_shifts_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
create table clinic_people.shift_template_past(
  template_id uuid not null references clinic_people.shift_templates(id),
  valid_to date not null,                 -- the last day these hours were in force
  start_time time not null, end_time time not null, grace_minutes integer not null,
  created_by uuid references public.admins(id), created_at timestamptz not null default now(),
  primary key (template_id, valid_to));
alter table clinic_people.shift_template_past enable row level security;
revoke all on clinic_people.shift_template_past from public, anon, authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;

-- the shifts with the hours that are (or were, or will be) in force on one day
create function clinic_people.shift_templates_on(p_day date) returns setof clinic_people.shift_templates
language sql stable security definer set search_path = pg_catalog, public as $$
  select t.id, t.name, coalesce(h.start_time, t.start_time), coalesce(h.end_time, t.end_time), coalesce(h.grace_minutes, t.grace_minutes), t.color, t.active, t.created_by, t.created_at
    from clinic_people.shift_templates t
    left join lateral (select p.* from clinic_people.shift_template_past p where p.template_id = t.id and p.valid_to >= p_day order by p.valid_to limit 1) h on true
$$;
revoke all on function clinic_people.shift_templates_on(date) from public, anon, authenticated;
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
    from pat join clinic_people.shift_templates_on(p_day) t on t.id = pat.template_id),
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
  cross join lateral clinic_people.shift_templates_on(x.day) t where t.id = x.tid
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
                   'shift', (select t.name || ' ' || to_char(t.start_time, 'HH24:MI') || '–' || to_char(t.end_time, 'HH24:MI') from clinic_people.shift_templates_on(o.day) t where t.id = o.template_id))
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
    'today', (now() at time zone 'Africa/Cairo')::date, 'past_days', public.staff_rules()->'shift_past_days',
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'start_time', to_char(t.start_time, 'HH24:MI'), 'end_time', to_char(t.end_time, 'HH24:MI'),
        'grace_minutes', t.grace_minutes, 'color', t.color, 'active', t.active, 'overnight', t.end_time <= t.start_time,
        'next', (select jsonb_build_object('from', h.valid_to + 1, 'start_time', to_char(l.start_time, 'HH24:MI'), 'end_time', to_char(l.end_time, 'HH24:MI'), 'grace_minutes', l.grace_minutes)
                   from clinic_people.shift_template_past h join clinic_people.shift_templates l on l.id = h.template_id
                  where h.template_id = t.id and h.valid_to >= (now() at time zone 'Africa/Cairo')::date)) order by t.start_time, t.name), '[]'::jsonb) from clinic_people.shift_templates_on((now() at time zone 'Africa/Cairo')::date) t),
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
declare me uuid := public.my_admin_id(); tid uuid; pid uuid; today date := (now() at time zone 'Africa/Cairo')::date; from_d date; k text; v text; nm text; st time; en time; gr integer; colr text; cur record; lst record; keep_to date; back_days integer;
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
      update clinic_people.shift_templates set name = nm, color = colr, active = coalesce((p_payload->>'active')::boolean, active) where id = tid
        returning start_time, end_time, grace_minutes into lst;
      if not found then raise exception 'الوردية غير موجودة'; end if;
      select t.start_time, t.end_time, t.grace_minutes into cur from clinic_people.shift_templates_on(today) t where t.id = tid;
      from_d := nullif(p_payload->>'valid_from', '')::date;
      -- new hours: named with a first day, or different from both the ones in force and the ones already waiting to start
      if from_d is not null or (row(st, en, gr) is distinct from row(cur.start_time, cur.end_time, cur.grace_minutes)
                                and row(st, en, gr) is distinct from row(lst.start_time, lst.end_time, lst.grace_minutes)) then
        from_d := coalesce(from_d, today);
        back_days := (public.staff_rules()->>'shift_past_days')::integer;
        if from_d < today - back_days then
          if back_days = 0 then raise exception 'المواعيد الجديدة تبدأ من اليوم أو بعده'; end if;
          raise exception 'لا يمكن أن تبدأ المواعيد الجديدة قبل أكثر من % يوم', back_days;
        end if;
        if from_d > today + 366 then raise exception 'راجع تاريخ «يسري من»'; end if;
        keep_to := least(today, from_d - 1);
        select t.start_time, t.end_time, t.grace_minutes into cur from clinic_people.shift_templates_on(keep_to) t where t.id = tid;
        delete from clinic_people.shift_template_past where template_id = tid and valid_to >= keep_to;
        if row(st, en, gr) is distinct from row(cur.start_time, cur.end_time, cur.grace_minutes) then
          insert into clinic_people.shift_template_past(template_id, valid_to, start_time, end_time, grace_minutes, created_by)
            values (tid, from_d - 1, cur.start_time, cur.end_time, cur.grace_minutes, me);
        end if;
        update clinic_people.shift_templates set start_time = st, end_time = en, grace_minutes = gr where id = tid;
      end if;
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
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.money_strip_keys(jsonb,text)') is null or md5(pg_get_functiondef('public.money_strip_keys(jsonb,text)'::regprocedure)) <> 'f0b1abaf1ca3c6594b568f798901a6b7' then raise exception 'نص الدالة public.money_strip_keys على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_insurance_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_insurance_command(text,jsonb)'::regprocedure)) <> 'ca41a633ee4c821d1df1653c05f8304d' then raise exception 'نص الدالة public.hr_insurance_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_custody_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_custody_command(text,jsonb)'::regprocedure)) <> '99762289773d21d9457093f4fe154762' then raise exception 'نص الدالة public.hr_custody_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_tax_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_tax_command(text,jsonb)'::regprocedure)) <> '670665aec3e22ec0838f8ce2839da990' then raise exception 'نص الدالة public.hr_tax_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.money_strip_keys
-- grant-decision: public.hr_insurance_command
-- grant-decision: public.hr_custody_command
-- grant-decision: public.hr_tax_command
CREATE OR REPLACE FUNCTION public.money_strip_keys(j jsonb, p_pat text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, public.money_strip_keys(e.value, p_pat)) from jsonb_each(j) e
      where not (e.key ~* p_pat and e.key <> 'leave_balance'  -- days, not money
                 and e.key !~* '(^|_)(days?|hours?|minutes?|months?|count|counts|percent|pct|no|number|id|date|at|qty|quantity|units?)($|_)'
                 and (jsonb_typeof(e.value) = 'number' or (jsonb_typeof(e.value) = 'string' and e.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$')))), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(public.money_strip_keys(a.v, p_pat) order by a.n) from jsonb_array_elements(j) with ordinality a(v, n)), '[]'::jsonb)
    else j end
$function$;
CREATE OR REPLACE FUNCTION public.hr_insurance_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  e clinic_people.insurance_enrollments%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid;
  rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  pid uuid := nullif(p_payload->>'person_id', '')::uuid;
  nt text := trim(coalesce(p_payload->>'note', ''));
  ded numeric; share numeric; d date; dl date;
  prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل التأمينات لإدارة الموارد البشرية'; end if;
  if p_action not in ('create', 'update', 'stop') then raise exception 'إجراء غير متاح'; end if;

  if p_action = 'create' then
    if rid is not null then select id into v from clinic_people.insurance_enrollments where request_id = rid; if found then return v; end if; end if;
    if not exists(select 1 from clinic_people.people where id = pid and status <> 'ended') then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if coalesce(p_payload->>'insurance_type', '') not in ('social', 'medical') then raise exception 'اختر نوع التأمين'; end if;
    ded := coalesce(nullif(p_payload->>'employee_deduction', '')::numeric, 0); share := coalesce(nullif(p_payload->>'center_share', '')::numeric, 0);
    if ded < 0 or share < 0 or ded >= 100000000 or share >= 100000000 or ded::text in ('NaN', 'Infinity') or share::text in ('NaN', 'Infinity') or ded <> round(ded, 2) or share <> round(share, 2) then raise exception 'راجع قيمة الاستقطاع وحصة المركز'; end if;
    d := nullif(p_payload->>'started_on', '')::date; if d is null then raise exception 'اكتب تاريخ بدء الاشتراك'; end if;
    if exists(select 1 from clinic_people.insurance_enrollments where person_id = pid and insurance_type = p_payload->>'insurance_type' and status = 'active') then raise exception 'للموظف اشتراك قائم من نفس النوع؛ أوقفه أولًا'; end if;
    if exists(select 1 from clinic_people.insurance_enrollments x where x.person_id = pid and x.insurance_type = p_payload->>'insurance_type' and x.stopped_on >= d) then raise exception 'يتداخل مع اشتراك سابق من نفس النوع'; end if;
    insert into clinic_people.insurance_enrollments(request_id, person_id, insurance_type, insurance_number, employee_deduction, center_share, started_on, note, created_by)
      values (rid, pid, p_payload->>'insurance_type', trim(coalesce(p_payload->>'insurance_number', '')), ded, share, d, nt, me) returning id, to_jsonb(insurance_enrollments.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'insurance_create', v, null, afterj);
    return v;
  end if;

  if v is null then raise exception 'اختر الاشتراك'; end if;
  select * into e from clinic_people.insurance_enrollments where id = v for update;
  if not found then raise exception 'الاشتراك غير موجود'; end if;
  if e.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الاشتراك تغير؛ أعد تحميله قبل الحفظ'; end if;
  prior := to_jsonb(e);

  if p_action = 'update' then
    dl := nullif(p_payload->>'notification_deadline', '')::date;
    if e.status = 'stopped' then
      -- a stopped enrollment keeps its amounts (they are history); only the notification details may be completed
      update clinic_people.insurance_enrollments set stop_reference = coalesce(p_payload->>'stop_reference', stop_reference), notification_deadline = dl,
        insurance_number = trim(coalesce(p_payload->>'insurance_number', insurance_number)), note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
    else
      -- an amount that is not sent is not changed; an account the amounts are hidden from cannot know it is writing 0 over one
      ded := coalesce(nullif(p_payload->>'employee_deduction', '')::numeric, e.employee_deduction); share := coalesce(nullif(p_payload->>'center_share', '')::numeric, e.center_share);
      if ded = 0 and e.employee_deduction <> 0 and public.money_scope() <> 'all' then raise exception 'استقطاع الموظف مخفي عن حسابك، فمش هيتكتب 0 مكانه. حدّث الصفحة وسيب الخانة فاضية علشان يفضل زي ما هو'; end if;
      if ded < 0 or share < 0 or ded >= 100000000 or share >= 100000000 or ded::text in ('NaN', 'Infinity') or share::text in ('NaN', 'Infinity') or ded <> round(ded, 2) or share <> round(share, 2) then raise exception 'راجع قيمة الاستقطاع وحصة المركز'; end if;
      if (ded is distinct from e.employee_deduction or share is distinct from e.center_share) and length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب تغيير المبلغ'; end if;
      update clinic_people.insurance_enrollments set insurance_number = trim(coalesce(p_payload->>'insurance_number', insurance_number)), employee_deduction = ded, center_share = share,
        note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
    end if;
  else -- stop
    if e.status <> 'active' then raise exception 'الاشتراك موقوف بالفعل'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d < e.started_on then raise exception 'تاريخ الإيقاف قبل تاريخ البدء'; end if;
    if d > today + 31 then raise exception 'تاريخ الإيقاف بعيد جدًا عن اليوم'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = d, stop_reference = trim(coalesce(p_payload->>'stop_reference', '')),
      notification_deadline = nullif(p_payload->>'notification_deadline', '')::date, note = coalesce(nullif(nt, ''), note), revision = revision + 1, updated_at = now() where id = v;
  end if;
  select to_jsonb(x) into afterj from clinic_people.insurance_enrollments x where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'insurance_' || p_action, v, prior, afterj);
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_custody_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  it clinic_people.custody_items%rowtype;
  hp clinic_people.people%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid;
  hid uuid := nullif(p_payload->>'holder_id', '')::uuid;
  rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  act text := p_action;
  nt text := trim(coalesce(p_payload->>'note', ''));
  d date;
  val numeric;
  prior jsonb;
  afterj jsonb;
  mv_from uuid;
  mv_to uuid;
  mv_date date;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل العهد لإدارة الموارد البشرية'; end if;
  if act not in ('create', 'issue', 'transfer', 'return', 'lost', 'damaged', 'update') then raise exception 'إجراء غير متاح'; end if;

  if act = 'create' then
    if rid is not null then select id into v from clinic_people.custody_items where request_id = rid; if found then return v; end if; end if;
    if length(trim(coalesce(p_payload->>'item_name', ''))) < 2 then raise exception 'اكتب اسم البند'; end if;
    val := coalesce(nullif(p_payload->>'value', '')::numeric, 0);
    if val < 0 or val >= 100000000 or val::text in ('NaN', 'Infinity') then raise exception 'راجع قيمة العهدة'; end if;
    insert into clinic_people.custody_items(request_id, item_name, category, description, serial_ref, value, note, created_by)
      values (rid, trim(p_payload->>'item_name'), coalesce(nullif(p_payload->>'category', ''), 'other'), coalesce(p_payload->>'description', ''), coalesce(p_payload->>'serial_ref', ''), val, coalesce(p_payload->>'note', ''), me)
      returning * into it;
    v := it.id;
    insert into clinic_people.custody_movements(item_id, action, on_date, note, actor_id) values (v, 'create', today, nt, me);
    if hid is null then
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'custody_create', v, null, to_jsonb(it));
      return v;
    end if;
    -- created together with its first holder: continue as an issue
    act := 'issue';
    prior := to_jsonb(it);
  else
    if v is null then raise exception 'اختر البند'; end if;
    select * into it from clinic_people.custody_items where id = v for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if it.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'البند تغير؛ أعد تحميله قبل الحفظ'; end if;
    prior := to_jsonb(it);
  end if;

  if act = 'issue' or act = 'transfer' then
    if act = 'issue' and it.status <> 'in_store' then raise exception 'البند ليس في المخزن؛ استخدم التحويل أو الإرجاع'; end if;
    if act = 'transfer' and it.status <> 'with_holder' then raise exception 'التحويل من عهدة قائمة فقط'; end if;
    select * into hp from clinic_people.people where id = hid;
    if not found or hp.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if hid is not distinct from it.holder_id then raise exception 'البند عند نفس الشخص بالفعل'; end if;
    d := coalesce(nullif(p_payload->>'issued_on', '')::date, today);
    if d > today then raise exception 'تاريخ التسليم لا يكون في المستقبل'; end if;
    mv_from := it.holder_id; mv_to := hid; mv_date := d;
    update clinic_people.custody_items set status = 'with_holder', holder_id = hid, came_from_id = it.holder_id,
      came_from_note = case when it.holder_id is null then coalesce(nullif(trim(p_payload->>'came_from_note'), ''), 'المخزن') else '' end,
      issued_on = d, returned_on = null, revision = revision + 1, updated_at = now() where id = v;
  elsif act = 'return' then
    if it.status = 'in_store' then raise exception 'البند في المخزن بالفعل'; end if;
    d := coalesce(nullif(p_payload->>'returned_on', '')::date, today);
    if d > today then raise exception 'تاريخ الإرجاع لا يكون في المستقبل'; end if;
    if it.issued_on is not null and d < it.issued_on then raise exception 'تاريخ الإرجاع قبل تاريخ التسليم'; end if;
    mv_from := it.holder_id; mv_to := null; mv_date := d;
    update clinic_people.custody_items set status = 'in_store', holder_id = null, came_from_id = it.holder_id, came_from_note = '',
      returned_on = d, revision = revision + 1, updated_at = now() where id = v;
  elsif act in ('lost', 'damaged') then
    if it.status <> 'with_holder' then raise exception 'التسجيل من عهدة قائمة فقط'; end if;
    if length(nt) < 3 then raise exception 'اكتب سبب الفقد أو التلف'; end if;
    mv_from := it.holder_id; mv_to := it.holder_id; mv_date := today;
    update clinic_people.custody_items set status = act, revision = revision + 1, updated_at = now() where id = v;
  elsif act = 'update' then
    if length(trim(coalesce(p_payload->>'item_name', ''))) < 2 then raise exception 'اكتب اسم البند'; end if;
    val := coalesce(nullif(p_payload->>'value', '')::numeric, it.value);   -- not sent = not changed
    if val < 0 or val >= 100000000 or val::text in ('NaN', 'Infinity') then raise exception 'راجع قيمة العهدة'; end if;
    if val is distinct from it.value and length(nt) < 3 then raise exception 'اكتب سبب تغيير القيمة'; end if;
    mv_from := null; mv_to := null; mv_date := today;
    update clinic_people.custody_items set item_name = trim(p_payload->>'item_name'), category = coalesce(nullif(p_payload->>'category', ''), category),
      description = coalesce(p_payload->>'description', description), serial_ref = coalesce(p_payload->>'serial_ref', serial_ref), value = val,
      note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
  end if;

  insert into clinic_people.custody_movements(item_id, action, from_person_id, to_person_id, on_date, note, actor_id) values (v, act, mv_from, mv_to, mv_date, nt, me);
  select to_jsonb(c) into afterj from clinic_people.custody_items c where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'custody_' || p_action, v, prior, afterj);
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_tax_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  cur date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date;
  e clinic_people.tax_entries%rowtype; p clinic_people.people%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid; pid uuid := nullif(p_payload->>'person_id', '')::uuid;
  t text := coalesce(nullif(p_payload->>'tax_type', ''), 'salary_income'); m date; amt numeric; base numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل الضريبة لإدارة الموارد البشرية'; end if;
  if p_action not in ('create', 'update') then raise exception 'إجراء غير متاح'; end if;
  if not exists(select 1 from clinic_finance.tax_types where code = t and active) then raise exception 'نوع الضريبة غير متاح'; end if;
  amt := coalesce(nullif(p_payload->>'amount', '')::numeric, case when p_action = 'update' then (select x.amount from clinic_people.tax_entries x where x.id = v) end, -1);   -- an update without an amount keeps it
  if amt < 0 or amt >= 100000000 or amt::text in ('NaN', 'Infinity') or amt <> round(amt, 2) then raise exception 'راجع مبلغ الضريبة المستقطعة'; end if;
  base := nullif(p_payload->>'taxable_base', '')::numeric;
  if base is not null and (base < 0 or base >= 100000000 or base <> round(base, 2)) then raise exception 'راجع الوعاء الخاضع'; end if;

  if p_action = 'create' then
    if rid is not null then select id into v from clinic_people.tax_entries where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = pid;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    m := date_trunc('month', nullif(p_payload->>'month', '')::date)::date;
    if m is null or m > cur then raise exception 'اختر شهرًا لم يتجاوز الشهر الحالي'; end if;
    if exists(select 1 from clinic_people.tax_entries where person_id = pid and month = m and tax_type = t) then raise exception 'مسجل لهذا الموظف في هذا الشهر؛ عدّل السجل الموجود'; end if;
    if p.finance_subject is not null and exists(select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.payload->>'month' = m::text and b.status in ('pending', 'approved')) then
      raise exception 'يوجد استحقاق مرتب لهذا الشهر؛ الضريبة تُدخل قبل إرسال المرتب أو تُصحَّح بقيد تصحيح';
    end if;
    insert into clinic_people.tax_entries(request_id, person_id, month, tax_type, amount, taxable_base, reference, note, created_by)
      values (rid, pid, m, t, amt, base, trim(coalesce(p_payload->>'reference', '')), trim(coalesce(p_payload->>'note', '')), me) returning id, to_jsonb(tax_entries.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'tax_create', v, null, afterj);
    return v;
  end if;

  select * into e from clinic_people.tax_entries where id = v for update;
  if not found then raise exception 'السجل غير موجود'; end if;
  if e.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'السجل تغير؛ أعد تحميله قبل الحفظ'; end if;
  if base is null and (not p_payload ? 'taxable_base' or public.money_scope() <> 'all') then base := e.taxable_base; end if;
  if amt is distinct from e.amount and length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب تغيير المبلغ'; end if;
  select * into p from clinic_people.people where id = e.person_id;
  if p.finance_subject is not null and exists(select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.payload->>'month' = e.month::text and b.status in ('pending', 'approved')) then
    raise exception 'يوجد استحقاق مرتب لهذا الشهر؛ لا يُعدَّل المبلغ بعد إرسال المرتب';
  end if;
  prior := to_jsonb(e);
  update clinic_people.tax_entries set amount = amt, taxable_base = base, reference = trim(coalesce(p_payload->>'reference', reference)), note = trim(coalesce(p_payload->>'note', note)), revision = revision + 1, updated_at = now() where id = v;
  select to_jsonb(x) into afterj from clinic_people.tax_entries x where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'tax_update', v, prior, afterj);
  return v;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.guard_admin_changes()') is null or md5(pg_get_functiondef('public.guard_admin_changes()'::regprocedure)) <> '13a1d7ac9704beaf11484123981e037d' then raise exception 'نص الدالة public.guard_admin_changes على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_offboarding_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_offboarding_command(text,jsonb)'::regprocedure)) <> 'f38a83dd52993aedf714aa8b97b48737' then raise exception 'نص الدالة public.hr_offboarding_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_offboarding_lock_due()') is null or md5(pg_get_functiondef('public.hr_offboarding_lock_due()'::regprocedure)) <> 'e5c397e740182570214cb9c6525582af' then raise exception 'نص الدالة public.hr_offboarding_lock_due على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- the account of a person whose file is completed, whose work has ended and whose last day has come; never the account of an owner. Only when the switch is on.
create function clinic_people.leaver_account(p_admin uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((public.staff_rules()->>'leaver_lock_by_hr')::boolean, false)
     and exists (select 1 from clinic_people.offboarding_cases o join clinic_people.people p on p.id = o.person_id
                  where p.admin_id = p_admin and p.status = 'ended' and o.status = 'completed' and o.last_day <= (now() at time zone 'Africa/Cairo')::date)
     and not exists (select 1 from public.admins a where a.id = p_admin and (a.role = 'super_admin'
                       or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'super_admin')))
$$;
revoke all on function clinic_people.leaver_account(uuid) from public, anon, authenticated;
-- grant-decision: public.guard_admin_changes
-- grant-decision: public.hr_offboarding_command
-- grant-decision: public.hr_offboarding_lock_due
CREATE OR REPLACE FUNCTION public.guard_admin_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o jsonb;
    n jsonb;
      k text;
      begin
        if public.is_super() then return new; end if;
          -- one exception: the account of a person who left is switched off when his closed file reaches its last day (20270104408000)
          if new.role is distinct from old.role or (new.active is distinct from old.active
             and not (old.active and not new.active and clinic_people.offboarding_view() and clinic_people.leaver_account(new.id))) then
              raise exception 'غير مسموح بتغيير الدور أو الحالة';
                end if;
                  if old.user_id is not null and new.user_id is distinct from old.user_id then
                      raise exception 'غير مسموح بتغيير ربط الحساب';
                        end if;
                          o := to_jsonb(old);
                            n := to_jsonb(new);
                              for k in select jsonb_object_keys(n) loop
                                  if (k like 'has\_%' or k like 'can\_%' or k = 'is_system_identity')
                                         and (n -> k) is distinct from (o -> k) then
                                               raise exception 'غير مسموح بتغيير الصلاحيات (%)', k;
                                                   end if;
                                                     end loop;
                                                       return new;
                                                       end $function$;
CREATE OR REPLACE FUNCTION public.hr_offboarding_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  c clinic_people.offboarding_cases%rowtype; p clinic_people.people%rowtype; l clinic_people.offboarding_lines%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  r text; d date; amt numeric; net jsonb; tid uuid; key text; n integer; bal numeric; due numeric; adv numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;

  if p_action = 'open' then
    if not clinic_people.manage() then raise exception 'فتح إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if rid is not null then select id into v from clinic_people.offboarding_cases where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = nullif(p_payload->>'person_id', '')::uuid for update;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if exists(select 1 from clinic_people.offboarding_cases where person_id = p.id and status not in ('completed', 'cancelled')) then raise exception 'يوجد إجراء إنهاء خدمة مفتوح لهذا الشخص'; end if;
    r := p_payload->>'reason'; if r not in ('resignation', 'termination', 'contract_end', 'other') then raise exception 'اختر سبب إنهاء الخدمة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    insert into clinic_people.offboarding_cases(request_id, person_id, last_day, reason, reason_note, created_by) values (rid, p.id, d, r, trim(coalesce(p_payload->>'reason_note', '')), me) returning id, to_jsonb(offboarding_cases.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_open', v, null, afterj);
    return v;
  end if;

  select * into c from clinic_people.offboarding_cases where id = v for update;
  if not found then raise exception 'الإجراء غير موجود'; end if;
  prior := to_jsonb(c);
  select * into p from clinic_people.people where id = c.person_id;

  if p_action = 'cancel' then
    if not clinic_people.manage() then raise exception 'إلغاء إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُلغى بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    update clinic_people.offboarding_cases set status = 'cancelled', cancel_reason = trim(p_payload->>'reason'), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'change_last_day' then
    if not clinic_people.manage() then raise exception 'تعديل آخر يوم لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُعدَّل آخر يوم بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    update clinic_people.offboarding_cases set last_day = d, status = 'requested', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'load_defaults' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    -- replace only the lines the system generated; manual lines and resolutions of manual lines are kept
    delete from clinic_people.offboarding_lines where case_id = c.id and source <> 'manual';
    key := p.doctor_key;
    if key is not null then
      insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by)
        select c.id, 'due_to_him', 'doctor_balance', 'رصيد الطبيب المستحق (حساب الطبيب)' || case when ob.id = public.default_branch_id() then '' else ' — ' || ob.name end, ob_amt.due_b, me
          from public.inventory_branches ob cross join lateral (select greatest(0, coalesce(clinic_finance.doctor_balance(key, array[ob.id]), 0)) due_b) ob_amt
         where ob_amt.due_b > 0 order by (ob.id = public.default_branch_id()) desc, ob.name;
    end if;
    if p.finance_subject is not null then
      due := greatest(0, coalesce(clinic_finance.employee_due(p.finance_subject), 0));
      if due > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_to_him', 'payroll', 'صافي مرتبات مستحقة لم تُصرف', due, me); end if;
      adv := greatest(0, coalesce(clinic_finance.employee_advance(p.finance_subject), 0));
      if adv > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_on_him', 'advance', 'سلف غير مستردة', adv, me); end if;
    end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, ref_id, resolution, created_by)
      select c.id, 'custody', 'custody', i.item_name || ' (' || i.code || ')' || case when i.status = 'with_holder' then '' when i.status = 'lost' then ' — مفقودة' else ' — تالفة' end, i.value, i.id, 'pending', me
      from clinic_people.custody_items i where i.holder_id = c.person_id and i.status in ('with_holder', 'lost', 'damaged');
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'add_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    r := p_payload->>'kind'; if r not in ('due_to_him', 'due_on_him', 'custody', 'document') then raise exception 'نوع البند غير معروف'; end if;
    amt := coalesce(nullif(p_payload->>'amount', '')::numeric, 0);
    if amt < 0 or amt >= 100000000 or amt <> round(amt, 2) then raise exception 'راجع المبلغ'; end if;
    if length(trim(coalesce(p_payload->>'label', ''))) < 2 then raise exception 'اكتب وصف البند'; end if;
    if r = 'document' then amt := 0; end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, resolution, created_by)
      values (c.id, r, 'manual', trim(p_payload->>'label'), amt, case when r in ('custody', 'document') then 'pending' else 'counted' end, me);
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'remove_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    delete from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id and source = 'manual';
    if not found then raise exception 'يُحذف البند اليدوي فقط؛ للبند التلقائي استخدم «تحميل البيانات» من جديد'; end if;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'resolve_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    select * into l from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id for update;
    if not found or l.kind not in ('custody', 'document') then raise exception 'البند لا يحتاج معالجة'; end if;
    r := p_payload->>'resolution';
    if r not in ('returned', 'deducted', 'waived') or (r = 'deducted' and l.kind = 'document') then raise exception 'اختر معالجة صحيحة للبند'; end if;
    if r = 'deducted' and l.amount <= 0 then raise exception 'لا تُخصم عهدة بلا قيمة'; end if;
    if r = 'waived' and length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب التنازل'; end if;
    update clinic_people.offboarding_lines set resolution = r, resolution_note = trim(coalesce(p_payload->>'note', '')) where id = l.id;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'submit_sheet' then
    perform clinic_finance.require_access('create');
    if c.status <> 'requested' then raise exception 'الكشف مرسل أو مغلق'; end if;
    if not exists(select 1 from clinic_people.offboarding_lines where case_id = c.id) then raise exception 'حمّل بيانات الكشف أو أضف بندًا قبل الإرسال'; end if;
    update clinic_people.offboarding_cases set status = 'sheet_ready', sheet_by = me, sheet_at = now(), return_note = '', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'return_sheet' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب إعادة الكشف'; end if;
    update clinic_people.offboarding_cases set status = 'requested', return_note = trim(p_payload->>'note'), sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'approve' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if c.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الكشف تغير؛ أعد تحميله قبل الاعتماد'; end if;
    if me = c.created_by or me = c.sheet_by then raise exception 'لا يعتمد المخالصة من فتح الإجراء أو أعدّ الكشف'; end if;
    if exists(select 1 from clinic_people.offboarding_lines where case_id = c.id and resolution = 'pending') then raise exception 'عالج كل العهد والمستندات (تسليم أو خصم أو تنازل) قبل الاعتماد'; end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'settlement' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للمخالصة'; end if;
    net := clinic_people.offboarding_net(c.id);
    update clinic_people.offboarding_cases set status = 'approved', approved_by = me, approved_at = now(), net_to_him = (net->>'to_him')::numeric, net_on_him = (net->>'on_him')::numeric, net_amount = (net->>'net')::numeric,
      settlement_template_id = tid, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'upload_signed' then
    if not clinic_people.manage() then raise exception 'رفع المخالصة الموقعة لإدارة الموارد البشرية'; end if;
    if c.status <> 'approved' then raise exception 'ارفع الملف بعد اعتماد المخالصة'; end if;
    if coalesce(p_payload->>'url', '') !~ '^https://' or length(p_payload->>'url') > 2000 then raise exception 'رابط الملف الموقع غير صحيح (يبدأ بـ https://)'; end if;
    update clinic_people.offboarding_cases set status = 'signed', signed_url = p_payload->>'url', signed_by = me, signed_at = now(), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'record_payment' then
    perform clinic_finance.require_access('create');
    if c.status not in ('approved', 'signed') then raise exception 'سجّل الصرف بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reference', ''))) < 2 then raise exception 'اكتب مرجع صرف صافي المخالصة'; end if;
    d := coalesce(nullif(p_payload->>'paid_on', '')::date, today);
    update clinic_people.offboarding_cases set payment_reference = trim(p_payload->>'reference'), paid_on = d, paid_by = me, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'issue_certificate' then
    if not clinic_people.manage() then raise exception 'شهادة الخبرة لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'لا تصدر الشهادة قبل اعتماد المخالصة'; end if;
    if c.signed_url is null then
      -- HARD BLOCK: the certificate unlocks only after the signed settlement file; the single exception is the owner role with a recorded reason
      if not public.has_role('super_admin') then raise exception 'لا تصدر شهادة الخبرة قبل رفع المخالصة الموقعة'; end if;
      if length(trim(coalesce(p_payload->>'override_reason', ''))) < 5 then raise exception 'استثناء المالك يحتاج سببًا مكتوبًا'; end if;
    end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'certificate' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للشهادة'; end if;
    update clinic_people.offboarding_cases set cert_issued_at = coalesce(cert_issued_at, now()), cert_issued_by = coalesce(cert_issued_by, me), cert_template_id = tid,
      cert_override_reason = case when c.signed_url is null then trim(p_payload->>'override_reason') else cert_override_reason end,
      cert_override_by = case when c.signed_url is null then me else cert_override_by end, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'stop_insurance' then
    if not clinic_people.manage() then raise exception 'إيقاف التأمينات لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'أوقف التأمينات بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d > today + 31 then raise exception 'راجع تاريخ إيقاف التأمينات'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(d, started_on), stop_reference = trim(coalesce(p_payload->>'reference', '')),
      notification_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    get diagnostics n = row_count;
    update clinic_people.offboarding_cases set insurance_stopped_on = d, insurance_reference = trim(coalesce(p_payload->>'reference', '')), insurance_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('stopped_enrollments', n);

  elsif p_action = 'complete' then
    if not clinic_people.manage() then raise exception 'إغلاق ملف الموظف لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed') then raise exception 'أغلق الملف بعد اعتماد المخالصة'; end if;
    if c.signed_url is null and c.cert_override_reason is null then raise exception 'ارفع المخالصة الموقعة أولًا (أو استثناء مسجّل من المالك)'; end if;
    if c.paid_on is null and coalesce(c.net_amount, 0) > 0 then raise exception 'سجّل صرف صافي المخالصة قبل إغلاق الملف'; end if;
    if c.paid_on is null and coalesce(c.net_amount, 0) < 0 and (public.staff_rules()->>'leaver_collect_first')::boolean then
      raise exception 'عليه % ج.م في المخالصة ولسه ما اتسجلش تحصيلهم. خلّي الحسابات تسجل مرجع التحصيل الأول، وبعدها اقفل الملف', replace(to_char(-c.net_amount, 'FM999,999,990.00'), '.00', '');
    end if;
    -- handed to him after the statement was prepared: the statement never saw it
    select string_agg(i.item_name || ' (' || i.code || ')', '، ' order by i.code) into r from clinic_people.custody_items i
     where i.holder_id = c.person_id and i.status in ('with_holder', 'lost', 'damaged')
       and not exists (select 1 from clinic_people.offboarding_lines x where x.case_id = c.id and x.kind = 'custody' and x.ref_id = i.id);
    if r is not null then raise exception 'معاه عهدة مش موجودة في كشف المخالصة: %. سجّل إرجاعها أو تحويلها من «العهد» قبل إغلاق الملف', r; end if;
    key := coalesce(p.doctor_key, p.code);
    update clinic_finance.doctor_contracts set valid_to = c.last_day where status = 'active' and doctor_key = key and valid_from <= c.last_day and valid_to > c.last_day;
    get diagnostics n = row_count;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(c.last_day, started_on), stop_reference = 'أُوقف عند إغلاق ملف الموظف', revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    update clinic_people.people set status = 'ended', end_date = c.last_day where id = c.person_id;
    update clinic_people.offboarding_cases set status = 'completed', completed_at = now(), completed_by = me, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('contracts_closed', n, 'owed_at_closing', case when c.paid_on is null and c.net_amount < 0 then -c.net_amount end);
    if c.last_day <= today and p.admin_id is not null and (public.is_super() or clinic_people.leaver_account(p.admin_id)) then
      update public.admins set active = false where id = p.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
    end if;

  else
    raise exception 'إجراء غير متاح';
  end if;

  select to_jsonb(x) || coalesce(afterj, '{}'::jsonb) into afterj from clinic_people.offboarding_cases x where id = c.id;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_' || p_action, c.id, prior, afterj);
  return c.id;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_offboarding_lock_due()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare n integer := 0; c record; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.offboarding_view() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  for c in select o.id, p.admin_id from clinic_people.offboarding_cases o join clinic_people.people p on p.id = o.person_id where o.status = 'completed' and p.status = 'ended' and o.last_day <= today and p.admin_id is not null loop
    if exists(select 1 from public.admins where id = c.admin_id and active) and (public.is_super() or clinic_people.leaver_account(c.admin_id)) then
      update public.admins set active = false where id = c.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (public.my_admin_id(), 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
      n := n + 1;
    end if;
  end loop;
  return n;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_leave_return(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_leave_return(text,jsonb)'::regprocedure)) <> '2296daeff5ada91c6ee4bf1641bbe2ff' then raise exception 'نص الدالة public.hr_leave_return على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('clinic_people.leave_return_apply(uuid,uuid,text)') is null or md5(pg_get_functiondef('clinic_people.leave_return_apply(uuid,uuid,text)'::regprocedure)) <> '7e6d5773fcabfca1625389bb7e2f655b' then raise exception 'نص الدالة clinic_people.leave_return_apply على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_command(text,jsonb)'::regprocedure)) <> 'f56790a7f3a4aafc3759beac4abf4743' then raise exception 'نص الدالة public.hr_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.hr_leave_return
-- grant-decision: clinic_people.leave_return_apply
-- grant-decision: public.hr_command
CREATE OR REPLACE FUNCTION public.hr_leave_return(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); sup boolean := coalesce(public.is_super(), false); r clinic_people.requests%rowtype;
        today date := (now() at time zone 'Africa/Cairo')::date; v_ret date; v_back numeric; v_max numeric; v_note text; res jsonb;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  if not clinic_people.manage() then raise exception 'قطع الإجازة للموارد البشرية' using errcode = '42501'; end if;
  v_note := btrim(coalesce(p_payload->>'note', p_payload->>'reason', ''));
  if p_action = 'list' then
    return jsonb_build_object('can_manage', true, 'is_super', sup, 'cancel_on', public.staff_rules()->'leave_cancel_whole', 'me', me, 'today', today,
      'leaves', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'person_id', q.person_id, 'name', pe.full_name, 'code', pe.code,
          'department', pe.department, 'leave_type', q.leave_type, 'from_date', q.from_date, 'to_date', q.to_date, 'units', q.units, 'note', q.note,
          'return_date', q.return_date, 'return_units_back', q.return_units_back, 'return_reason', q.return_reason, 'return_status', q.return_status,
          'return_by', q.return_by, 'return_by_name', (select name from public.admins where id = q.return_by), 'return_at', q.return_at,
          'return_review_note', q.return_review_note, 'original_to_date', q.original_to_date, 'original_units', q.original_units,
          'can_review', q.return_status = 'pending' and (q.return_by <> me or sup), 'can_cancel', q.return_status = 'pending' and (q.return_by = me or sup))
          order by (q.return_status = 'pending') desc, q.to_date desc)
        from clinic_people.requests q join clinic_people.people pe on pe.id = q.person_id
       where q.kind = 'leave' and q.status = 'approved' and clinic_people.visible(q.person_id)
         and (q.return_status = 'pending' or q.to_date >= today - 31)), '[]'::jsonb));
  end if;

  select * into r from clinic_people.requests where id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or r.kind <> 'leave' or not clinic_people.visible(r.person_id) then raise exception 'الإجازة مش موجودة'; end if;

  if p_action = 'request' then
    if r.status <> 'approved' then raise exception 'رجع بدري بيتسجل على إجازة معتمدة بس'; end if;
    if r.return_status = 'pending' then raise exception 'فيه طلب رجوع مستني على الإجازة دي'; end if;
    v_ret := nullif(p_payload->>'return_date', '')::date;
    if v_ret = r.from_date and not (public.staff_rules()->>'leave_cancel_whole')::boolean then
      raise exception 'يوم الرجوع لازم يكون بعد أول يوم في الإجازة (%) ولحد آخر يوم فيها (%)', r.from_date, r.to_date; end if;
    if v_ret is null or v_ret < r.from_date or v_ret > r.to_date then
      raise exception 'يوم الرجوع لازم يكون من أول يوم في الإجازة (%) لحد آخر يوم فيها (%)', r.from_date, r.to_date; end if;
    -- back on the first day = the leave did not happen; the absence deduction already given back for it was given back because of the leave
    if v_ret = r.from_date and r.refund_adjustment_id is not null then raise exception 'الإجازة دي اترد بسببها خصم غياب في المرتب. راجع البند ده في المرتبات الأول'; end if;
    if length(v_note) < 3 then raise exception 'اكتب سبب الرجوع'; end if;
    v_max := least(r.units, (r.to_date - v_ret + 1)::numeric);
    v_back := coalesce(nullif(p_payload->>'units_back', '')::numeric, v_max);
    if v_back < 0 or v_back > v_max or r.units - v_back > (v_ret - r.from_date)::numeric then
      raise exception 'الأيام اللي ترجع للرصيد من % لـ %', greatest(r.units - (v_ret - r.from_date), 0), v_max; end if;
    update clinic_people.requests set return_date = v_ret, return_units_back = v_back, return_reason = left(v_note, 500), return_status = 'pending',
           return_by = me, return_at = now(), return_reviewed_by = null, return_review_note = null, return_refund_id = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_request', r.id, jsonb_build_object('to_date', r.to_date, 'units', r.units),
            jsonb_build_object('return_date', v_ret, 'units_back', v_back, 'reason', left(v_note, 500), 'super_admin', sup));
    if sup then
      res := clinic_people.leave_return_apply(r.id, me, 'سوبر أدمن — اعتماد مباشر');
      return res || jsonb_build_object('status', 'approved');
    end if;
    return jsonb_build_object('id', r.id, 'status', 'pending', 'return_date', v_ret, 'units_back', v_back);

  elsif p_action = 'review' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by = me and not sup then raise exception 'طلب الرجوع محتاج حد تاني من الموارد البشرية يعتمده'; end if;
    if p_payload->>'decision' not in ('approved', 'rejected') then raise exception 'اختار اعتماد أو رفض'; end if;
    if p_payload->>'decision' = 'rejected' and length(v_note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if p_payload->>'decision' = 'approved' then
      return clinic_people.leave_return_apply(r.id, me, nullif(left(v_note, 500), '')) || jsonb_build_object('status', 'approved');
    end if;
    update clinic_people.requests set return_status = 'rejected', return_reviewed_by = me, return_review_note = left(v_note, 500) where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_reject', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back), jsonb_build_object('note', left(v_note, 500)));
    return jsonb_build_object('id', r.id, 'status', 'rejected');

  elsif p_action = 'cancel' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by <> me and not sup then raise exception 'اللي سجّل طلب الرجوع بس اللي يلغيه'; end if;
    update clinic_people.requests set return_date = null, return_units_back = null, return_reason = null, return_status = null, return_by = null, return_at = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_cancel', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back, 'reason', r.return_reason), '{}'::jsonb);
    return jsonb_build_object('id', r.id, 'status', 'cancelled');
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
CREATE OR REPLACE FUNCTION clinic_people.leave_return_apply(p_id uuid, p_actor uuid, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare r clinic_people.requests%rowtype; a clinic_people.requests%rowtype; p clinic_people.people%rowtype;
        new_to date; new_units numeric; m date; amt numeric := 0; n_months int := 0; adj uuid;
begin
  select * into r from clinic_people.requests where id = p_id for update;
  if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
  if r.status <> 'approved' or r.kind <> 'leave' then raise exception 'الإجازة مش معتمدة'; end if;
  if r.return_date < r.from_date or r.return_date > r.to_date then raise exception 'يوم الرجوع لازم يكون من أول يوم في الإجازة لحد آخر يوم فيها'; end if;
  new_to := r.return_date - 1; new_units := r.units - r.return_units_back;
  if new_units < 0 or new_units > new_to - r.from_date + 1 then raise exception 'عدد الأيام اللي هترجع للرصيد مش مظبوط'; end if;
  select * into p from clinic_people.people where id = r.person_id;
  -- salary already sent to finance for an affected month → refund the unpaid-leave deduction that is no longer due
  if r.leave_type <> 'excused' and p.finance_subject is not null then
    m := date_trunc('month', r.return_date)::date;
    while m <= r.to_date loop
      if exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject
                  and b.status in ('pending', 'approved') and (b.payload->>'month')::date = m) then
        amt := amt + (clinic_people.leave_unpaid_days(r.from_date, r.to_date, r.units, m) - clinic_people.leave_unpaid_days(r.from_date, new_to, new_units, m))
                     * clinic_people.day_wage(r.person_id, m);
        n_months := n_months + 1;
      end if;
      m := (m + interval '1 month')::date;
    end loop;
    if round(amt, 2) > 0 then
      insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, created_by)
      values (r.person_id, date_trunc('month', now() at time zone 'Africa/Cairo')::date, 'bonus', round(amt, 2),
              'LEAVE-RETURN-' || r.id || '-' || r.return_date,
              case when r.return_date = r.from_date then 'رد خصم إجازة بدون أجر بعد إلغاء الإجازة (' || r.from_date || ' — ' || r.to_date || ')؛ مرتب الشهر كان اتبعت للحسابات'
                   else 'رد خصم إجازة بدون أجر بعد الرجوع بدري يوم ' || r.return_date || ' (الإجازة كانت لحد ' || r.to_date || ')؛ مرتب الشهر كان اتبعت للحسابات' end, p_actor)
      returning id into adj;
    end if;
  end if;
  if r.return_date = r.from_date then   -- the whole leave: it keeps its dates and stops counting
    update clinic_people.requests set status = 'cancelled', return_status = 'approved', return_reviewed_by = p_actor, return_review_note = p_note, return_refund_id = adj
     where id = r.id returning * into a;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (p_actor, 'leave_cancel', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('refund', round(amt, 2), 'refund_adjustment_id', adj));
    return jsonb_build_object('id', r.id, 'cancelled', true, 'units', 0, 'units_back', r.return_units_back, 'refund', round(amt, 2), 'refund_months', n_months);
  end if;
  update clinic_people.requests set to_date = new_to, units = new_units,
         original_to_date = coalesce(original_to_date, r.to_date), original_units = coalesce(original_units, r.units),
         return_status = 'approved', return_reviewed_by = p_actor, return_review_note = p_note, return_refund_id = adj
   where id = r.id returning * into a;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (p_actor, 'leave_return', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('refund', round(amt, 2), 'refund_adjustment_id', adj));
  return jsonb_build_object('id', r.id, 'to_date', new_to, 'units', new_units, 'units_back', r.return_units_back, 'refund', round(amt, 2), 'refund_months', n_months);
end $function$;
CREATE OR REPLACE FUNCTION public.hr_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();m boolean:=clinic_people.manage();pid uuid:=nullif(p_payload->>'person_id','')::uuid;v uuid;oldp clinic_people.people%rowtype;r clinic_people.requests%rowtype;a clinic_people.attendance%rowtype;prior jsonb;afterj jsonb;balance numeric;brk text[];begin
 if me is null then raise exception 'سجل الدخول';end if;
 if p_action='person' then
  if not m then raise exception 'لا تملك إدارة الموارد البشرية';end if;
  v:=nullif(p_payload->>'id','')::uuid;
  if v is not null then select * into oldp from clinic_people.people where id=v for update;if not found or oldp.revision<>coalesce((p_payload->>'revision')::int,0) then raise exception 'الملف تغير؛ أعد تحميله قبل الحفظ';end if;prior:=to_jsonb(oldp);end if;
  if length(trim(coalesce(p_payload->>'full_name','')))<3 or trim(p_payload->>'full_name') !~ '[[:space:]]' then raise exception 'اكتب الاسم الثنائي على الأقل';end if;
  if nullif(p_payload->>'doctor_key','') is not null and not exists(select 1 from clinic_finance.doctor_contracts where doctor_key=p_payload->>'doctor_key') then raise exception 'اختر كود الطبيب الموجود في الحسابات';end if;
  if nullif(p_payload->>'finance_subject','') is not null and not exists(select 1 from clinic_finance.business_requests where kind='employment' and status='approved' and subject=p_payload->>'finance_subject') then raise exception 'اختر معرف الموظف من عقد الحسابات المعتمد';end if;
  if nullif(p_payload->>'manager_id','') is not null then
   if exists(with recursive chain as(select id,manager_id from clinic_people.people where id=(p_payload->>'manager_id')::uuid union select p.id,p.manager_id from clinic_people.people p join chain c on p.id=c.manager_id) select 1 from chain where id=v) then raise exception 'التبعية الإدارية دائرية';end if;
  end if;
  if v is null then insert into clinic_people.people(full_name,created_by) values(trim(p_payload->>'full_name'),me) returning id into v;end if;
  update clinic_people.people set full_name=trim(p_payload->>'full_name'),admin_id=nullif(p_payload->>'admin_id','')::uuid,phone=coalesce(p_payload->>'phone',''),email=coalesce(p_payload->>'email',''),kind=coalesce(p_payload->>'kind','employee'),doctor_key=nullif(p_payload->>'doctor_key',''),finance_subject=nullif(p_payload->>'finance_subject',''),department=coalesce(p_payload->>'department',''),job_title=coalesce(p_payload->>'job_title',''),branch=coalesce(p_payload->>'branch',''),manager_id=nullif(p_payload->>'manager_id','')::uuid,start_date=nullif(p_payload->>'start_date','')::date,end_date=nullif(p_payload->>'end_date','')::date,birth_date=nullif(p_payload->>'birth_date','')::date,emergency_name=coalesce(p_payload->>'emergency_name',''),emergency_phone=coalesce(p_payload->>'emergency_phone',''),status=coalesce(p_payload->>'status','active'),notes=coalesce(p_payload->>'notes',''),revision=revision+1,updated_at=now() where id=v returning to_jsonb(clinic_people.people.*) into afterj;
 elsif p_action='document' then
  if not m then raise exception 'إضافة المستندات لإدارة الموارد البشرية';end if;
  insert into clinic_people.documents(person_id,title,document_url,expires_on,created_by) values(pid,p_payload->>'title',p_payload->>'document_url',nullif(p_payload->>'expires_on','')::date,me) returning id,to_jsonb(clinic_people.documents.*) into v,afterj;
 elsif p_action='request' then
  if not clinic_people.visible(pid) or not exists(select 1 from clinic_people.people where id=pid and status<>'ended') then raise exception 'ملف الموظف غير متاح';end if;
  if p_payload->>'kind'='leave_credit' and not m then raise exception 'إضافة رصيد الإجازات للموارد البشرية';end if;
  if p_payload->>'kind' in ('leave','leave_credit') and ((p_payload->>'units')::numeric>1+(p_payload->>'to_date')::date-(p_payload->>'from_date')::date or extract(year from (p_payload->>'from_date')::date)<>extract(year from (p_payload->>'to_date')::date)) then raise exception 'راجع عدد أيام الإجازة وسنة الرصيد';end if;
  insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,created_by,leave_type,notice_reason) values(pid,p_payload->>'kind',(p_payload->>'from_date')::date,(p_payload->>'to_date')::date,(p_payload->>'units')::numeric,p_payload->>'note',me,case when p_payload->>'kind'='leave' then coalesce(nullif(p_payload->>'leave_type',''),'annual') end,nullif(trim(coalesce(p_payload->>'notice_reason','')),'')) returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 elsif p_action='request_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.status<>'pending' or r.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الطلب يحتاج مراجعًا آخر وسبب القرار';end if;
  perform 1 from clinic_people.people where id=r.person_id for update;
  if p_payload->>'decision'='approved' and r.kind='leave' then
   -- Leave rules (20261116100000): only annual and casual leave use the annual balance (Labor Law 14/2025 art. 128).
   -- unpaid leave balance 20261117020000: every leave type except excused uses one yearly unpaid balance; over it → owner-level only.
   if r.leave_type<>'excused' then
    select clinic_people.leave_allowance(extract(year from r.from_date)::int)+coalesce(sum(case when kind='leave_credit' then units when kind='leave' and leave_type<>'excused' then -units else 0 end),0) into balance from clinic_people.requests where person_id=r.person_id and status='approved' and extract(year from from_date)=extract(year from r.from_date);
    if balance<r.units and not clinic_people.is_owner_level() then raise exception 'الطلب أكتر من رصيد الأجازات (المتاح % يوم)؛ محتاج اعتماد المدير العام أو السوبر أدمن',greatest(balance,0);end if;
   end if;
   -- Out-of-rule requests: the reviewer's reason is the written exception. Sick leave without a certificate within 48 h,
   -- late sick leave and excused absences need an owner-level reviewer (super admin or general manager).
   brk:=r.rule_breaks||case when r.leave_type='sick' and (r.certificate_url is null or r.certificate_at>r.created_at+interval '48 hours') then array['no_certificate'] else '{}'::text[] end||case when r.leave_type<>'excused' and balance<r.units then array['over_balance'] else '{}'::text[] end;
   if brk&&array['sick_retroactive','no_certificate','excused'] and not clinic_people.is_owner_level() then raise exception 'الطلب ده محتاج اعتماد استثنائي من المدير العام أو السوبر أدمن (%)',array_to_string(clinic_people.leave_break_labels(brk),'، ');end if;
   if exists(select 1 from clinic_people.requests where person_id=r.person_id and kind='leave' and status='approved' and daterange(from_date,to_date,'[]')&&daterange(r.from_date,r.to_date,'[]')) then raise exception 'توجد إجازة متداخلة';end if;
  end if;
  prior:=to_jsonb(r);update clinic_people.requests set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note',exception_by=case when p_payload->>'decision'='approved' and cardinality(coalesce(brk,'{}'))>0 then me end where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
  if p_payload->>'decision'='approved' and r.kind='leave' then perform clinic_people.leave_refund(r.id,me);select to_jsonb(q) into afterj from clinic_people.requests q where q.id=r.id;end if;
 elsif p_action='request_cancel' then
  -- taken back before its review, by who wrote it or whose it is, or by HR (the rule of hr_mission 'cancel'); only when the switch is on
  if not (public.staff_rules()->>'request_withdraw')::boolean then raise exception 'إجراء غير متاح';end if;
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or not (m or r.created_by=me or exists(select 1 from clinic_people.people where id=r.person_id and admin_id=me)) then raise exception 'الطلب غير موجود';end if;
  if r.status<>'pending' then raise exception 'الطلب اتراجع خلاص، فمش هينفع يتسحب. كلّم الموارد البشرية';end if;
  prior:=to_jsonb(r);update clinic_people.requests set status='cancelled',review_note=coalesce(nullif(left(btrim(coalesce(p_payload->>'note','')),500),''),'اتسحب قبل المراجعة') where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 elsif p_action='attendance' then
  if not m then raise exception 'تسجيل الحضور للموارد البشرية';end if;
  insert into clinic_people.attendance(person_id,day,scheduled_start,scheduled_end,actual_start,actual_end,note,created_by) values(pid,(p_payload->>'day')::date,(p_payload->>'scheduled_start')::timestamptz,(p_payload->>'scheduled_end')::timestamptz,nullif(p_payload->>'actual_start','')::timestamptz,nullif(p_payload->>'actual_end','')::timestamptz,coalesce(p_payload->>'note',''),me) returning id,to_jsonb(clinic_people.attendance.*) into v,afterj;
 elsif p_action='attendance_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into a from clinic_people.attendance where id=(p_payload->>'id')::uuid for update;
  if not found or a.status<>'pending' or a.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الحضور يحتاج مراجعًا آخر وسبب القرار';end if;
  prior:=to_jsonb(a);update clinic_people.attendance set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=a.id returning id,to_jsonb(clinic_people.attendance.*) into v,afterj;
 elsif p_action='sick_certificate' then
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.kind<>'leave' or r.leave_type<>'sick' or r.status<>'pending' or not clinic_people.visible(r.person_id) then raise exception 'اختر إجازة مرضية قيد المراجعة';end if;
  if coalesce(p_payload->>'certificate_url','') !~ '^https://[^[:space:]]{8,}$' then raise exception 'الصق رابط الشهادة الطبية (يبدأ بـ https://)';end if;
  prior:=to_jsonb(r);update clinic_people.requests set certificate_url=p_payload->>'certificate_url',certificate_at=now() where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 else raise exception 'إجراء غير متاح';end if;
 insert into clinic_people.audit(actor_id,action,record_id,before_data,after_data) values(me,p_action,v,prior,afterj);return v;
end $function$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say('the files change no row of the staff or of the finance', not exists (select * from _rows except select * from pg_temp.rows_()), (select count(*) || ' tables' from _rows));
select pg_temp.say('the attendance of the last 31 days reads exactly as before, for everybody', not exists ((select * from _att) except (select g::date, e.* from generate_series(current_date - 31, current_date, interval '1 day') g, lateral clinic_people.attendance_eval_before_day_shifts(g::date, date_trunc('day', now())) e)), (select count(*) || ' days' from _att));
do $t$
declare x record; u uuid; a uuid; j jsonb; k jsonb; s text; at text := 'people'; td date := (now() at time zone 'Africa/Cairo')::date; t1 uuid; c1 uuid; c2 uuid; c3 uuid; l1 uuid; e1 uuid; n int; m date; b boolean;
begin
begin
  execute 'set local session_replication_role = replica';   -- the accounts only: an invented HR person without a money role
  for x in select * from (values ('boss', 'super_admin', 'مالك تجربة وهمي'), ('hrone', 'reception', 'موارد تجربة أول'), ('hrtwo', 'reception', 'موارد تجربة ثان'), ('leaver', 'reception', 'موظف تجربة راحل'), ('again', 'reception', 'موظف تجربة عائد'), ('other', 'reception', 'موظف تجربة آخر'), ('guest', 'reception', 'موظف تجربة غريب')) q(k, r, nm) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'staff-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active, has_hr_access) values (u, 'staff-' || left(u::text, 8) || '@invalid.test', x.nm, x.r, true, x.k like 'hr%') returning id into a;
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;
  execute 'set local session_replication_role = origin';
  for x in select * from (values ('leaver', 'موظف تجربة راحل'), ('again', 'موظف تجربة عائد'), ('other', 'موظف تجربة آخر')) q(k, nm) loop
    insert into clinic_people.people(full_name, admin_id, kind, status, created_by) values (x.nm, pg_temp.v('a.' || x.k), 'employee', 'active', pg_temp.v('a.boss')) returning id into u; insert into _v values ('p.' || x.k, u);
  end loop;
  at := 'switches'; j := pg_temp.as_('other', 'select public.staff_rules()');
  perform pg_temp.say('every switch is off, and the row is not readable or writable by hand', j = '{"leave_cancel_whole": false, "request_withdraw": false, "leaver_collect_first": false, "leaver_lock_by_hr": false, "shift_past_days": 0, "no_past_schedule": false}'::jsonb
    and pg_temp.as_('boss', 'select to_jsonb(s) from public.staff_rule_switches s')->>'_error' like '42501%' and pg_temp.as_('boss', 'with q as (update public.staff_rule_switches set no_past_schedule = true returning 1) select to_jsonb(count(*)) from q')->>'_error' like '42501%', j::text);

  at := 'salary'; m := date_trunc('month', td)::date;
  execute 'set local session_replication_role = replica';
  update clinic_people.people set finance_subject = 'ZZ-TRY-1' where id = pg_temp.v('p.other');
  insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status) values ('employment', 'ZZ-TRY-1', 'ZZ-TRY-1', 6000, jsonb_build_object('from', m - 400, 'to', m + 400), pg_temp.v('a.boss'), gen_random_uuid(), 'approved');
  insert into clinic_people.pay_rules(person_id, valid_from, valid_to, overtime_hour, note, status, created_by) values (pg_temp.v('p.other'), m - 400, m + 400, 50, 'تجربة', 'approved', pg_temp.v('a.boss'));
  insert into clinic_people.attendance(person_id, day, scheduled_start, scheduled_end, actual_start, actual_end, status, created_by) values (pg_temp.v('p.other'), m, m + time '09:00', m + time '17:00', m + time '09:00', m + time '17:10', 'approved', pg_temp.v('a.boss'));
  insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, status, created_by) values (pg_temp.v('p.other'), m, 'bonus', 100, 'ZZ-TRY-B', 'تجربة', 'approved', pg_temp.v('a.boss'));
  execute 'set local session_replication_role = origin';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.v('u.boss'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', pg_temp.v('u.boss')::text, true);
  update clinic_people.overtime_settings set pay_enabled = false where id;
  j := clinic_people.payroll_before_flex_shifts(pg_temp.v('p.other'), m); k := clinic_people.payroll_before_overtime_control(pg_temp.v('p.other'), m);
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  perform pg_temp.say('ten recorded minutes with overtime pay off: the additions are the approved bonus to the piaster', (j->>'allowance')::numeric = 100 and (k->>'overtime_hours')::numeric > 0 and (j->>'pre_tax_net')::numeric = 6100, 'additions ' || (j->>'allowance') || ', recorded hours ' || (k->>'overtime_hours'));

  at := 'shift'; j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_shifts_command(%L, %L))', 'template_save', '{"name":"وردية تجربة وهمية","start_time":"09:00","end_time":"17:00"}')); t1 := (j #>> '{}')::uuid;
  insert into clinic_people.person_shifts(person_id, dow, template_id, valid_from, created_by) select pg_temp.v('p.other'), g, t1, td - 20, pg_temp.v('a.boss') from generate_series(0, 6) g;
  j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_shifts_command(%L, %L))', 'template_save', jsonb_build_object('id', t1, 'name', 'وردية تجربة وهمية', 'start_time', '08:00', 'end_time', '16:00', 'grace_minutes', 10)));
  select string_agg(to_char(e.exp_start at time zone 'Africa/Cairo', 'HH24:MI'), ' ' order by d) into s from unnest(array[td - 5, td - 1, td, td + 1]) d, lateral clinic_people.attendance_eval_before_day_shifts(d) e where e.person_id = pg_temp.v('p.other');
  perform pg_temp.say('new hours start today; the days before keep 09:00', not j ? '_error' and s = '09:00 09:00 08:00 08:00', coalesce(j->>'_error', s));
  j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_shifts_command(%L, %L))', 'template_save', jsonb_build_object('id', t1, 'name', 'وردية تجربة وهمية', 'start_time', '07:00', 'end_time', '15:00', 'valid_from', td - 3)));
  update public.staff_rule_switches set shift_past_days = 31;
  k := pg_temp.as_('hrone', format('select to_jsonb(public.hr_shifts_command(%L, %L))', 'template_save', jsonb_build_object('id', t1, 'name', 'وردية تجربة وهمية', 'start_time', '07:00', 'end_time', '15:00', 'valid_from', td - 3)));
  select string_agg(to_char(e.exp_start at time zone 'Africa/Cairo', 'HH24:MI'), ' ' order by d) into s from unnest(array[td - 5, td - 1, td, td + 1]) d, lateral clinic_people.attendance_eval_before_day_shifts(d) e where e.person_id = pg_temp.v('p.other');
  perform pg_temp.say('a day before today is refused while the switch is 0, accepted when it is 31', j ? '_error' and not k ? '_error' and s = '09:00 07:00 07:00 07:00', coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', s));

  at := 'hidden amount'; insert into clinic_people.insurance_enrollments(person_id, insurance_type, insurance_number, employee_deduction, center_share, started_on, created_by) values (pg_temp.v('p.other'), 'social', '1', 250, 400, td - 100, pg_temp.v('a.boss')) returning id into e1;
  j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_insurance_command(%L, %L))', 'update', jsonb_build_object('id', e1, 'revision', 1, 'insurance_number', '12345', 'started_on', td - 100)));
  select to_jsonb(i) into k from clinic_people.insurance_enrollments i where i.id = e1;
  perform pg_temp.say('HR without a money role saves the number; the hidden amounts stay', not j ? '_error' and k->>'insurance_number' = '12345' and (k->>'employee_deduction')::numeric = 250 and (k->>'center_share')::numeric = 400, coalesce(j->>'_error', k->>'insurance_number'));

  at := 'leaver'; insert into clinic_people.offboarding_cases(person_id, last_day, reason, status, signed_url, net_amount, created_by) values (pg_temp.v('p.leaver'), td, 'resignation', 'signed', 'https://invalid.test/x', -300, pg_temp.v('a.boss')) returning id into c1;
  insert into clinic_people.custody_items(item_name, value, status, holder_id, issued_on, created_by) values ('جهاز تجربة', 500, 'with_holder', pg_temp.v('p.leaver'), td, pg_temp.v('a.boss'));
  j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_offboarding_command(%L, %L))', 'complete', jsonb_build_object('id', c1)));
  perform pg_temp.say('an item the statement never saw stops the closing and is named', j->>'_error' like '%جهاز تجربة%', j->>'_error');
  update clinic_people.custody_items set status = 'in_store', holder_id = null where holder_id = pg_temp.v('p.leaver');
  j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_offboarding_command(%L, %L))', 'complete', jsonb_build_object('id', c1)));
  perform pg_temp.say('switches off: HR closes the file on its last day; the sign-in stays; what he owes is in the log', not j ? '_error' and (select status from clinic_people.offboarding_cases where id = c1) = 'completed' and (select active from public.admins where id = pg_temp.v('a.leaver'))
    and (select (after_data->>'owed_at_closing')::numeric = 300 from clinic_people.audit where record_id = c1 and action = 'offboarding_complete'), coalesce(j->>'_error', 'closed'));
  j := pg_temp.as_('hrone', format('with q as (update public.admins set active = false where id = %L returning 1) select to_jsonb(count(*)) from q', pg_temp.v('a.leaver')));
  perform pg_temp.say('switches off: HR cannot switch the account off by hand either', (select active from public.admins where id = pg_temp.v('a.leaver')), coalesce(j->>'_error', j::text));
  -- the one who came back after an old closed file
  insert into clinic_people.offboarding_cases(person_id, last_day, reason, status, signed_url, net_amount, completed_at, created_by) values (pg_temp.v('p.again'), td - 40, 'resignation', 'completed', 'https://invalid.test/y', 0, now() - interval '40 days', pg_temp.v('a.boss'));
  j := pg_temp.as_('hrone', 'select to_jsonb(public.hr_offboarding_lock_due())'); select active into b from public.admins where id = pg_temp.v('a.leaver'); k := pg_temp.as_('boss', 'select to_jsonb(public.hr_offboarding_lock_due())');
  perform pg_temp.say('HR opening the screen switches nobody off; the super admin''s visit does, as today', j = '0' and b and not (select active from public.admins where id = pg_temp.v('a.leaver')), j::text || ' / ' || coalesce(k->>'_error', k::text));
  perform pg_temp.say('a person who came back to work is not switched off by anybody''s visit', (select active from public.admins where id = pg_temp.v('a.again')), '');
  update public.staff_rule_switches set leaver_lock_by_hr = true, leaver_collect_first = true;
  insert into clinic_people.offboarding_cases(person_id, last_day, reason, status, signed_url, net_amount, created_by) values (pg_temp.v('p.again'), td, 'resignation', 'signed', 'https://invalid.test/z', -450, pg_temp.v('a.boss')) returning id into c2;
  j := pg_temp.as_('hrone', format('select to_jsonb(public.hr_offboarding_command(%L, %L))', 'complete', jsonb_build_object('id', c2)));
  update clinic_people.offboarding_cases set paid_on = td, payment_reference = 'ZZ-TRY' where id = c2; k := pg_temp.as_('hrone', format('select to_jsonb(public.hr_offboarding_command(%L, %L))', 'complete', jsonb_build_object('id', c2)));
  perform pg_temp.say('switches on: closing waits for the collection, then HR''s closing switches his sign-in off', j->>'_error' like '%450%' and not k ? '_error' and not (select active from public.admins where id = pg_temp.v('a.again')), coalesce(j->>'_error', 'closed') || ' / ' || coalesce(k->>'_error', 'closed'));
  j := pg_temp.as_('hrone', format('with q as (update public.admins set active = false where id = %L returning 1) select to_jsonb(count(*)) from q', pg_temp.v('a.other')));
  perform pg_temp.say('switches on: nobody else''s account', (select active from public.admins where id = pg_temp.v('a.other')), coalesce(j->>'_error', j::text));

  at := 'leave'; execute 'set local session_replication_role = replica';
  insert into clinic_people.requests(person_id, kind, leave_type, from_date, to_date, units, note, status, created_by) values (pg_temp.v('p.other'), 'leave', 'annual', td - 2, td - 2, 1, 'إجازة تجربة', 'approved', pg_temp.v('a.other')) returning id into l1;
  insert into clinic_people.requests(person_id, kind, leave_type, from_date, to_date, units, note, status, created_by) values (pg_temp.v('p.other'), 'leave', 'annual', td + 20, td + 20, 1, 'إجازة تجربة', 'pending', pg_temp.v('a.other')) returning id into c3;
  execute 'set local session_replication_role = origin';
  s := format('select public.hr_leave_return(%L, %L)', 'request', jsonb_build_object('id', l1, 'return_date', td - 2, 'reason', 'اشتغل اليوم'));
  j := pg_temp.as_('hrone', s); k := pg_temp.as_('other', format('select to_jsonb(public.hr_command(%L, %L))', 'request_cancel', jsonb_build_object('id', c3)));
  perform pg_temp.say('switches off: a whole leave is not cancelled and a waiting request is not taken back, as today', j ? '_error' and k ? '_error', coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'accepted'));
  update public.staff_rule_switches set leave_cancel_whole = true, request_withdraw = true;
  j := pg_temp.as_('hrone', s); k := pg_temp.as_('hrone', format('select public.hr_leave_return(%L, %L)', 'review', jsonb_build_object('id', l1, 'decision', 'approved')));
  at := 'leave review'; perform pg_temp.say('switch on: who asked for the cancelling cannot approve it', j->>'status' = 'pending' and k ? '_error', coalesce(j->>'_error', j->>'status') || ' / ' || coalesce(k->>'_error', 'approved'));
  k := pg_temp.as_('hrtwo', format('select public.hr_leave_return(%L, %L)', 'review', jsonb_build_object('id', l1, 'decision', 'approved')));
  perform pg_temp.say('switch on: another HR person approves; the leave keeps its dates and stops counting', k->>'cancelled' = 'true' and (select status = 'cancelled' and from_date = td - 2 and units = 1 from clinic_people.requests where id = l1), coalesce(k->>'_error', k::text));
  j := pg_temp.as_('guest', format('select to_jsonb(public.hr_command(%L, %L))', 'request_cancel', jsonb_build_object('id', c3))); k := pg_temp.as_('other', format('select to_jsonb(public.hr_command(%L, %L))', 'request_cancel', jsonb_build_object('id', c3)));
  perform pg_temp.say('switch on: the one who wrote it takes it back, nobody else', j ? '_error' and not k ? '_error' and (select status from clinic_people.requests where id = c3) = 'cancelled', coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'taken back'));
exception when others then get stacked diagnostics s = pg_exception_context; perform pg_temp.say('STOPPED at ' || at, false, sqlerrm || ' | ' || left(s, 160)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_leave_return(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_leave_return(text,jsonb)'::regprocedure)) <> 'd94aadd476dd84b83f922c16ec25ad87' then raise exception 'نص الدالة public.hr_leave_return على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('clinic_people.leave_return_apply(uuid,uuid,text)') is null or md5(pg_get_functiondef('clinic_people.leave_return_apply(uuid,uuid,text)'::regprocedure)) <> '2d0c828194fff57097c57516f2da5719' then raise exception 'نص الدالة clinic_people.leave_return_apply على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_command(text,jsonb)'::regprocedure)) <> '5156a59d6fa7fa00763feb33813f6ad9' then raise exception 'نص الدالة public.hr_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.hr_leave_return
-- grant-decision: clinic_people.leave_return_apply
-- grant-decision: public.hr_command
CREATE OR REPLACE FUNCTION public.hr_leave_return(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid := public.my_admin_id(); sup boolean := coalesce(public.is_super(), false); r clinic_people.requests%rowtype;
        today date := (now() at time zone 'Africa/Cairo')::date; v_ret date; v_back numeric; v_max numeric; v_note text; res jsonb;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  if not clinic_people.manage() then raise exception 'قطع الإجازة للموارد البشرية' using errcode = '42501'; end if;
  v_note := btrim(coalesce(p_payload->>'note', p_payload->>'reason', ''));
  if p_action = 'list' then
    return jsonb_build_object('can_manage', true, 'is_super', sup, 'me', me, 'today', today,
      'leaves', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'person_id', q.person_id, 'name', pe.full_name, 'code', pe.code,
          'department', pe.department, 'leave_type', q.leave_type, 'from_date', q.from_date, 'to_date', q.to_date, 'units', q.units, 'note', q.note,
          'return_date', q.return_date, 'return_units_back', q.return_units_back, 'return_reason', q.return_reason, 'return_status', q.return_status,
          'return_by', q.return_by, 'return_by_name', (select name from public.admins where id = q.return_by), 'return_at', q.return_at,
          'return_review_note', q.return_review_note, 'original_to_date', q.original_to_date, 'original_units', q.original_units,
          'can_review', q.return_status = 'pending' and (q.return_by <> me or sup), 'can_cancel', q.return_status = 'pending' and (q.return_by = me or sup))
          order by (q.return_status = 'pending') desc, q.to_date desc)
        from clinic_people.requests q join clinic_people.people pe on pe.id = q.person_id
       where q.kind = 'leave' and q.status = 'approved' and clinic_people.visible(q.person_id)
         and (q.return_status = 'pending' or q.to_date >= today - 31)), '[]'::jsonb));
  end if;

  select * into r from clinic_people.requests where id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or r.kind <> 'leave' or not clinic_people.visible(r.person_id) then raise exception 'الإجازة مش موجودة'; end if;

  if p_action = 'request' then
    if r.status <> 'approved' then raise exception 'رجع بدري بيتسجل على إجازة معتمدة بس'; end if;
    if r.return_status = 'pending' then raise exception 'فيه طلب رجوع مستني على الإجازة دي'; end if;
    v_ret := nullif(p_payload->>'return_date', '')::date;
    if v_ret is null or v_ret <= r.from_date or v_ret > r.to_date then
      raise exception 'يوم الرجوع لازم يكون بعد أول يوم في الإجازة (%) ولحد آخر يوم فيها (%)', r.from_date, r.to_date; end if;
    if length(v_note) < 3 then raise exception 'اكتب سبب الرجوع'; end if;
    v_max := least(r.units, (r.to_date - v_ret + 1)::numeric);
    v_back := coalesce(nullif(p_payload->>'units_back', '')::numeric, v_max);
    if v_back < 0 or v_back > v_max or r.units - v_back > (v_ret - r.from_date)::numeric then
      raise exception 'الأيام اللي ترجع للرصيد من % لـ %', greatest(r.units - (v_ret - r.from_date), 0), v_max; end if;
    update clinic_people.requests set return_date = v_ret, return_units_back = v_back, return_reason = left(v_note, 500), return_status = 'pending',
           return_by = me, return_at = now(), return_reviewed_by = null, return_review_note = null, return_refund_id = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_request', r.id, jsonb_build_object('to_date', r.to_date, 'units', r.units),
            jsonb_build_object('return_date', v_ret, 'units_back', v_back, 'reason', left(v_note, 500), 'super_admin', sup));
    if sup then
      res := clinic_people.leave_return_apply(r.id, me, 'سوبر أدمن — اعتماد مباشر');
      return res || jsonb_build_object('status', 'approved');
    end if;
    return jsonb_build_object('id', r.id, 'status', 'pending', 'return_date', v_ret, 'units_back', v_back);

  elsif p_action = 'review' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by = me and not sup then raise exception 'طلب الرجوع محتاج حد تاني من الموارد البشرية يعتمده'; end if;
    if p_payload->>'decision' not in ('approved', 'rejected') then raise exception 'اختار اعتماد أو رفض'; end if;
    if p_payload->>'decision' = 'rejected' and length(v_note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if p_payload->>'decision' = 'approved' then
      return clinic_people.leave_return_apply(r.id, me, nullif(left(v_note, 500), '')) || jsonb_build_object('status', 'approved');
    end if;
    update clinic_people.requests set return_status = 'rejected', return_reviewed_by = me, return_review_note = left(v_note, 500) where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_reject', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back), jsonb_build_object('note', left(v_note, 500)));
    return jsonb_build_object('id', r.id, 'status', 'rejected');

  elsif p_action = 'cancel' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by <> me and not sup then raise exception 'اللي سجّل طلب الرجوع بس اللي يلغيه'; end if;
    update clinic_people.requests set return_date = null, return_units_back = null, return_reason = null, return_status = null, return_by = null, return_at = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_cancel', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back, 'reason', r.return_reason), '{}'::jsonb);
    return jsonb_build_object('id', r.id, 'status', 'cancelled');
  end if;
  raise exception 'إجراء غير معروف';
end $function$;
CREATE OR REPLACE FUNCTION clinic_people.leave_return_apply(p_id uuid, p_actor uuid, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare r clinic_people.requests%rowtype; a clinic_people.requests%rowtype; p clinic_people.people%rowtype;
        new_to date; new_units numeric; m date; amt numeric := 0; n_months int := 0; adj uuid;
begin
  select * into r from clinic_people.requests where id = p_id for update;
  if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
  if r.status <> 'approved' or r.kind <> 'leave' then raise exception 'الإجازة مش معتمدة'; end if;
  if r.return_date <= r.from_date or r.return_date > r.to_date then raise exception 'يوم الرجوع لازم يكون بعد أول يوم في الإجازة ولحد آخر يوم فيها'; end if;
  new_to := r.return_date - 1; new_units := r.units - r.return_units_back;
  if new_units < 0 or new_units > new_to - r.from_date + 1 then raise exception 'عدد الأيام اللي هترجع للرصيد مش مظبوط'; end if;
  select * into p from clinic_people.people where id = r.person_id;
  -- salary already sent to finance for an affected month → refund the unpaid-leave deduction that is no longer due
  if r.leave_type <> 'excused' and p.finance_subject is not null then
    m := date_trunc('month', r.return_date)::date;
    while m <= r.to_date loop
      if exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject
                  and b.status in ('pending', 'approved') and (b.payload->>'month')::date = m) then
        amt := amt + (clinic_people.leave_unpaid_days(r.from_date, r.to_date, r.units, m) - clinic_people.leave_unpaid_days(r.from_date, new_to, new_units, m))
                     * clinic_people.day_wage(r.person_id, m);
        n_months := n_months + 1;
      end if;
      m := (m + interval '1 month')::date;
    end loop;
    if round(amt, 2) > 0 then
      insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, created_by)
      values (r.person_id, date_trunc('month', now() at time zone 'Africa/Cairo')::date, 'bonus', round(amt, 2),
              'LEAVE-RETURN-' || r.id || '-' || r.return_date,
              'رد خصم إجازة بدون أجر بعد الرجوع بدري يوم ' || r.return_date || ' (الإجازة كانت لحد ' || r.to_date || ')؛ مرتب الشهر كان اتبعت للحسابات', p_actor)
      returning id into adj;
    end if;
  end if;
  update clinic_people.requests set to_date = new_to, units = new_units,
         original_to_date = coalesce(original_to_date, r.to_date), original_units = coalesce(original_units, r.units),
         return_status = 'approved', return_reviewed_by = p_actor, return_review_note = p_note, return_refund_id = adj
   where id = r.id returning * into a;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (p_actor, 'leave_return', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('refund', round(amt, 2), 'refund_adjustment_id', adj));
  return jsonb_build_object('id', r.id, 'to_date', new_to, 'units', new_units, 'units_back', r.return_units_back, 'refund', round(amt, 2), 'refund_months', n_months);
end $function$;
CREATE OR REPLACE FUNCTION public.hr_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();m boolean:=clinic_people.manage();pid uuid:=nullif(p_payload->>'person_id','')::uuid;v uuid;oldp clinic_people.people%rowtype;r clinic_people.requests%rowtype;a clinic_people.attendance%rowtype;prior jsonb;afterj jsonb;balance numeric;brk text[];begin
 if me is null then raise exception 'سجل الدخول';end if;
 if p_action='person' then
  if not m then raise exception 'لا تملك إدارة الموارد البشرية';end if;
  v:=nullif(p_payload->>'id','')::uuid;
  if v is not null then select * into oldp from clinic_people.people where id=v for update;if not found or oldp.revision<>coalesce((p_payload->>'revision')::int,0) then raise exception 'الملف تغير؛ أعد تحميله قبل الحفظ';end if;prior:=to_jsonb(oldp);end if;
  if length(trim(coalesce(p_payload->>'full_name','')))<3 or trim(p_payload->>'full_name') !~ '[[:space:]]' then raise exception 'اكتب الاسم الثنائي على الأقل';end if;
  if nullif(p_payload->>'doctor_key','') is not null and not exists(select 1 from clinic_finance.doctor_contracts where doctor_key=p_payload->>'doctor_key') then raise exception 'اختر كود الطبيب الموجود في الحسابات';end if;
  if nullif(p_payload->>'finance_subject','') is not null and not exists(select 1 from clinic_finance.business_requests where kind='employment' and status='approved' and subject=p_payload->>'finance_subject') then raise exception 'اختر معرف الموظف من عقد الحسابات المعتمد';end if;
  if nullif(p_payload->>'manager_id','') is not null then
   if exists(with recursive chain as(select id,manager_id from clinic_people.people where id=(p_payload->>'manager_id')::uuid union select p.id,p.manager_id from clinic_people.people p join chain c on p.id=c.manager_id) select 1 from chain where id=v) then raise exception 'التبعية الإدارية دائرية';end if;
  end if;
  if v is null then insert into clinic_people.people(full_name,created_by) values(trim(p_payload->>'full_name'),me) returning id into v;end if;
  update clinic_people.people set full_name=trim(p_payload->>'full_name'),admin_id=nullif(p_payload->>'admin_id','')::uuid,phone=coalesce(p_payload->>'phone',''),email=coalesce(p_payload->>'email',''),kind=coalesce(p_payload->>'kind','employee'),doctor_key=nullif(p_payload->>'doctor_key',''),finance_subject=nullif(p_payload->>'finance_subject',''),department=coalesce(p_payload->>'department',''),job_title=coalesce(p_payload->>'job_title',''),branch=coalesce(p_payload->>'branch',''),manager_id=nullif(p_payload->>'manager_id','')::uuid,start_date=nullif(p_payload->>'start_date','')::date,end_date=nullif(p_payload->>'end_date','')::date,birth_date=nullif(p_payload->>'birth_date','')::date,emergency_name=coalesce(p_payload->>'emergency_name',''),emergency_phone=coalesce(p_payload->>'emergency_phone',''),status=coalesce(p_payload->>'status','active'),notes=coalesce(p_payload->>'notes',''),revision=revision+1,updated_at=now() where id=v returning to_jsonb(clinic_people.people.*) into afterj;
 elsif p_action='document' then
  if not m then raise exception 'إضافة المستندات لإدارة الموارد البشرية';end if;
  insert into clinic_people.documents(person_id,title,document_url,expires_on,created_by) values(pid,p_payload->>'title',p_payload->>'document_url',nullif(p_payload->>'expires_on','')::date,me) returning id,to_jsonb(clinic_people.documents.*) into v,afterj;
 elsif p_action='request' then
  if not clinic_people.visible(pid) or not exists(select 1 from clinic_people.people where id=pid and status<>'ended') then raise exception 'ملف الموظف غير متاح';end if;
  if p_payload->>'kind'='leave_credit' and not m then raise exception 'إضافة رصيد الإجازات للموارد البشرية';end if;
  if p_payload->>'kind' in ('leave','leave_credit') and ((p_payload->>'units')::numeric>1+(p_payload->>'to_date')::date-(p_payload->>'from_date')::date or extract(year from (p_payload->>'from_date')::date)<>extract(year from (p_payload->>'to_date')::date)) then raise exception 'راجع عدد أيام الإجازة وسنة الرصيد';end if;
  insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,created_by,leave_type,notice_reason) values(pid,p_payload->>'kind',(p_payload->>'from_date')::date,(p_payload->>'to_date')::date,(p_payload->>'units')::numeric,p_payload->>'note',me,case when p_payload->>'kind'='leave' then coalesce(nullif(p_payload->>'leave_type',''),'annual') end,nullif(trim(coalesce(p_payload->>'notice_reason','')),'')) returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 elsif p_action='request_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.status<>'pending' or r.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الطلب يحتاج مراجعًا آخر وسبب القرار';end if;
  perform 1 from clinic_people.people where id=r.person_id for update;
  if p_payload->>'decision'='approved' and r.kind='leave' then
   -- Leave rules (20261116100000): only annual and casual leave use the annual balance (Labor Law 14/2025 art. 128).
   -- unpaid leave balance 20261117020000: every leave type except excused uses one yearly unpaid balance; over it → owner-level only.
   if r.leave_type<>'excused' then
    select clinic_people.leave_allowance(extract(year from r.from_date)::int)+coalesce(sum(case when kind='leave_credit' then units when kind='leave' and leave_type<>'excused' then -units else 0 end),0) into balance from clinic_people.requests where person_id=r.person_id and status='approved' and extract(year from from_date)=extract(year from r.from_date);
    if balance<r.units and not clinic_people.is_owner_level() then raise exception 'الطلب أكتر من رصيد الأجازات (المتاح % يوم)؛ محتاج اعتماد المدير العام أو السوبر أدمن',greatest(balance,0);end if;
   end if;
   -- Out-of-rule requests: the reviewer's reason is the written exception. Sick leave without a certificate within 48 h,
   -- late sick leave and excused absences need an owner-level reviewer (super admin or general manager).
   brk:=r.rule_breaks||case when r.leave_type='sick' and (r.certificate_url is null or r.certificate_at>r.created_at+interval '48 hours') then array['no_certificate'] else '{}'::text[] end||case when r.leave_type<>'excused' and balance<r.units then array['over_balance'] else '{}'::text[] end;
   if brk&&array['sick_retroactive','no_certificate','excused'] and not clinic_people.is_owner_level() then raise exception 'الطلب ده محتاج اعتماد استثنائي من المدير العام أو السوبر أدمن (%)',array_to_string(clinic_people.leave_break_labels(brk),'، ');end if;
   if exists(select 1 from clinic_people.requests where person_id=r.person_id and kind='leave' and status='approved' and daterange(from_date,to_date,'[]')&&daterange(r.from_date,r.to_date,'[]')) then raise exception 'توجد إجازة متداخلة';end if;
  end if;
  prior:=to_jsonb(r);update clinic_people.requests set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note',exception_by=case when p_payload->>'decision'='approved' and cardinality(coalesce(brk,'{}'))>0 then me end where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
  if p_payload->>'decision'='approved' and r.kind='leave' then perform clinic_people.leave_refund(r.id,me);select to_jsonb(q) into afterj from clinic_people.requests q where q.id=r.id;end if;
 elsif p_action='attendance' then
  if not m then raise exception 'تسجيل الحضور للموارد البشرية';end if;
  insert into clinic_people.attendance(person_id,day,scheduled_start,scheduled_end,actual_start,actual_end,note,created_by) values(pid,(p_payload->>'day')::date,(p_payload->>'scheduled_start')::timestamptz,(p_payload->>'scheduled_end')::timestamptz,nullif(p_payload->>'actual_start','')::timestamptz,nullif(p_payload->>'actual_end','')::timestamptz,coalesce(p_payload->>'note',''),me) returning id,to_jsonb(clinic_people.attendance.*) into v,afterj;
 elsif p_action='attendance_review' then
  if not m then raise exception 'المراجعة للموارد البشرية';end if;
  select * into a from clinic_people.attendance where id=(p_payload->>'id')::uuid for update;
  if not found or a.status<>'pending' or a.created_by=me or length(trim(coalesce(p_payload->>'review_note','')))<3 or p_payload->>'decision' not in ('approved','rejected') then raise exception 'الحضور يحتاج مراجعًا آخر وسبب القرار';end if;
  prior:=to_jsonb(a);update clinic_people.attendance set status=p_payload->>'decision',reviewed_by=me,review_note=p_payload->>'review_note' where id=a.id returning id,to_jsonb(clinic_people.attendance.*) into v,afterj;
 elsif p_action='sick_certificate' then
  select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid for update;
  if not found or r.kind<>'leave' or r.leave_type<>'sick' or r.status<>'pending' or not clinic_people.visible(r.person_id) then raise exception 'اختر إجازة مرضية قيد المراجعة';end if;
  if coalesce(p_payload->>'certificate_url','') !~ '^https://[^[:space:]]{8,}$' then raise exception 'الصق رابط الشهادة الطبية (يبدأ بـ https://)';end if;
  prior:=to_jsonb(r);update clinic_people.requests set certificate_url=p_payload->>'certificate_url',certificate_at=now() where id=r.id returning id,to_jsonb(clinic_people.requests.*) into v,afterj;
 else raise exception 'إجراء غير متاح';end if;
 insert into clinic_people.audit(actor_id,action,record_id,before_data,after_data) values(me,p_action,v,prior,afterj);return v;
end $function$;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.guard_admin_changes()') is null or md5(pg_get_functiondef('public.guard_admin_changes()'::regprocedure)) <> '69bff076119ee7787c23548fc5833a3f' then raise exception 'نص الدالة public.guard_admin_changes على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_offboarding_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_offboarding_command(text,jsonb)'::regprocedure)) <> '55c4e41aed79556a261c215ef9f29c39' then raise exception 'نص الدالة public.hr_offboarding_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_offboarding_lock_due()') is null or md5(pg_get_functiondef('public.hr_offboarding_lock_due()'::regprocedure)) <> 'effbe7c5be8d93c41eff77b0dc2cc1b9' then raise exception 'نص الدالة public.hr_offboarding_lock_due على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.guard_admin_changes
-- grant-decision: public.hr_offboarding_command
-- grant-decision: public.hr_offboarding_lock_due
CREATE OR REPLACE FUNCTION public.guard_admin_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o jsonb;
    n jsonb;
      k text;
      begin
        if public.is_super() then return new; end if;
          if new.role is distinct from old.role or new.active is distinct from old.active then
              raise exception 'غير مسموح بتغيير الدور أو الحالة';
                end if;
                  if old.user_id is not null and new.user_id is distinct from old.user_id then
                      raise exception 'غير مسموح بتغيير ربط الحساب';
                        end if;
                          o := to_jsonb(old);
                            n := to_jsonb(new);
                              for k in select jsonb_object_keys(n) loop
                                  if (k like 'has\_%' or k like 'can\_%' or k = 'is_system_identity')
                                         and (n -> k) is distinct from (o -> k) then
                                               raise exception 'غير مسموح بتغيير الصلاحيات (%)', k;
                                                   end if;
                                                     end loop;
                                                       return new;
                                                       end $function$;
CREATE OR REPLACE FUNCTION public.hr_offboarding_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  c clinic_people.offboarding_cases%rowtype; p clinic_people.people%rowtype; l clinic_people.offboarding_lines%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  r text; d date; amt numeric; net jsonb; tid uuid; key text; n integer; bal numeric; due numeric; adv numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;

  if p_action = 'open' then
    if not clinic_people.manage() then raise exception 'فتح إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if rid is not null then select id into v from clinic_people.offboarding_cases where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = nullif(p_payload->>'person_id', '')::uuid for update;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if exists(select 1 from clinic_people.offboarding_cases where person_id = p.id and status not in ('completed', 'cancelled')) then raise exception 'يوجد إجراء إنهاء خدمة مفتوح لهذا الشخص'; end if;
    r := p_payload->>'reason'; if r not in ('resignation', 'termination', 'contract_end', 'other') then raise exception 'اختر سبب إنهاء الخدمة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    insert into clinic_people.offboarding_cases(request_id, person_id, last_day, reason, reason_note, created_by) values (rid, p.id, d, r, trim(coalesce(p_payload->>'reason_note', '')), me) returning id, to_jsonb(offboarding_cases.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_open', v, null, afterj);
    return v;
  end if;

  select * into c from clinic_people.offboarding_cases where id = v for update;
  if not found then raise exception 'الإجراء غير موجود'; end if;
  prior := to_jsonb(c);
  select * into p from clinic_people.people where id = c.person_id;

  if p_action = 'cancel' then
    if not clinic_people.manage() then raise exception 'إلغاء إنهاء الخدمة لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُلغى بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
    update clinic_people.offboarding_cases set status = 'cancelled', cancel_reason = trim(p_payload->>'reason'), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'change_last_day' then
    if not clinic_people.manage() then raise exception 'تعديل آخر يوم لإدارة الموارد البشرية'; end if;
    if c.status not in ('requested', 'sheet_ready') then raise exception 'لا يُعدَّل آخر يوم بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'last_day', '')::date;
    if d is null or d < today - 60 or d > today + 365 then raise exception 'راجع آخر يوم عمل'; end if;
    update clinic_people.offboarding_cases set last_day = d, status = 'requested', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'load_defaults' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    -- replace only the lines the system generated; manual lines and resolutions of manual lines are kept
    delete from clinic_people.offboarding_lines where case_id = c.id and source <> 'manual';
    key := p.doctor_key;
    if key is not null then
      insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by)
        select c.id, 'due_to_him', 'doctor_balance', 'رصيد الطبيب المستحق (حساب الطبيب)' || case when ob.id = public.default_branch_id() then '' else ' — ' || ob.name end, ob_amt.due_b, me
          from public.inventory_branches ob cross join lateral (select greatest(0, coalesce(clinic_finance.doctor_balance(key, array[ob.id]), 0)) due_b) ob_amt
         where ob_amt.due_b > 0 order by (ob.id = public.default_branch_id()) desc, ob.name;
    end if;
    if p.finance_subject is not null then
      due := greatest(0, coalesce(clinic_finance.employee_due(p.finance_subject), 0));
      if due > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_to_him', 'payroll', 'صافي مرتبات مستحقة لم تُصرف', due, me); end if;
      adv := greatest(0, coalesce(clinic_finance.employee_advance(p.finance_subject), 0));
      if adv > 0 then insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, created_by) values (c.id, 'due_on_him', 'advance', 'سلف غير مستردة', adv, me); end if;
    end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, ref_id, resolution, created_by)
      select c.id, 'custody', 'custody', i.item_name || ' (' || i.code || ')' || case when i.status = 'with_holder' then '' when i.status = 'lost' then ' — مفقودة' else ' — تالفة' end, i.value, i.id, 'pending', me
      from clinic_people.custody_items i where i.holder_id = c.person_id and i.status in ('with_holder', 'lost', 'damaged');
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'add_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    r := p_payload->>'kind'; if r not in ('due_to_him', 'due_on_him', 'custody', 'document') then raise exception 'نوع البند غير معروف'; end if;
    amt := coalesce(nullif(p_payload->>'amount', '')::numeric, 0);
    if amt < 0 or amt >= 100000000 or amt <> round(amt, 2) then raise exception 'راجع المبلغ'; end if;
    if length(trim(coalesce(p_payload->>'label', ''))) < 2 then raise exception 'اكتب وصف البند'; end if;
    if r = 'document' then amt := 0; end if;
    insert into clinic_people.offboarding_lines(case_id, kind, source, label, amount, resolution, created_by)
      values (c.id, r, 'manual', trim(p_payload->>'label'), amt, case when r in ('custody', 'document') then 'pending' else 'counted' end, me);
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'remove_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    delete from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id and source = 'manual';
    if not found then raise exception 'يُحذف البند اليدوي فقط؛ للبند التلقائي استخدم «تحميل البيانات» من جديد'; end if;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'resolve_line' then
    perform clinic_finance.require_access('create');
    if c.status not in ('requested', 'sheet_ready') then raise exception 'الكشف مغلق للتعديل'; end if;
    select * into l from clinic_people.offboarding_lines where id = nullif(p_payload->>'line_id', '')::uuid and case_id = c.id for update;
    if not found or l.kind not in ('custody', 'document') then raise exception 'البند لا يحتاج معالجة'; end if;
    r := p_payload->>'resolution';
    if r not in ('returned', 'deducted', 'waived') or (r = 'deducted' and l.kind = 'document') then raise exception 'اختر معالجة صحيحة للبند'; end if;
    if r = 'deducted' and l.amount <= 0 then raise exception 'لا تُخصم عهدة بلا قيمة'; end if;
    if r = 'waived' and length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب التنازل'; end if;
    update clinic_people.offboarding_lines set resolution = r, resolution_note = trim(coalesce(p_payload->>'note', '')) where id = l.id;
    update clinic_people.offboarding_cases set status = 'requested', sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'submit_sheet' then
    perform clinic_finance.require_access('create');
    if c.status <> 'requested' then raise exception 'الكشف مرسل أو مغلق'; end if;
    if not exists(select 1 from clinic_people.offboarding_lines where case_id = c.id) then raise exception 'حمّل بيانات الكشف أو أضف بندًا قبل الإرسال'; end if;
    update clinic_people.offboarding_cases set status = 'sheet_ready', sheet_by = me, sheet_at = now(), return_note = '', revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'return_sheet' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if length(trim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب سبب إعادة الكشف'; end if;
    update clinic_people.offboarding_cases set status = 'requested', return_note = trim(p_payload->>'note'), sheet_by = null, sheet_at = null, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'approve' then
    perform clinic_finance.require_access('review');
    if c.status <> 'sheet_ready' then raise exception 'لا يوجد كشف بانتظار الاعتماد'; end if;
    if c.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الكشف تغير؛ أعد تحميله قبل الاعتماد'; end if;
    if me = c.created_by or me = c.sheet_by then raise exception 'لا يعتمد المخالصة من فتح الإجراء أو أعدّ الكشف'; end if;
    if exists(select 1 from clinic_people.offboarding_lines where case_id = c.id and resolution = 'pending') then raise exception 'عالج كل العهد والمستندات (تسليم أو خصم أو تنازل) قبل الاعتماد'; end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'settlement' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للمخالصة'; end if;
    net := clinic_people.offboarding_net(c.id);
    update clinic_people.offboarding_cases set status = 'approved', approved_by = me, approved_at = now(), net_to_him = (net->>'to_him')::numeric, net_on_him = (net->>'on_him')::numeric, net_amount = (net->>'net')::numeric,
      settlement_template_id = tid, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'upload_signed' then
    if not clinic_people.manage() then raise exception 'رفع المخالصة الموقعة لإدارة الموارد البشرية'; end if;
    if c.status <> 'approved' then raise exception 'ارفع الملف بعد اعتماد المخالصة'; end if;
    if coalesce(p_payload->>'url', '') !~ '^https://' or length(p_payload->>'url') > 2000 then raise exception 'رابط الملف الموقع غير صحيح (يبدأ بـ https://)'; end if;
    update clinic_people.offboarding_cases set status = 'signed', signed_url = p_payload->>'url', signed_by = me, signed_at = now(), revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'record_payment' then
    perform clinic_finance.require_access('create');
    if c.status not in ('approved', 'signed') then raise exception 'سجّل الصرف بعد اعتماد المخالصة'; end if;
    if length(trim(coalesce(p_payload->>'reference', ''))) < 2 then raise exception 'اكتب مرجع صرف صافي المخالصة'; end if;
    d := coalesce(nullif(p_payload->>'paid_on', '')::date, today);
    update clinic_people.offboarding_cases set payment_reference = trim(p_payload->>'reference'), paid_on = d, paid_by = me, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'issue_certificate' then
    if not clinic_people.manage() then raise exception 'شهادة الخبرة لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'لا تصدر الشهادة قبل اعتماد المخالصة'; end if;
    if c.signed_url is null then
      -- HARD BLOCK: the certificate unlocks only after the signed settlement file; the single exception is the owner role with a recorded reason
      if not public.has_role('super_admin') then raise exception 'لا تصدر شهادة الخبرة قبل رفع المخالصة الموقعة'; end if;
      if length(trim(coalesce(p_payload->>'override_reason', ''))) < 5 then raise exception 'استثناء المالك يحتاج سببًا مكتوبًا'; end if;
    end if;
    select id into tid from clinic_people.offboarding_templates where kind = 'certificate' and status = 'published';
    if tid is null then raise exception 'لا يوجد نص منشور للشهادة'; end if;
    update clinic_people.offboarding_cases set cert_issued_at = coalesce(cert_issued_at, now()), cert_issued_by = coalesce(cert_issued_by, me), cert_template_id = tid,
      cert_override_reason = case when c.signed_url is null then trim(p_payload->>'override_reason') else cert_override_reason end,
      cert_override_by = case when c.signed_url is null then me else cert_override_by end, revision = revision + 1, updated_at = now() where id = c.id;

  elsif p_action = 'stop_insurance' then
    if not clinic_people.manage() then raise exception 'إيقاف التأمينات لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed', 'completed') then raise exception 'أوقف التأمينات بعد اعتماد المخالصة'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d > today + 31 then raise exception 'راجع تاريخ إيقاف التأمينات'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(d, started_on), stop_reference = trim(coalesce(p_payload->>'reference', '')),
      notification_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    get diagnostics n = row_count;
    update clinic_people.offboarding_cases set insurance_stopped_on = d, insurance_reference = trim(coalesce(p_payload->>'reference', '')), insurance_deadline = nullif(p_payload->>'deadline', '')::date, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('stopped_enrollments', n);

  elsif p_action = 'complete' then
    if not clinic_people.manage() then raise exception 'إغلاق ملف الموظف لإدارة الموارد البشرية'; end if;
    if c.status not in ('approved', 'signed') then raise exception 'أغلق الملف بعد اعتماد المخالصة'; end if;
    if c.signed_url is null and c.cert_override_reason is null then raise exception 'ارفع المخالصة الموقعة أولًا (أو استثناء مسجّل من المالك)'; end if;
    if c.paid_on is null and coalesce(c.net_amount, 0) > 0 then raise exception 'سجّل صرف صافي المخالصة قبل إغلاق الملف'; end if;
    key := coalesce(p.doctor_key, p.code);
    update clinic_finance.doctor_contracts set valid_to = c.last_day where status = 'active' and doctor_key = key and valid_from <= c.last_day and valid_to > c.last_day;
    get diagnostics n = row_count;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = greatest(c.last_day, started_on), stop_reference = 'أُوقف عند إغلاق ملف الموظف', revision = revision + 1, updated_at = now() where person_id = c.person_id and status = 'active';
    update clinic_people.people set status = 'ended', end_date = c.last_day where id = c.person_id;
    update clinic_people.offboarding_cases set status = 'completed', completed_at = now(), completed_by = me, revision = revision + 1, updated_at = now() where id = c.id;
    afterj := jsonb_build_object('contracts_closed', n);
    if c.last_day <= today and p.admin_id is not null then
      update public.admins set active = false where id = p.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
    end if;

  else
    raise exception 'إجراء غير متاح';
  end if;

  select to_jsonb(x) || coalesce(afterj, '{}'::jsonb) into afterj from clinic_people.offboarding_cases x where id = c.id;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'offboarding_' || p_action, c.id, prior, afterj);
  return c.id;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_offboarding_lock_due()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare n integer := 0; c record; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.offboarding_view() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  for c in select o.id, p.admin_id from clinic_people.offboarding_cases o join clinic_people.people p on p.id = o.person_id where o.status = 'completed' and o.last_day <= today and p.admin_id is not null loop
    if exists(select 1 from public.admins where id = c.admin_id and active) then
      update public.admins set active = false where id = c.admin_id;
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (public.my_admin_id(), 'offboarding_lock_account', c.id, jsonb_build_object('active', true), jsonb_build_object('active', false));
      n := n + 1;
    end if;
  end loop;
  return n;
end $function$;
drop function clinic_people.leaver_account(uuid);
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.money_strip_keys(jsonb,text)') is null or md5(pg_get_functiondef('public.money_strip_keys(jsonb,text)'::regprocedure)) <> '4bfb88e179db9b03f3331dd666f7f1be' then raise exception 'نص الدالة public.money_strip_keys على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_insurance_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_insurance_command(text,jsonb)'::regprocedure)) <> '103f434eabbadc3baf260bff370f9e6e' then raise exception 'نص الدالة public.hr_insurance_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_custody_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_custody_command(text,jsonb)'::regprocedure)) <> '8ec0e63f8e863da4a2478f6c77ea6c55' then raise exception 'نص الدالة public.hr_custody_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if to_regprocedure('public.hr_tax_command(text,jsonb)') is null or md5(pg_get_functiondef('public.hr_tax_command(text,jsonb)'::regprocedure)) <> '3b9f6e063893d082b066fea9c61d5368' then raise exception 'نص الدالة public.hr_tax_command على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.money_strip_keys
-- grant-decision: public.hr_insurance_command
-- grant-decision: public.hr_custody_command
-- grant-decision: public.hr_tax_command
CREATE OR REPLACE FUNCTION public.money_strip_keys(j jsonb, p_pat text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, public.money_strip_keys(e.value, p_pat)) from jsonb_each(j) e
      where not (e.key ~* p_pat
                 and e.key !~* '(^|_)(days?|hours?|minutes?|months?|count|counts|percent|pct|no|number|id|date|at|qty|quantity|units?)($|_)'
                 and (jsonb_typeof(e.value) = 'number' or (jsonb_typeof(e.value) = 'string' and e.value #>> '{}' ~ '^-?[0-9]+(\.[0-9]+)?$')))), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(public.money_strip_keys(a.v, p_pat) order by a.n) from jsonb_array_elements(j) with ordinality a(v, n)), '[]'::jsonb)
    else j end
$function$;
CREATE OR REPLACE FUNCTION public.hr_insurance_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  e clinic_people.insurance_enrollments%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid;
  rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  pid uuid := nullif(p_payload->>'person_id', '')::uuid;
  nt text := trim(coalesce(p_payload->>'note', ''));
  ded numeric; share numeric; d date; dl date;
  prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل التأمينات لإدارة الموارد البشرية'; end if;
  if p_action not in ('create', 'update', 'stop') then raise exception 'إجراء غير متاح'; end if;

  if p_action = 'create' then
    if rid is not null then select id into v from clinic_people.insurance_enrollments where request_id = rid; if found then return v; end if; end if;
    if not exists(select 1 from clinic_people.people where id = pid and status <> 'ended') then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if coalesce(p_payload->>'insurance_type', '') not in ('social', 'medical') then raise exception 'اختر نوع التأمين'; end if;
    ded := coalesce(nullif(p_payload->>'employee_deduction', '')::numeric, 0); share := coalesce(nullif(p_payload->>'center_share', '')::numeric, 0);
    if ded < 0 or share < 0 or ded >= 100000000 or share >= 100000000 or ded::text in ('NaN', 'Infinity') or share::text in ('NaN', 'Infinity') or ded <> round(ded, 2) or share <> round(share, 2) then raise exception 'راجع قيمة الاستقطاع وحصة المركز'; end if;
    d := nullif(p_payload->>'started_on', '')::date; if d is null then raise exception 'اكتب تاريخ بدء الاشتراك'; end if;
    if exists(select 1 from clinic_people.insurance_enrollments where person_id = pid and insurance_type = p_payload->>'insurance_type' and status = 'active') then raise exception 'للموظف اشتراك قائم من نفس النوع؛ أوقفه أولًا'; end if;
    if exists(select 1 from clinic_people.insurance_enrollments x where x.person_id = pid and x.insurance_type = p_payload->>'insurance_type' and x.stopped_on >= d) then raise exception 'يتداخل مع اشتراك سابق من نفس النوع'; end if;
    insert into clinic_people.insurance_enrollments(request_id, person_id, insurance_type, insurance_number, employee_deduction, center_share, started_on, note, created_by)
      values (rid, pid, p_payload->>'insurance_type', trim(coalesce(p_payload->>'insurance_number', '')), ded, share, d, nt, me) returning id, to_jsonb(insurance_enrollments.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'insurance_create', v, null, afterj);
    return v;
  end if;

  if v is null then raise exception 'اختر الاشتراك'; end if;
  select * into e from clinic_people.insurance_enrollments where id = v for update;
  if not found then raise exception 'الاشتراك غير موجود'; end if;
  if e.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'الاشتراك تغير؛ أعد تحميله قبل الحفظ'; end if;
  prior := to_jsonb(e);

  if p_action = 'update' then
    dl := nullif(p_payload->>'notification_deadline', '')::date;
    if e.status = 'stopped' then
      -- a stopped enrollment keeps its amounts (they are history); only the notification details may be completed
      update clinic_people.insurance_enrollments set stop_reference = coalesce(p_payload->>'stop_reference', stop_reference), notification_deadline = dl,
        insurance_number = trim(coalesce(p_payload->>'insurance_number', insurance_number)), note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
    else
      ded := coalesce(nullif(p_payload->>'employee_deduction', '')::numeric, 0); share := coalesce(nullif(p_payload->>'center_share', '')::numeric, 0);
      if ded < 0 or share < 0 or ded >= 100000000 or share >= 100000000 or ded::text in ('NaN', 'Infinity') or share::text in ('NaN', 'Infinity') or ded <> round(ded, 2) or share <> round(share, 2) then raise exception 'راجع قيمة الاستقطاع وحصة المركز'; end if;
      if (ded is distinct from e.employee_deduction or share is distinct from e.center_share) and length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب تغيير المبلغ'; end if;
      update clinic_people.insurance_enrollments set insurance_number = trim(coalesce(p_payload->>'insurance_number', insurance_number)), employee_deduction = ded, center_share = share,
        note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
    end if;
  else -- stop
    if e.status <> 'active' then raise exception 'الاشتراك موقوف بالفعل'; end if;
    d := nullif(p_payload->>'stopped_on', '')::date;
    if d is null or d < e.started_on then raise exception 'تاريخ الإيقاف قبل تاريخ البدء'; end if;
    if d > today + 31 then raise exception 'تاريخ الإيقاف بعيد جدًا عن اليوم'; end if;
    update clinic_people.insurance_enrollments set status = 'stopped', stopped_on = d, stop_reference = trim(coalesce(p_payload->>'stop_reference', '')),
      notification_deadline = nullif(p_payload->>'notification_deadline', '')::date, note = coalesce(nullif(nt, ''), note), revision = revision + 1, updated_at = now() where id = v;
  end if;
  select to_jsonb(x) into afterj from clinic_people.insurance_enrollments x where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'insurance_' || p_action, v, prior, afterj);
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_custody_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  today date := (now() at time zone 'Africa/Cairo')::date;
  it clinic_people.custody_items%rowtype;
  hp clinic_people.people%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid;
  hid uuid := nullif(p_payload->>'holder_id', '')::uuid;
  rid uuid := nullif(p_payload->>'request_id', '')::uuid;
  act text := p_action;
  nt text := trim(coalesce(p_payload->>'note', ''));
  d date;
  val numeric;
  prior jsonb;
  afterj jsonb;
  mv_from uuid;
  mv_to uuid;
  mv_date date;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل العهد لإدارة الموارد البشرية'; end if;
  if act not in ('create', 'issue', 'transfer', 'return', 'lost', 'damaged', 'update') then raise exception 'إجراء غير متاح'; end if;

  if act = 'create' then
    if rid is not null then select id into v from clinic_people.custody_items where request_id = rid; if found then return v; end if; end if;
    if length(trim(coalesce(p_payload->>'item_name', ''))) < 2 then raise exception 'اكتب اسم البند'; end if;
    val := coalesce(nullif(p_payload->>'value', '')::numeric, 0);
    if val < 0 or val >= 100000000 or val::text in ('NaN', 'Infinity') then raise exception 'راجع قيمة العهدة'; end if;
    insert into clinic_people.custody_items(request_id, item_name, category, description, serial_ref, value, note, created_by)
      values (rid, trim(p_payload->>'item_name'), coalesce(nullif(p_payload->>'category', ''), 'other'), coalesce(p_payload->>'description', ''), coalesce(p_payload->>'serial_ref', ''), val, coalesce(p_payload->>'note', ''), me)
      returning * into it;
    v := it.id;
    insert into clinic_people.custody_movements(item_id, action, on_date, note, actor_id) values (v, 'create', today, nt, me);
    if hid is null then
      insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'custody_create', v, null, to_jsonb(it));
      return v;
    end if;
    -- created together with its first holder: continue as an issue
    act := 'issue';
    prior := to_jsonb(it);
  else
    if v is null then raise exception 'اختر البند'; end if;
    select * into it from clinic_people.custody_items where id = v for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if it.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'البند تغير؛ أعد تحميله قبل الحفظ'; end if;
    prior := to_jsonb(it);
  end if;

  if act = 'issue' or act = 'transfer' then
    if act = 'issue' and it.status <> 'in_store' then raise exception 'البند ليس في المخزن؛ استخدم التحويل أو الإرجاع'; end if;
    if act = 'transfer' and it.status <> 'with_holder' then raise exception 'التحويل من عهدة قائمة فقط'; end if;
    select * into hp from clinic_people.people where id = hid;
    if not found or hp.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    if hid is not distinct from it.holder_id then raise exception 'البند عند نفس الشخص بالفعل'; end if;
    d := coalesce(nullif(p_payload->>'issued_on', '')::date, today);
    if d > today then raise exception 'تاريخ التسليم لا يكون في المستقبل'; end if;
    mv_from := it.holder_id; mv_to := hid; mv_date := d;
    update clinic_people.custody_items set status = 'with_holder', holder_id = hid, came_from_id = it.holder_id,
      came_from_note = case when it.holder_id is null then coalesce(nullif(trim(p_payload->>'came_from_note'), ''), 'المخزن') else '' end,
      issued_on = d, returned_on = null, revision = revision + 1, updated_at = now() where id = v;
  elsif act = 'return' then
    if it.status = 'in_store' then raise exception 'البند في المخزن بالفعل'; end if;
    d := coalesce(nullif(p_payload->>'returned_on', '')::date, today);
    if d > today then raise exception 'تاريخ الإرجاع لا يكون في المستقبل'; end if;
    if it.issued_on is not null and d < it.issued_on then raise exception 'تاريخ الإرجاع قبل تاريخ التسليم'; end if;
    mv_from := it.holder_id; mv_to := null; mv_date := d;
    update clinic_people.custody_items set status = 'in_store', holder_id = null, came_from_id = it.holder_id, came_from_note = '',
      returned_on = d, revision = revision + 1, updated_at = now() where id = v;
  elsif act in ('lost', 'damaged') then
    if it.status <> 'with_holder' then raise exception 'التسجيل من عهدة قائمة فقط'; end if;
    if length(nt) < 3 then raise exception 'اكتب سبب الفقد أو التلف'; end if;
    mv_from := it.holder_id; mv_to := it.holder_id; mv_date := today;
    update clinic_people.custody_items set status = act, revision = revision + 1, updated_at = now() where id = v;
  elsif act = 'update' then
    if length(trim(coalesce(p_payload->>'item_name', ''))) < 2 then raise exception 'اكتب اسم البند'; end if;
    val := coalesce(nullif(p_payload->>'value', '')::numeric, 0);
    if val < 0 or val >= 100000000 or val::text in ('NaN', 'Infinity') then raise exception 'راجع قيمة العهدة'; end if;
    if val is distinct from it.value and length(nt) < 3 then raise exception 'اكتب سبب تغيير القيمة'; end if;
    mv_from := null; mv_to := null; mv_date := today;
    update clinic_people.custody_items set item_name = trim(p_payload->>'item_name'), category = coalesce(nullif(p_payload->>'category', ''), category),
      description = coalesce(p_payload->>'description', description), serial_ref = coalesce(p_payload->>'serial_ref', serial_ref), value = val,
      note = coalesce(p_payload->>'note', note), revision = revision + 1, updated_at = now() where id = v;
  end if;

  insert into clinic_people.custody_movements(item_id, action, from_person_id, to_person_id, on_date, note, actor_id) values (v, act, mv_from, mv_to, mv_date, nt, me);
  select to_jsonb(c) into afterj from clinic_people.custody_items c where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'custody_' || p_action, v, prior, afterj);
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.hr_tax_command(p_action text, p_payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid := public.my_admin_id();
  cur date := date_trunc('month', (now() at time zone 'Africa/Cairo')::date)::date;
  e clinic_people.tax_entries%rowtype; p clinic_people.people%rowtype;
  v uuid := nullif(p_payload->>'id', '')::uuid; rid uuid := nullif(p_payload->>'request_id', '')::uuid; pid uuid := nullif(p_payload->>'person_id', '')::uuid;
  t text := coalesce(nullif(p_payload->>'tax_type', ''), 'salary_income'); m date; amt numeric; base numeric; prior jsonb; afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if not clinic_people.manage() then raise exception 'سجل الضريبة لإدارة الموارد البشرية'; end if;
  if p_action not in ('create', 'update') then raise exception 'إجراء غير متاح'; end if;
  if not exists(select 1 from clinic_finance.tax_types where code = t and active) then raise exception 'نوع الضريبة غير متاح'; end if;
  amt := coalesce(nullif(p_payload->>'amount', '')::numeric, -1);
  if amt < 0 or amt >= 100000000 or amt::text in ('NaN', 'Infinity') or amt <> round(amt, 2) then raise exception 'راجع مبلغ الضريبة المستقطعة'; end if;
  base := nullif(p_payload->>'taxable_base', '')::numeric;
  if base is not null and (base < 0 or base >= 100000000 or base <> round(base, 2)) then raise exception 'راجع الوعاء الخاضع'; end if;

  if p_action = 'create' then
    if rid is not null then select id into v from clinic_people.tax_entries where request_id = rid; if found then return v; end if; end if;
    select * into p from clinic_people.people where id = pid;
    if not found or p.status = 'ended' then raise exception 'اختر موظفًا مستمرًا في العمل'; end if;
    m := date_trunc('month', nullif(p_payload->>'month', '')::date)::date;
    if m is null or m > cur then raise exception 'اختر شهرًا لم يتجاوز الشهر الحالي'; end if;
    if exists(select 1 from clinic_people.tax_entries where person_id = pid and month = m and tax_type = t) then raise exception 'مسجل لهذا الموظف في هذا الشهر؛ عدّل السجل الموجود'; end if;
    if p.finance_subject is not null and exists(select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.payload->>'month' = m::text and b.status in ('pending', 'approved')) then
      raise exception 'يوجد استحقاق مرتب لهذا الشهر؛ الضريبة تُدخل قبل إرسال المرتب أو تُصحَّح بقيد تصحيح';
    end if;
    insert into clinic_people.tax_entries(request_id, person_id, month, tax_type, amount, taxable_base, reference, note, created_by)
      values (rid, pid, m, t, amt, base, trim(coalesce(p_payload->>'reference', '')), trim(coalesce(p_payload->>'note', '')), me) returning id, to_jsonb(tax_entries.*) into v, afterj;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'tax_create', v, null, afterj);
    return v;
  end if;

  select * into e from clinic_people.tax_entries where id = v for update;
  if not found then raise exception 'السجل غير موجود'; end if;
  if e.revision <> coalesce((p_payload->>'revision')::int, 0) then raise exception 'السجل تغير؛ أعد تحميله قبل الحفظ'; end if;
  if amt is distinct from e.amount and length(trim(coalesce(p_payload->>'reason', ''))) < 3 then raise exception 'اكتب سبب تغيير المبلغ'; end if;
  select * into p from clinic_people.people where id = e.person_id;
  if p.finance_subject is not null and exists(select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.payload->>'month' = e.month::text and b.status in ('pending', 'approved')) then
    raise exception 'يوجد استحقاق مرتب لهذا الشهر؛ لا يُعدَّل المبلغ بعد إرسال المرتب';
  end if;
  prior := to_jsonb(e);
  update clinic_people.tax_entries set amount = amt, taxable_base = base, reference = trim(coalesce(p_payload->>'reference', reference)), note = trim(coalesce(p_payload->>'note', note)), revision = revision + 1, updated_at = now() where id = v;
  select to_jsonb(x) into afterj from clinic_people.tax_entries x where id = v;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data) values (me, 'tax_update', v, prior, afterj);
  return v;
end $function$;
-- <<< rollback <<<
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
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_people.payroll_before_flex_shifts(uuid,date)') is null or md5(pg_get_functiondef('clinic_people.payroll_before_flex_shifts(uuid,date)'::regprocedure)) <> '90822731dca149ceee15586d33fa6146' then raise exception 'نص الدالة clinic_people.payroll_before_flex_shifts على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: clinic_people.payroll_before_flex_shifts
CREATE OR REPLACE FUNCTION clinic_people.payroll_before_flex_shifts(p_person uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare b jsonb; rate numeric; raw numeric; counted numeric; pay_on boolean; dt date; old_allow numeric; new_allow numeric; base numeric; old_ded numeric; gross numeric; ded numeric;
begin
  b := clinic_people.payroll_before_overtime_control(p_person, p_month);
  dt := (b->>'month')::date;
  select coalesce(r.overtime_hour, 0) into rate from clinic_people.pay_rules r where r.id = (b->>'rule_id')::uuid;
  raw := coalesce((b->>'overtime_hours')::numeric, 0);
  counted := round(clinic_people.overtime_counted_hours(p_person, dt, (dt + interval '1 month' - interval '1 day')::date), 2);
  select pay_enabled into pay_on from clinic_people.overtime_settings where id;
  old_allow := coalesce((b->>'allowance')::numeric, 0);
  new_allow := round(old_allow - raw * coalesce(rate, 0) + case when pay_on then counted * coalesce(rate, 0) else 0 end, 2);
  base := coalesce((b->>'base')::numeric, 0);
  old_ded := coalesce((b->>'salary_deduction')::numeric, 0);
  gross := base + new_allow;
  ded := least(old_ded, gross);
  return b || jsonb_build_object('overtime_hours_recorded', raw, 'overtime_hours', counted, 'overtime_pay_enabled', coalesce(pay_on, false),
    'overtime_pay', case when pay_on then round(counted * coalesce(rate, 0), 2) else 0 end,
    'allowance', new_allow, 'salary_deduction', ded, 'pre_tax_net', gross - ded);
end $function$;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.staff_rules();
drop table public.staff_rule_switches;
-- <<< rollback <<<
select pg_temp.say('the rollbacks give back every function and grant, letter for letter', not exists ((select * from _defs except select * from pg_temp.defs()) union all (select * from pg_temp.defs() except select * from _defs)), (select count(*) || ' functions' from _defs));
select lpad(n::text, 2, '0') as n, case when ok then 'PASS' else 'FAIL' end as result, step, detail from _r order by _r.n;
rollback;
