-- RCM phase 1e — day-7 / day-12 alerts + the daily-report items (design docs RCM-PHASE1-DESIGN §2 «التقرير اليومي/حركات اليوم», owner q5:
-- «محاسب يوم 7، مدير مالي يوم 12»).
--   * clinic_reception.approval_case_alerts: one row per (case, level 7 | 12) — each case alerts each level ONCE.
--   * clinic_reception.approval_alerts_sweep(day): open cases (cash_temporary / recorded / confirmed) whose service was performed 7..15 days
--     ago → level 7 (accountant, or the pre-auth officer); 12..15 days → level 12 (financial manager). Past day 15 nothing is sent (the
--     approval can no longer be accepted). Recipients are the active staff of the case's branch (public.admin_branches, or the default branch
--     for staff with no branch rows); nobody with the role → level 7 goes to the financial manager, level 12 to the super admin. One notice
--     per recipient per branch per level per run, in public.staff_notifications (new kind 'rcm_approval_age', fixed text, no patient data:
--     only counts, the nearest days left and where to open). Daily by pg_cron at 07:05 UTC (09:05 Cairo); the service role may run it too.
--   * public.clinic_rcm_day_summary(shift, from, to, cashier): read-only items for «حركات اليوم», same shift selection and same arguments as
--     public.clinic_finance_day_movements — «مدفوعات مؤقتة لحد الموافقة (مستنية)» (count + total), «أرصدة اتحوّلت لتأمين», «ردود فرق
--     موافقة (تحويل بنكي)», «موافقات متأخرة — مرفوضة» and the open cases past day 7 / day 12. Amounts follow public.money_scope(): 'none'
--     gets counts only. A cashier sees the cases whose temporary cash was taken in his shift(s); a manager with no shift / cashier filter
--     sees every case of the branches he can see.
-- The staff_notifications kind list is rebuilt from the LIVE definition (saved first in clinic_reception.approval_cases_saved_defs), nothing
-- dropped. No change to any existing function. Nothing removed.
-- Rollback: supabase/rollbacks/20261213400000_rcm_alerts_daily.rollback.sql
begin;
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

-- every morning 09:05 Cairo (07:05 UTC); harmless to run twice (each case alerts each level once)
do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('rcm-approval-alerts-daily', '5 7 * * *', 'select clinic_reception.approval_alerts_sweep()');
  end if;
end $$;
commit;
