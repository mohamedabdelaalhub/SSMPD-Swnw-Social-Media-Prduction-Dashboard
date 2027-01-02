-- Salary from attendance: the additions are added up, not worked out by subtraction (check of the staff area, fault F-F01).
-- Before: the additions with overtime (exact minutes × rate) minus the overtime in hours rounded to two decimals × rate. A few recorded
--   minutes left a remainder of some piasters: below zero the accounts refused the whole salary («مبلغ غير صالح: allowance»), above zero the
--   employee was paid piasters nobody approved, although paying overtime is switched off.
-- Now: additions = approved bonuses + approved commissions + (only when paying overtime is on) the approved overtime hours × rate.
-- Unchanged: the deductions, the approved overtime hours, the recorded hours shown for information, who may call it. No saved salary is touched.
-- Rollback: supabase/rollbacks/20270104402000_payroll_allowance_exact.rollback.sql
begin;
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
notify pgrst, 'reload schema';
commit;
