-- Live dry-run for RCM phase 1e (day-7 / day-12 alerts + «حركات اليوم» items) — the 20261213400000 body verbatim on top of the applied
-- 20261213100000/200000/300000, then the sweep and the day summary per REAL role. Output = step / true-false / counts only (no patient
-- data, no amounts, no notice text). Everything (the new table, the notices the sweep writes, the kind list) is rolled back.
begin;
-- ===== migration 20261213400000 body (verbatim, without begin/commit and without the cron line) =====
-- >>> body (copied verbatim into tests/approval-alerts-live-rollback.sql) >>>
do $$ begin
  if to_regclass('clinic_reception.approval_cases') is null or to_regclass('clinic_reception.approval_cases_saved_defs') is null then
    raise exception 'طبّق 20261213100000 الأول'; end if;
  if to_regclass('public.staff_notifications') is null then raise exception 'جدول إشعارات الموظفين مش موجود'; end if;
  if to_regclass('clinic_reception.approval_case_alerts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- one more notification kind, rebuilt from the live list (nothing dropped)
do $$ declare d text := (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_notifications_kind_check'
                           and c.conrelid = 'public.staff_notifications'::regclass);
begin
  if d is null then raise exception 'قيد أنواع الإشعارات مش موجود — راجع'; end if;
  if (length(d) - length(replace(d, '])', ''))) / 2 <> 1 or position('''booking_today''::text' in d) = 0 then
    raise exception 'قيد أنواع الإشعارات اتغيّر — راجع (md5 %)', md5(d); end if;
  insert into clinic_reception.approval_cases_saved_defs(name, def) values ('staff_notifications_kind_check_before_rcm_alerts', d);
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check '
    || replace(d, '])', ', ''rcm_approval_age''::text])');
end $$;

create table clinic_reception.approval_case_alerts(
  case_id uuid not null references clinic_reception.approval_cases(id),
  level smallint not null check (level in (7, 12)),
  branch_id uuid not null,
  days_passed int not null,
  alerted_on date not null,
  notified boolean not null default false,
  recipients int not null default 0,
  created_at timestamptz not null default now(),
  primary key (case_id, level));
create index approval_case_alerts_day on clinic_reception.approval_case_alerts(alerted_on, level);
alter table clinic_reception.approval_case_alerts enable row level security;
revoke all on clinic_reception.approval_case_alerts from public, anon, authenticated;

-- the staff of a branch who get a level's alert (accountant / pre-auth officer for 7, financial manager for 12)
create function clinic_reception.rcm_alert_recipients(p_branch uuid, p_roles text[]) returns setof uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id from public.admins a
   where a.active and coalesce(a.name, '') <> 'Admin Test'
     and (a.role = any(p_roles) or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = any(p_roles)))
     and (a.role = 'super_admin' or a.role = 'general_manager'
          or exists (select 1 from public.admin_branches ab where ab.admin_id = a.id and ab.branch_id = p_branch)
          or (not exists (select 1 from public.admin_branches ab where ab.admin_id = a.id) and p_branch = public.default_branch_id()))
$$;

create function clinic_reception.approval_alerts_sweep(p_day date default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare today date := coalesce(p_day, clinic_reception.rcm_today()); g record; who uuid; ids uuid[]; msg text; n_new int := 0; n_sent int := 0;
begin
  with c as (
    select c.id, c.branch_id, today - x.perf days
      from clinic_reception.approval_cases c
      cross join lateral (select coalesce(c.performed_on, clinic_reception.approval_order_performed_on(clinic_reception.approval_case_order(c.id))) perf) x
     where c.status in ('cash_temporary', 'recorded', 'confirmed') and x.perf is not null and x.perf <= today),
  ins as (
    insert into clinic_reception.approval_case_alerts(case_id, level, branch_id, days_passed, alerted_on)
    select c.id, l.level, c.branch_id, c.days, today from c join (values (7::smallint), (12::smallint)) l(level) on c.days between l.level and 15
    on conflict (case_id, level) do nothing returning 1)
  select count(*) into n_new from ins;

  for g in select a.branch_id, a.level, count(*)::int cnt, 15 - max(a.days_passed) nearest
             from clinic_reception.approval_case_alerts a where not a.notified group by a.branch_id, a.level order by a.level, a.branch_id loop
    select array_agg(x) into ids from clinic_reception.rcm_alert_recipients(g.branch_id,
      case when g.level = 7 then array['accountant', 'rcm_preauth_officer'] else array['financial_manager'] end) x;
    if ids is null then
      select array_agg(x) into ids from clinic_reception.rcm_alert_recipients(g.branch_id,
        case when g.level = 7 then array['financial_manager'] else array['super_admin'] end) x;
    end if;
    msg := left(format('🔔 موافقات تأمين مستنية: %s حالة عدّت %s أيام من تنفيذ الخدمة ولسه ما اتحوّلتش — أقربها المهلة تخلص بعد %s يوم. افتح الحسابات ← «موافقات التأمين والأعمار».',
                       g.cnt, g.level, greatest(g.nearest, 0)), 200);
    foreach who in array coalesce(ids, '{}'::uuid[]) loop
      insert into public.staff_notifications(recipient_admin_id, kind, title) values (who, 'rcm_approval_age', msg);
      n_sent := n_sent + 1;
    end loop;
    update clinic_reception.approval_case_alerts set notified = true, recipients = coalesce(cardinality(ids), 0)
     where branch_id = g.branch_id and level = g.level and not notified;
  end loop;
  return jsonb_build_object('day', today, 'new_alerts', n_new, 'notifications', n_sent);
end $$;
revoke all on function clinic_reception.rcm_alert_recipients(uuid, text[]), clinic_reception.approval_alerts_sweep(date) from public, anon, authenticated;
grant execute on function clinic_reception.approval_alerts_sweep(date) to service_role;

-- ================================================================ «حركات اليوم» items (read-only)
create function public.clinic_rcm_day_summary(p_shift uuid default null, p_from date default null, p_to date default null, p_cashier uuid default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); manager boolean; money boolean; whole boolean; ids uuid[]; d1 date; d2 date;
  today date := clinic_reception.rcm_today(); r jsonb;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  manager := public.has_role('super_admin') or public.has_role('general_manager') or clinic_finance.allowed('review');
  money := public.money_scope() in ('all', 'reception');
  if p_shift is null and (p_from is not null or p_to is not null) then
    if p_from is null or p_to is null or p_to < p_from then raise exception 'اختار فترة صحيحة'; end if;
    if p_to - p_from > 30 then raise exception 'أقصى فترة ٣١ يوم'; end if;
  end if;
  -- same shift selection as clinic_finance_day_movements
  select array_agg(fs.id), min((fs.opened_at at time zone 'Africa/Cairo')::date), max((coalesce(fs.closed_at, now()) at time zone 'Africa/Cairo')::date)
    into ids, d1, d2
    from clinic_finance.shifts fs
   where (manager or fs.cashier_id = me)
     and (p_shift is null or fs.id = p_shift)
     and (p_cashier is null or fs.cashier_id = p_cashier)
     and (p_shift is not null
          or (p_from is not null and (fs.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to)
          or (p_from is null and fs.cashier_id = me and fs.status = 'open'));
  if p_shift is not null and ids is null then raise exception 'الوردية مش متاحة لك' using errcode = '42501'; end if;
  ids := coalesce(ids, '{}');
  whole := manager and p_shift is null and p_cashier is null;
  if p_shift is null and p_from is not null then d1 := p_from; d2 := p_to; end if;
  d1 := coalesce(d1, today); d2 := coalesce(d2, today);

  with cs as (
    select c.*, coalesce(c.performed_on, clinic_reception.approval_order_performed_on(clinic_reception.approval_case_order(c.id))) perf,
           coalesce((select sum(p.amount) from clinic_reception.approval_case_payments p where p.case_id = c.id), 0) temp_total
      from clinic_reception.approval_cases c
     where case when whole then coalesce(public.can_see_branch(c.branch_id), false)
                else exists (select 1 from clinic_reception.approval_case_payments acp
                               join clinic_reception.payments rp on rp.id = acp.payment_id
                               join clinic_reception.shifts rs on rs.id = rp.shift_id
                              where acp.case_id = c.id and rs.finance_shift_id = any(ids)) end),
  rf as (
    select f.* from clinic_reception.approval_case_refunds f join cs on cs.id = f.case_id
     where f.status = 'paid' and coalesce(f.transferred_on, (f.paid_at at time zone 'Africa/Cairo')::date) between d1 and d2)
  select jsonb_build_object(
    'from', d1, 'to', d2, 'amounts', money, 'whole', whole,
    'pending', jsonb_build_object('count', (select count(*) from cs where status in ('cash_temporary', 'recorded', 'confirmed')),
      'total', case when money then (select coalesce(sum(temp_total), 0) from cs where status in ('cash_temporary', 'recorded', 'confirmed')) end),
    'started', jsonb_build_object('count', (select count(*) from cs where (created_at at time zone 'Africa/Cairo')::date between d1 and d2)),
    'converted', jsonb_build_object('count', (select count(*) from cs where approved_at is not null and (approved_at at time zone 'Africa/Cairo')::date between d1 and d2),
      'total', case when money then (select coalesce(sum(payer_share), 0) from cs where approved_at is not null
                                       and (approved_at at time zone 'Africa/Cairo')::date between d1 and d2) end),
    'refunds', jsonb_build_object('count', (select count(*) from rf), 'total', case when money then (select coalesce(sum(amount), 0) from rf) end),
    'late', jsonb_build_object('count', (select count(*) from cs where late_attempt_at is not null and (late_attempt_at at time zone 'Africa/Cairo')::date between d1 and d2),
      'open_total', (select count(*) from cs where status = 'late_rejected')),
    'age', jsonb_build_object(
      'd7', (select count(*) from cs where status in ('cash_temporary', 'recorded', 'confirmed') and perf is not null and today - perf between 7 and 15),
      'd12', (select count(*) from cs where status in ('cash_temporary', 'recorded', 'confirmed') and perf is not null and today - perf between 12 and 15)))
    into r;
  return r;
end $$;
revoke all on function public.clinic_rcm_day_summary(uuid, date, date, uuid) from public, anon;
grant execute on function public.clinic_rcm_day_summary(uuid, date, date, uuid) to authenticated;
-- <<< body end <<<
create temp table rcm1e_result(step text, ok boolean, info text) on commit drop;
do $$
declare rec_u uuid; acc_u uuid; fm_u uuid; sup_u uuid; cs_u uuid; x jsonb; n int; e text; kinds text; before_n int; open_n int;
begin
  kinds := (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_notifications_kind_check' and c.conrelid = 'public.staff_notifications'::regclass);
  insert into rcm1e_result values ('00 kind list: rcm_approval_age added, old kinds kept', position('''rcm_approval_age''' in kinds) > 0
    and position('''booking_today''' in kinds) > 0 and position('''treasury_reminder''' in kinds) > 0, 'kinds ' || (length(kinds) - length(replace(kinds, '::text', ''))) / 6);
  select a.user_id into rec_u from public.admins a where a.active and a.role = 'reception' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner')) order by a.created_at, a.id limit 1;
  select a.user_id into acc_u from public.admins a where a.active and a.role = 'accountant' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','financial_manager')) order by a.created_at, a.id limit 1;
  select a.user_id into fm_u from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at, a.id limit 1;
  select a.user_id into sup_u from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at, a.id limit 1;
  select a.user_id into cs_u from public.admins a where a.active and a.user_id is not null and a.role not in ('reception','accountant','financial_manager','super_admin','general_manager')
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id) order by a.created_at, a.id limit 1;
  insert into rcm1e_result values ('01 roles', rec_u is not null and acc_u is not null and fm_u is not null and sup_u is not null,
    'reception ' || (rec_u is not null) || ' accountant ' || (acc_u is not null) || ' fm ' || (fm_u is not null) || ' super ' || (sup_u is not null) || ' no-money ' || (cs_u is not null));
  -- 02 the sweep (as the cron runs it): counts only
  select count(*) into open_n from clinic_reception.approval_cases where status in ('cash_temporary', 'recorded', 'confirmed');
  select count(*) into before_n from public.staff_notifications where kind = 'rcm_approval_age';
  begin x := clinic_reception.approval_alerts_sweep(null);
    insert into rcm1e_result values ('02 sweep runs', x ? 'new_alerts' and before_n = 0, 'open cases ' || open_n || ' · new alerts ' || (x->>'new_alerts') || ' · notices ' || (x->>'notifications'));
    x := clinic_reception.approval_alerts_sweep(null);
    insert into rcm1e_result values ('03 second run sends nothing', (x->>'new_alerts')::int = 0 and (x->>'notifications')::int = 0, x::text);
  exception when others then insert into rcm1e_result values ('02 sweep runs', false, sqlerrm); end;
  -- 04 day summary per role (today / own open shift)
  n := 0; e := null;
  for x in select jsonb_build_object('u', u, 'r', r) from (values (acc_u, 'accountant'), (fm_u, 'financial_manager'), (sup_u, 'super_admin'), (rec_u, 'reception')) v(u, r) where u is not null loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', x->>'u', 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', x->>'u', true);
    begin
      if (public.clinic_rcm_day_summary(null, null, null, null)) ? 'pending' then n := n + 1; end if;
      if (public.clinic_rcm_day_summary(null, clinic_reception.rcm_today() - 6, clinic_reception.rcm_today(), null)) ? 'converted' then n := n + 1; end if;
    exception when others then e := coalesce(e || ' · ', '') || (x->>'r') || ': ' || sqlerrm; end;
  end loop;
  insert into rcm1e_result values ('04 «حركات اليوم» items: accountant / FM / super / reception (today + 7 days)', n = 8, n || ' of 8 ' || coalesce(e, ''));
  -- 05 manager sees amounts; a no-money role gets counts only
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  x := public.clinic_rcm_day_summary(null, null, null, null);
  insert into rcm1e_result values ('05 FM: whole branch, amounts on', (x->>'whole')::boolean and (x->>'amounts')::boolean and (x->'pending'->>'total') is not null,
    'pending ' || (x->'pending'->>'count') || ' · d7 ' || (x->'age'->>'d7') || ' · d12 ' || (x->'age'->>'d12') || ' · late ' || (x->'late'->>'open_total'));
  if cs_u is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', cs_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', cs_u::text, true);
    begin x := public.clinic_rcm_day_summary(null, null, null, null);
      insert into rcm1e_result values ('06 no-money role: counts only', not (x->>'amounts')::boolean and (x->'pending'->>'total') is null, 'amounts ' || (x->>'amounts'));
    exception when others then insert into rcm1e_result values ('06 no-money role: counts only', false, sqlerrm); end;
  end if;
  -- 07 bad period refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin perform public.clinic_rcm_day_summary(null, clinic_reception.rcm_today() - 40, clinic_reception.rcm_today(), null);
    insert into rcm1e_result values ('07 period > 31 days refused', false, 'accepted');
  exception when others then insert into rcm1e_result values ('07 period > 31 days refused', sqlerrm like '%٣١%', 'refused'); end;
  -- 08 the sweep is not callable by staff
  insert into rcm1e_result values ('08 sweep: service role only', not has_function_privilege('authenticated', 'clinic_reception.approval_alerts_sweep(date)', 'execute')
    and has_function_privilege('service_role', 'clinic_reception.approval_alerts_sweep(date)', 'execute'), 'privileges');
end $$;
select step, ok, info from rcm1e_result order by step;
rollback;
