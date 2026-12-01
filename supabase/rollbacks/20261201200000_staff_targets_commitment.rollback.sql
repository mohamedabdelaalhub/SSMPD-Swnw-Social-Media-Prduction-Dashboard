-- Rollback of 20261201200000_staff_targets_commitment («التارجت والالتزام»).
-- Restores report_metric_meta / report_metric_actual / report_targets_admin and the report_targets metric check from the saved
-- definitions, stops the nightly job and drops the new tables and functions.
-- NOTE: targets of the six new metrics (report_targets rows) are deleted (the old check does not allow them). Deductions already
-- approved stay in clinic_people.pay_adjustments (reference COMMIT-…) — HR decides on them from the payroll screen as usual.
begin;
do $$ begin
  if to_regclass('public.staff_targets_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    execute $q$select cron.unschedule(jobid) from cron.job where jobname = 'staff-commitment-daily'$q$;
  end if;
end $$;

do $$ declare r record; begin
  for r in select def from public.staff_targets_saved_defs where sig like 'public.%' loop execute r.def; end loop;
end $$;

delete from public.report_targets where metric in ('reception_arrivals', 'reception_collected', 'nursing_services', 'nursing_revenue', 'cs_lead_attempts', 'cs_revenue');
alter table public.report_targets drop constraint report_targets_metric_check;
do $$ begin
  execute 'alter table public.report_targets add constraint report_targets_metric_check '
    || (select def from public.staff_targets_saved_defs where sig = 'report_targets_metric_check');
end $$;

drop function public.staff_targets_admin(text, jsonb);
drop function public.staff_commitment_decide(uuid, text, jsonb);
drop function public.staff_targets_board(date);
drop function public.staff_targets_my(text, date);
drop function public.staff_person_factor(uuid, date);
drop function public.staff_commitment_scan(date, boolean);
drop function public.staff_commit_people();
drop function public.staff_day_deduction_value(uuid, date);
drop function public.staff_dept_label(text);
drop function public.staff_dept_metrics(text);
drop function public.staff_target_for(text, date, uuid, text);
drop function public.staff_status_range(date, date);
drop function public.staff_eval_day(date);
drop function public.staff_metric_actual(text, date, date, uuid);
drop function public.staff_day_counts(date, date);
drop function public.staff_bd_lo(date);
drop function public.staff_targets_can_manage();
drop function public.staff_target_dept(uuid);
drop table public.staff_commitment_events;
drop table public.staff_commit_day_status;
drop table public.staff_commit_days;
drop table public.staff_target_incentives;
drop table public.staff_commitment_settings;
drop table public.staff_targets_saved_defs;
commit;
