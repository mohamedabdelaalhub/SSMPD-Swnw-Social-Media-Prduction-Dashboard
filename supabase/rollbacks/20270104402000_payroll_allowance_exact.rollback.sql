-- Rollback of 20270104402000_payroll_allowance_exact: the additions are worked out by subtraction again. No data is touched.
begin;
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
notify pgrst, 'reload schema';
commit;
