-- «يوم الشغل» — phase 2a: more reports on the WORK day (owner 2026-12-14 via the main chat: «في 5 خلي كله بنفس الطريقة»).
-- Phase 1 (20261214240000_business_date, applied) moved public.report_orders and the doctor dues report; the reports below still put a
-- row on the Cairo CALENDAR date (midnight cutoff). Now they use the same work day (04:00 Cairo cutoff, clinic_reception.business_day):
--   * public.report_doctor_day          «حالاتي اليوم»: today = business_day(now()); an appointment counts on the work day of its start
--                                        (a case at 01:30 belongs to the night before).
--   * public.report_metric_actual       (targets): bookings / new leads / lead attempts / leads booked / first response / campaign bookings
--                                        counted by the work day of their time (branch revenue / visits already come from report_orders).
--   * public.report_targets_vs_actual   default month = the month of business_day(now()).
--   * public.report_targets_admin       default month = the month of business_day(now()).
--   * public.report_staff_productivity  bookings / visits opened / lead attempts / assigned leads on the work day; the per-person
--                                        payments / amount collected STAY on the payment (calendar) day (owner: «خليه على يوم الدفع
--                                        بالنسبة للتحصيل بس») — that line is not patched.
--   * public.report_referral_efficiency an order counts on clinic_finance.work_day(visit opened, done) — the same day as report_orders.
--   * public.report_unbilled_services   age_days = business_day(now()) − the (already work-day) day of the service.
-- A period [from, to] of work days = created_at in [public.staff_bd_lo(from), public.staff_bd_lo(to + 1)) — staff_bd_lo is the start of a
-- work day (from 20261201200000, the same cutoff), so the range stays index-friendly. Every column / key / amount stays the same; only the
-- day a row lands on changes (a row between 00:00 and 04:00 Cairo moves to the day before).
-- NOT changed (owner: as is / their own day): receivables / claims / AR aging / patient balances / deferred revenue / adjustments log (P2b);
-- shift, cash, collections, payouts, treasury reports; balance sheet, stock, attendance, ad funnel; report_daily_flash / report_lead_response
-- and the other appointment / lead reports (listed in the PR as open questions).
-- Anchored in-place replaces (each anchor exactly the expected number of times, else refused with the md5 of the definition); the previous
-- text of each function is saved in clinic_finance.business_date_p2a_saved_defs (with the patched text, so the rollback can tell when a
-- later file changed one of them). Nothing removed.
-- Rollback: supabase/rollbacks/20261214260000_business_date_reports_p2a.rollback.sql (BEFORE the 20261214240000 rollback).
-- Live dry-run (rolled back): tests/business-date-p2a-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.business_date_p2a_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.business_date_saved_defs') is null or to_regprocedure('clinic_finance.work_day(timestamptz,timestamptz)') is null then
    raise exception 'طبّق 20261214240000 (يوم الشغل) الأول'; end if;
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null or to_regprocedure('public.staff_bd_lo(date)') is null then
    raise exception 'طبّق 20261127340000 (يوم العمل) و20261201200000 (تارجت الموظفين) الأول'; end if;
  if to_regprocedure('public.report_doctor_day(date,text)') is null or to_regprocedure('public.report_metric_actual(text,date,uuid,uuid,text,text)') is null
     or to_regprocedure('public.report_targets_vs_actual(date,uuid)') is null or to_regprocedure('public.report_targets_admin(text,jsonb)') is null
     or to_regprocedure('public.report_staff_productivity(date,date,uuid)') is null or to_regprocedure('public.report_referral_efficiency(date,date,uuid)') is null
     or to_regprocedure('public.report_unbilled_services(date,date,uuid)') is null then
    raise exception 'مركز التقارير غير موجود'; end if;
end $$;

create table clinic_finance.business_date_p2a_saved_defs(sig text primary key, def text not null, patched text, saved_at timestamptz not null default now());
alter table clinic_finance.business_date_p2a_saved_defs enable row level security;
revoke all on clinic_finance.business_date_p2a_saved_defs from public, anon, authenticated;

do $$
declare r record; d text; p text; i int; n int;
begin
  for r in select * from (values
      ('public.report_doctor_day(date,text)',
       array[$a$v_today date := (now() at time zone 'Africa/Cairo')::date;$a$,
             $a$and (a.starts_at at time zone 'Africa/Cairo')::date = v_day$a$],
       array[$b$v_today date := clinic_reception.business_day(now());$b$,
             $b$and a.starts_at >= public.staff_bd_lo(v_day) and a.starts_at < public.staff_bd_lo(v_day + 1)$b$],
       array[1, 1]),
      ('public.report_metric_actual(text,date,uuid,uuid,text,text)',
       array[$a$where (received_at at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(ap.created_at at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(a.created_at at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(la.attempt_date at time zone 'Africa/Cairo')::date between f and t$a$,
             $a$(l.received_at at time zone 'Africa/Cairo')::date between f and t$a$],
       array[$b$where received_at >= public.staff_bd_lo(f) and received_at < public.staff_bd_lo(t + 1)$b$,
             $b$ap.created_at >= public.staff_bd_lo(f) and ap.created_at < public.staff_bd_lo(t + 1)$b$,
             $b$a.created_at >= public.staff_bd_lo(f) and a.created_at < public.staff_bd_lo(t + 1)$b$,
             $b$la.attempt_date >= public.staff_bd_lo(f) and la.attempt_date < public.staff_bd_lo(t + 1)$b$,
             $b$l.received_at >= public.staff_bd_lo(f) and l.received_at < public.staff_bd_lo(t + 1)$b$],
       array[1, 1, 1, 1, 2]),
      ('public.report_targets_vs_actual(date,uuid)',
       array[$a$coalesce(p_month, (now() at time zone 'Africa/Cairo')::date)$a$],
       array[$b$coalesce(p_month, clinic_reception.business_day(now()))$b$],
       array[1]),
      ('public.report_targets_admin(text,jsonb)',
       array[$a$(now() at time zone 'Africa/Cairo')::date$a$],
       array[$b$clinic_reception.business_day(now())$b$],
       array[1]),
      ('public.report_staff_productivity(date,date,uuid)',
       array[$a$where (a.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$,
             $a$where (vs.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$,
             $a$where (attempt_date at time zone 'Africa/Cairo')::date between p_from and p_to$a$,
             $a$where (received_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$],
       array[$b$where a.created_at >= public.staff_bd_lo(p_from) and a.created_at < public.staff_bd_lo(p_to + 1)$b$,
             $b$where vs.opened_at >= public.staff_bd_lo(p_from) and vs.opened_at < public.staff_bd_lo(p_to + 1)$b$,
             $b$where attempt_date >= public.staff_bd_lo(p_from) and attempt_date < public.staff_bd_lo(p_to + 1)$b$,
             $b$where received_at >= public.staff_bd_lo(p_from) and received_at < public.staff_bd_lo(p_to + 1)$b$],
       array[1, 1, 1, 1]),
      ('public.report_referral_efficiency(date,date,uuid)',
       array[$a$(o.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$a$],
       array[$b$clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at)) between p_from and p_to$b$],
       array[1]),
      ('public.report_unbilled_services(date,date,uuid)',
       array[$a$'age_days', (now() at time zone 'Africa/Cairo')::date - day)$a$],
       array[$b$'age_days', clinic_reception.business_day(now()) - day)$b$],
       array[1])
    ) t(sig, olds, news, counts) loop
    -- calendar dates left on purpose: report_staff_productivity keeps its payments line (payment day)
    d := pg_get_functiondef(r.sig::regprocedure);
    p := d;
    for i in 1 .. array_length(r.olds, 1) loop
      n := (length(p) - length(replace(p, r.olds[i], ''))) / length(r.olds[i]);
      if n <> r.counts[i] then raise exception '% anchor % found % times (expected %, md5 %)', r.sig, i, n, r.counts[i], md5(d); end if;
      p := replace(p, r.olds[i], r.news[i]);
    end loop;
    n := (length(p) - length(replace(p, 'Africa/Cairo'')::date', ''))) / length('Africa/Cairo'')::date');
    if n <> (case when r.sig = 'public.report_staff_productivity(date,date,uuid)' then 1 else 0 end) then
      raise exception '% has % calendar dates left (md5 %)', r.sig, n, md5(d); end if;
    if r.sig = 'public.report_staff_productivity(date,date,uuid)'
       and position($k$where (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to$k$ in p) = 0 then
      raise exception '% payments line not found (md5 %)', r.sig, md5(d); end if;
    execute p;
    insert into clinic_finance.business_date_p2a_saved_defs(sig, def, patched) values (r.sig, d, pg_get_functiondef(r.sig::regprocedure));
  end loop;
  if (select count(*) from clinic_finance.business_date_p2a_saved_defs) <> 7 then raise exception 'عدد الدوال مش 7'; end if;
end $$;

notify pgrst, 'reload schema';
commit;
