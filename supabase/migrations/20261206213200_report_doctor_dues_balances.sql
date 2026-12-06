-- «مستحقات الدكاترة» row adds up (reports audit fix 3, owner 2026-12-06 «موافق، ابدأ بالخمسة الأولى بالترتيب»). راجعت قرارات المالك.
--
-- Found in the audit (live 2026-12-06): «الرصيد» was the doctor's balance TODAY (clinic_finance.doctor_balance: legacy finance part +
-- every live reception 2120/1194 line, any date) while «المستحق / التسويات / المصروف» were for the chosen period only, so a row did
-- not add up (د. دينا 10,775 − 3,800 − 6,975 = 0 but «الرصيد» 40 = an accrual after the period; د. سما / د. أحمد علي: payouts made
-- after midnight Cairo time). Read-only check: docs/reports/audit-2026-12/04-doctor-dues-check.sql (no double count: finance payouts
-- are never in the reception journal).
-- Now every row also carries:
--   * closing_balance = the balance at the end of the period
--                     = balance today − reception 2120/1194 lines after p_to + approved finance payouts after p_to (Cairo dates);
--   * opening_balance = closing_balance − (accrued − adjustments − paid)  → opening + accrued − adjustments − paid = closing, always;
--   * balance (unchanged) = the balance today.
-- Totals get opening_balance / closing_balance too. Doctors without a doctor_key keep null balances, as before.
-- Rule 11: the previous body is kept as public.report_doctor_dues_before_balances (revoked from clients) and is what this calls.
-- Rollback: supabase/rollbacks/20261206213200_report_doctor_dues_balances.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.report_doctor_dues(date,date,uuid,uuid)') is null then raise exception 'طبّق مركز التقارير (الموجة 1) الأول'; end if;
  if to_regprocedure('public.report_doctor_dues_before_balances(date,date,uuid,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function public.report_doctor_dues(date, date, uuid, uuid) rename to report_doctor_dues_before_balances;
revoke all on function public.report_doctor_dues_before_balances(date, date, uuid, uuid) from public, anon, authenticated;

create function public.report_doctor_dues(p_from date, p_to date, p_branch uuid default null, p_provider uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; v_rows jsonb;
begin
  v := public.report_doctor_dues_before_balances(p_from, p_to, p_branch, p_provider);
  with r as (
    select e.rw, e.ord, nullif(e.rw->>'doctor_key', '') dk, (e.rw->>'balance')::numeric bal,
           coalesce((e.rw->>'accrued')::numeric, 0) - coalesce((e.rw->>'adjustments')::numeric, 0) - coalesce((e.rw->>'paid')::numeric, 0) movement
      from jsonb_array_elements(coalesce(v->'rows', '[]'::jsonb)) with ordinality e(rw, ord)),
  c as (
    select r.*, case when r.dk is null or r.bal is null then null else round(r.bal
             - coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j
                           join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
                           join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
                           join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.workspace_id = w.id
                          where p.doctor_key = r.dk and (j.created_at at time zone 'Africa/Cairo')::date > p_to), 0)
             + coalesce((select sum(q.gross) from clinic_finance.doctor_payouts q
                          where q.doctor_key = r.dk and q.status = 'approved' and (q.created_at at time zone 'Africa/Cairo')::date > p_to), 0), 2) end closing
      from r)
  select coalesce(jsonb_agg(c.rw || jsonb_build_object('closing_balance', c.closing, 'opening_balance', round(c.closing - c.movement, 2)) order by c.ord), '[]'::jsonb)
    into v_rows from c;
  return v || jsonb_build_object('rows', v_rows,
    'totals', coalesce(v->'totals', '{}'::jsonb) || jsonb_build_object(
      'opening_balance', coalesce((select sum((x->>'opening_balance')::numeric) from jsonb_array_elements(v_rows) x), 0),
      'closing_balance', coalesce((select sum((x->>'closing_balance')::numeric) from jsonb_array_elements(v_rows) x), 0)));
end $$;
revoke all on function public.report_doctor_dues(date, date, uuid, uuid) from public, anon;
grant execute on function public.report_doctor_dues(date, date, uuid, uuid) to authenticated;

commit;
