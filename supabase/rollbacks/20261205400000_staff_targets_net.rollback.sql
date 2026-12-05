-- Rollback of 20261205400000_staff_targets_net.sql: the money metrics go back to revenue, labels back, the breakdown RPC and the
-- money_basis switch are dropped. Targets are not touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.staff_metric_actual_revenue(text,date,date,uuid)') is null then raise exception 'التارجت بالصافي مش متطبّق'; end if;
end $$;
drop function public.staff_targets_for_admin(uuid, text, date);
alter function public.staff_targets_for_admin_before_trial(uuid, text, date) rename to staff_targets_for_admin;
revoke all on function public.staff_targets_for_admin(uuid, text, date) from public, anon, authenticated;
alter table public.staff_commitment_settings drop column target_start;
drop function public.staff_net_breakdown(date);
drop function public.report_metric_meta(text);
alter function public.report_metric_meta_before_net(text) rename to report_metric_meta;
drop function public.staff_metric_actual(text, date, date, uuid);
alter function public.staff_metric_actual_revenue(text, date, date, uuid) rename to staff_metric_actual;
do $$ begin execute (select def from public.staff_net_saved_defs where name = 'staff_metric_actual'); end $$;
drop table public.staff_net_saved_defs;
-- clinic_reception.lead_cs_responsible is kept: Finance's dept_net_month uses it too.
revoke all on function public.staff_metric_actual(text, date, date, uuid) from public, anon, authenticated;
drop function public.staff_net_ratio(text, date);
drop function public.staff_money_dept(text);
alter table public.staff_commitment_settings drop column money_basis;
commit;
