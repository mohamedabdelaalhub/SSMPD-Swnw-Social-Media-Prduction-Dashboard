-- «الخروج بدري» — owner 2026-12-04 (via main chat 7): «الدقايق الخروج بدري يتخصم … يجيلي تنبيه ان في موظف خرج بدري. اللي بيمشي
-- بدري يتخصم من مرتبه الا اذا بعت طلب واتوافق عليه. الخروج المبكر يتخصم بالدقيقة» + answers «الدقيقة تتخصم بسعر دقيقة التأخير
-- العادي» + «يتسامح، والخصم يبدأ من ربع ساعة وأكتر» + «5 دقايق» (20 min early → 5 deducted) + «موافق على شكل الخروج بدري»
-- (mockup docs/ui-references/mockups/hr-early-leave.html). راجعت قرارات المالك.
--
-- * clinic_people.early_leave_settings (one row): grace_min 15, rate_factor 1 (× the pay rule's late_minute), start_day 2026-12-06.
--   Changed only by the owner (public.report_target_is_approver()); every change is logged in early_leave_settings_log.
-- * Payroll: public.hr_payroll_calculate is wrapped (the current body moves to clinic_people.payroll_before_early_leave).
--   Per APPROVED attendance row of the month from start_day: early = scheduled_end − actual_end (minutes, floor);
--   deducted minutes = greatest(0, early − grace) — the same grace method as arrival lateness; amount = minutes × late_minute ×
--   rate_factor of the pay rule payroll already chose (rule_id). A day covered by an APPROVED 'permission' request is never
--   deducted. The amount is added to salary_deduction (capped at gross like the flex layer) and pre_tax_net follows.
--   New keys: early_leave_minutes, early_leave_days, early_leave_deduction. Rows with no exit punch already carry
--   actual_end = shift end (hr_attendance_from_punches), and mission rows the shift times, so they never count.
-- * Live detection (alerts / employee card), same punches rule as hr_attendance_range: first arrival → last exit punch (1/5)
--   up to shift end + 6 h, judged only once the shift end has passed (a mid-shift break is never an «early leave»);
--   leave / mission days are skipped. clinic_people.early_leave_live(from, to).
-- * Bell notices (personal_home_inbox, wrapped like the flex-shifts layer): owner / GM / super admin / HR get one notice per
--   day «N خرجوا بدري … من غير إذن» (today and yesterday); the employee gets «خرجت بدري N دقيقة يوم …» for the last 3 days
--   until an approved permission covers it. Only early ≥ grace and not covered by an approved permission.
-- * public.hr_early_leave(action, payload): list / ack («اطّلعت», hides the row for that viewer only) / mine / settings /
--   settings_set. The employee files the permission with the existing hr_command('request', kind 'permission'), reviewed by
--   someone else in the existing HR review.
-- Rollback: supabase/rollbacks/20261205130000_hr_early_leave.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.hr_payroll_calculate(uuid,date)') is null or to_regprocedure('clinic_people.payroll_before_flex_shifts(uuid,date)') is null
     or to_regprocedure('clinic_people.attendance_eval(date,timestamp with time zone)') is null
     or to_regprocedure('public.report_target_is_approver()') is null then
    raise exception 'طبّق الورديات المرنة والمرتبات والتارجت أولاً'; end if;
  if to_regclass('clinic_people.early_leave_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- 1. settings + log + acknowledgements
create table clinic_people.early_leave_settings(
  id boolean primary key default true check (id),
  grace_min integer not null default 15 check (grace_min between 0 and 120),
  rate_factor numeric(4,2) not null default 1 check (rate_factor > 0 and rate_factor <= 3),
  start_day date not null default date '2026-12-06',
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now());
insert into clinic_people.early_leave_settings default values;
create table clinic_people.early_leave_settings_log(
  id bigint generated always as identity primary key, admin_id uuid references public.admins(id), old_value jsonb not null, new_value jsonb not null,
  at timestamptz not null default now());
create table clinic_people.early_leave_acks(
  admin_id uuid not null references public.admins(id), person_id uuid not null references clinic_people.people(id), day date not null,
  at timestamptz not null default now(), primary key (admin_id, person_id, day));
alter table clinic_people.early_leave_settings enable row level security;
alter table clinic_people.early_leave_settings_log enable row level security;
alter table clinic_people.early_leave_acks enable row level security;
revoke all on clinic_people.early_leave_settings, clinic_people.early_leave_settings_log, clinic_people.early_leave_acks from public, anon, authenticated;

create function clinic_people.early_leave_viewer() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (coalesce(clinic_people.manage(), false) or public.report_target_is_approver()
    or public.has_role('super_admin') or public.has_role('general_manager'))
$$;

-- 2. live detection
create function clinic_people.early_leave_live(p_from date, p_to date)
returns table(person_id uuid, day date, exp_end timestamptz, last_out timestamptz, early_min integer, permitted boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with s as (select * from clinic_people.early_leave_settings where id),
  ev as (
    select g.d::date as day, e.person_id, e.exp_end, e.first_in, e.status
      from s, generate_series(greatest(p_from, s.start_day), p_to, interval '1 day') g(d), lateral clinic_people.attendance_eval(g.d::date, now()) e
     where e.first_in is not null and e.exp_end is not null and e.exp_end < now() and coalesce(e.status, '') not in ('leave', 'mission')),
  x as (
    select ev.*, (select max(d.ts) from clinic_people.device_punches d
        join clinic_people.device_user_map m on m.device_id = d.device_id and m.device_user_id = d.device_user_id
       where m.person_id = ev.person_id and d.punch in (1, 5) and d.ts >= ev.first_in and d.ts <= ev.exp_end + interval '6 hours') as last_out
      from ev)
  select x.person_id, x.day, x.exp_end, x.last_out, floor(extract(epoch from (x.exp_end - x.last_out)) / 60)::integer,
         exists (select 1 from clinic_people.requests r where r.person_id = x.person_id and r.kind = 'permission' and r.status = 'approved'
                  and x.day between r.from_date and r.to_date)
    from x where x.last_out is not null and x.last_out < x.exp_end
$$;
revoke all on function clinic_people.early_leave_viewer(), clinic_people.early_leave_live(date, date) from public, anon, authenticated;

-- 3. payroll
alter function public.hr_payroll_calculate(uuid, date) set schema clinic_people;
alter function clinic_people.hr_payroll_calculate(uuid, date) rename to payroll_before_early_leave;
revoke all on function clinic_people.payroll_before_early_leave(uuid, date) from public, anon, authenticated;
create function public.hr_payroll_calculate(p_person uuid, p_month date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b jsonb; dt date; st clinic_people.early_leave_settings; rate numeric; mins integer; days integer; amt numeric;
  base numeric; allow numeric; gross numeric; ded numeric;
begin
  b := clinic_people.payroll_before_early_leave(p_person, p_month);
  dt := (b->>'month')::date;
  if dt is null then return b; end if;
  select * into st from clinic_people.early_leave_settings where id;
  with a as (
    select floor(extract(epoch from (at.scheduled_end - at.actual_end)) / 60)::integer as em
      from clinic_people.attendance at
     where at.person_id = p_person and at.status = 'approved' and at.actual_end is not null and at.actual_end < at.scheduled_end
       and at.day between greatest(dt, st.start_day) and (dt + interval '1 month' - interval '1 day')::date
       and not exists (select 1 from clinic_people.requests r where r.person_id = p_person and r.kind = 'permission' and r.status = 'approved'
                        and at.day between r.from_date and r.to_date))
  select coalesce(sum(greatest(0, em - st.grace_min)), 0), count(*) filter (where em - st.grace_min > 0) into mins, days from a;
  if coalesce(mins, 0) = 0 then return b || jsonb_build_object('early_leave_minutes', 0, 'early_leave_days', 0, 'early_leave_deduction', 0); end if;
  select coalesce(r.late_minute, 0) into rate from clinic_people.pay_rules r where r.id = nullif(b->>'rule_id', '')::uuid;
  amt := round(mins * coalesce(rate, 0) * st.rate_factor, 2);
  base := coalesce((b->>'base')::numeric, 0);
  allow := coalesce((b->>'allowance')::numeric, 0);
  gross := base + allow;
  ded := least(coalesce((b->>'salary_deduction')::numeric, 0) + amt, gross);
  return b || jsonb_build_object('early_leave_minutes', mins, 'early_leave_days', days, 'early_leave_deduction', amt,
    'salary_deduction', ded, 'pre_tax_net', gross - ded);
end $$;
revoke all on function public.hr_payroll_calculate(uuid, date) from public, anon;
grant execute on function public.hr_payroll_calculate(uuid, date) to authenticated;

-- 4. RPC
create function public.hr_early_leave(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); today date := (now() at time zone 'Africa/Cairo')::date; st clinic_people.early_leave_settings;
  d1 date; d2 date; pid uuid; g integer; f numeric; old jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if jsonb_typeof(p_payload) <> 'object' then raise exception 'بيانات غير صالحة'; end if;
  select * into st from clinic_people.early_leave_settings where id;

  if p_action = 'list' then
    if not clinic_people.early_leave_viewer() then raise exception 'للمالك والمدير العام والموارد البشرية بس' using errcode = '42501'; end if;
    d2 := least(coalesce(nullif(p_payload->>'to', '')::date, today), today);
    d1 := coalesce(nullif(p_payload->>'from', '')::date, d2);
    if d1 > d2 or d2 - d1 > 31 then raise exception 'المدة من يوم لـ 31 يوم'; end if;
    return jsonb_build_object('from', d1, 'to', d2, 'grace', st.grace_min, 'start_day', st.start_day, 'can_settings', public.report_target_is_approver(),
      'rows', (select coalesce(jsonb_agg(jsonb_build_object('person_id', l.person_id, 'day', l.day, 'code', p.code, 'full_name', p.full_name,
          'department', p.department, 'exp_end', to_char(l.exp_end at time zone 'Africa/Cairo', 'HH24:MI'),
          'last_out', to_char(l.last_out at time zone 'Africa/Cairo', 'HH24:MI'), 'early_min', l.early_min,
          'deduct_min', case when l.permitted then 0 else greatest(0, l.early_min - st.grace_min) end, 'permitted', l.permitted,
          'acked', exists (select 1 from clinic_people.early_leave_acks k where k.admin_id = me and k.person_id = l.person_id and k.day = l.day))
          order by l.day desc, l.permitted, l.early_min desc), '[]'::jsonb)
        from clinic_people.early_leave_live(d1, d2) l join clinic_people.people p on p.id = l.person_id
       where l.early_min >= st.grace_min and p.status <> 'ended'));

  elsif p_action = 'ack' then
    if not clinic_people.early_leave_viewer() then raise exception 'للمالك والمدير العام والموارد البشرية بس' using errcode = '42501'; end if;
    pid := nullif(p_payload->>'person_id', '')::uuid; d1 := nullif(p_payload->>'day', '')::date;
    if pid is null or d1 is null or not exists (select 1 from clinic_people.people where id = pid) then raise exception 'اختار الموظف واليوم'; end if;
    insert into clinic_people.early_leave_acks(admin_id, person_id, day) values (me, pid, d1) on conflict do nothing;
    return jsonb_build_object('ok', true);

  elsif p_action = 'mine' then
    select p.id into pid from clinic_people.people p where p.admin_id = me and p.status <> 'ended';
    if pid is null then return jsonb_build_object('rows', '[]'::jsonb, 'grace', st.grace_min); end if;
    return jsonb_build_object('person_id', pid, 'grace', st.grace_min, 'start_day', st.start_day,
      'rows', (select coalesce(jsonb_agg(jsonb_build_object('day', l.day, 'exp_end', to_char(l.exp_end at time zone 'Africa/Cairo', 'HH24:MI'),
          'last_out', to_char(l.last_out at time zone 'Africa/Cairo', 'HH24:MI'), 'early_min', l.early_min,
          'deduct_min', case when l.permitted then 0 else greatest(0, l.early_min - st.grace_min) end, 'permitted', l.permitted,
          'pending', exists (select 1 from clinic_people.requests r where r.person_id = pid and r.kind = 'permission' and r.status = 'pending'
                              and l.day between r.from_date and r.to_date)) order by l.day desc), '[]'::jsonb)
        from clinic_people.early_leave_live(greatest(st.start_day, today - 31), today) l
       where l.person_id = pid and l.early_min >= st.grace_min));

  elsif p_action = 'settings' then
    if not clinic_people.early_leave_viewer() then raise exception 'للمالك والمدير العام والموارد البشرية بس' using errcode = '42501'; end if;
    return to_jsonb(st) - 'id' || jsonb_build_object('can_edit', public.report_target_is_approver());

  elsif p_action = 'settings_set' then
    if not public.report_target_is_approver() then raise exception 'إعدادات الخروج بدري للمالك بس' using errcode = '42501'; end if;
    g := coalesce(nullif(p_payload->>'grace_min', '')::int, st.grace_min);
    f := coalesce(nullif(p_payload->>'rate_factor', '')::numeric, st.rate_factor);
    if g < 0 or g > 120 then raise exception 'السماح من 0 لـ 120 دقيقة'; end if;
    if f <= 0 or f > 3 then raise exception 'المضاعف من 0.01 لـ 3'; end if;
    old := to_jsonb(st) - 'id';
    update clinic_people.early_leave_settings set grace_min = g, rate_factor = f, updated_by = me, updated_at = now() where id returning * into st;
    insert into clinic_people.early_leave_settings_log(admin_id, old_value, new_value) values (me, old, to_jsonb(st) - 'id');
    return to_jsonb(st) - 'id' || jsonb_build_object('can_edit', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.hr_early_leave(text, jsonb) from public, anon;
grant execute on function public.hr_early_leave(text, jsonb) to authenticated;

-- 5. bell notices (same merge pattern as 20261127130000 flex shifts)
create function clinic_people.early_leave_notices() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); today date := (now() at time zone 'Africa/Cairo')::date; st clinic_people.early_leave_settings;
  pid uuid; out_rows jsonb := '[]'::jsonb; mgr boolean; rows jsonb;
begin
  if me is null then return out_rows; end if;
  select * into st from clinic_people.early_leave_settings where id;
  if today < st.start_day then return out_rows; end if;
  mgr := clinic_people.early_leave_viewer();
  select p.id into pid from clinic_people.people p where p.admin_id = me and p.status <> 'ended';
  if not mgr and pid is null then return out_rows; end if;
  select coalesce(jsonb_agg(to_jsonb(l)), '[]'::jsonb) into rows
    from clinic_people.early_leave_live(today - case when mgr then 1 else 2 end, today) l
    join clinic_people.people p on p.id = l.person_id and p.status <> 'ended'
   where l.early_min >= st.grace_min and not l.permitted and (mgr or l.person_id = pid);
  if mgr then
    select out_rows || coalesce(jsonb_agg(jsonb_build_object('key', 'hr_early:' || g.day || ':' || g.n, 'type', 'hr_early', 'id', g.day::text, 'at', g.at,
        'native_read', false,
        'message', g.n || case when g.n = 1 then ' خرج بدري ' else ' خرجوا بدري ' end || case when g.day = today then 'النهارده' else 'يوم ' || to_char(g.day, 'DD/MM') end
                   || ' من غير إذن — ربع ساعة أو أكتر',
        'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = 'hr_early:' || g.day || ':' || g.n))), '[]'::jsonb)
      into out_rows
      from (select (e->>'day')::date as day, count(*) n, max((e->>'exp_end')::timestamptz) at from jsonb_array_elements(rows) e
             where (e->>'person_id')::uuid is distinct from pid group by 1) g;
  end if;
  if pid is not null then
    select out_rows || coalesce(jsonb_agg(jsonb_build_object('key', 'hr_early_me:' || (e->>'day'), 'type', 'hr_early_me', 'id', e->>'day', 'at', e->'exp_end',
        'native_read', false,
        'message', 'خرجت بدري ' || (e->>'early_min') || ' دقيقة يوم ' || to_char((e->>'day')::date, 'DD/MM') || ' — هتتخصم من مرتبك إلا لو قدّمت طلب إذن واتوافق عليه',
        'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = 'hr_early_me:' || (e->>'day')))), '[]'::jsonb)
      into out_rows
      from jsonb_array_elements(rows) e where (e->>'person_id')::uuid = pid;
  end if;
  return out_rows;
end $$;
create function clinic_people.early_leave_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_people.early_leave_notices(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function clinic_people.early_leave_notices(), clinic_people.early_leave_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no early-leave notices'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_early_leave;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_people.early_leave_inbox_merge(clinic_finance.home_inbox_before_early_leave())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_early_leave() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    alter function public.personal_home_inbox() rename to home_inbox_before_early_leave;
    alter function public.home_inbox_before_early_leave() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_people.early_leave_inbox_merge(clinic_finance.home_inbox_before_early_leave())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_early_leave() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no early-leave notices'; end if;
end $$;

commit;
