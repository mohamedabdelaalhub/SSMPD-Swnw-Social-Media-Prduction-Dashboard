-- Rollback of 20261201220000_staff_targets_owner_rules: restores the seven functions and the event constraints saved before it,
-- drops the new helpers and settings columns, the explicit quarter / year targets (rows with period <> 'month' are deleted) and
-- the cached shift times. Events of the new ladder that the old rules cannot hold are removed first
-- (proposed dismissals → deleted; half-day deductions stay — the old constraints accept them). Bonuses already written to
-- clinic_people.pay_adjustments (INCENT-…) stay for HR to decide in payroll, as any adjustment.
begin;
do $$ begin
  if to_regprocedure('public.staff_targets_for_admin(uuid,text,date)') is null then raise exception 'الملف ده مش متطبّق'; end if;
end $$;
delete from public.staff_commitment_events where action = 'dismissal';
alter table public.staff_commitment_events drop constraint staff_commitment_events_action_check,
  drop constraint staff_commitment_events_days_action_check, drop constraint staff_commitment_events_status_action_check;
do $$ declare r record; begin
  for r in select sig, def from public.staff_targets_saved_defs where sig like 'owner_rules:constraint:%' loop
    execute format('alter table public.staff_commitment_events add constraint %I %s', substr(r.sig, length('owner_rules:constraint:') + 1), r.def);
  end loop;
  for r in select def from public.staff_targets_saved_defs where sig like 'owner_rules:public.%' loop execute r.def; end loop;
end $$;
drop function public.staff_incentives_due(date);
drop function public.staff_target_period_for(text, text, date, uuid, text);
delete from public.report_targets where period <> 'month';
alter table public.report_targets drop constraint report_targets_period_start_check;
drop index public.report_targets_uq;
alter table public.report_targets drop column period;
do $$ begin execute (select def from public.staff_targets_saved_defs where sig = 'owner_rules:index:report_targets_uq'); end $$;
alter table public.staff_commit_day_status drop column shift_start, drop column shift_end;
drop function public.staff_targets_for_admin(uuid, text, date);
drop function public.staff_peer_days(date, date);
drop function public.staff_month_salary(uuid, date);
drop function public.staff_ladder(integer);
alter table public.staff_commitment_settings drop column peer_min_cases, drop column week_extra_steps,
  drop column incentive_month_pct, drop column incentive_year_pct;
comment on column public.staff_commitment_settings.quiet_day_visits is null;
delete from public.staff_targets_saved_defs where sig like 'owner_rules:%';
commit;
