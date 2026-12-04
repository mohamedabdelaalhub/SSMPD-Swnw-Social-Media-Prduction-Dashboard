-- «التارجت والالتزام» — the owner's decisions of 2026-12-04 (via main chat 7 + the HR chat):
--   money targets «50 ألف في ديسمبر، و55 في يناير، و60 من فبراير» for «الاستقبال والتمريض وخدمة العملاء» (each, per employee);
--   monthly incentive «ممكن نبدأ ب ٥٪ وبعده ٧.٥ ثم ١٠٪» + «موافق على الحافز»; annual incentive «موافق علي أرقام الحافز السنوي الجديدة»
--   = 5 / 7.5 / 10 % of the last month's salary (was 5 / 6 / 7); monthly was 2 / 3.5 / 5.
-- Count targets and the branch («الفرع كله») targets are NOT touched.
-- Everything goes through the real RPCs as the owner (login = admins.user_id of bd5a528f-af8d-4ada-afe9-ce64e68b1d92):
--   report_targets_admin('set') → approved at once, audited in report_access_audit; the earlier target of the same metric / role /
--   month becomes «rejected — اتستبدل» (nothing is deleted: that row is the audit of the old value);
--   staff_targets_admin('settings', incentive %) → audited in report_access_audit (before / after).
-- Rows are written for December 2026 → May 2027 because the 2026-12-01 seed has its own rows up to May (17k … 60k); a month without
-- a row carries the latest earlier one forward (staff_target_for), so May = 60,000 carries on.
-- Prints BEFORE and AFTER. Ends in ROLLBACK (dry-run). To apply: main chat changes the last line to COMMIT, after the owner's «انشر».
do $g$ begin
  if to_regprocedure('public.staff_target_period_for(text,text,date,uuid,text)') is null then raise exception 'طبّق 20261201220000 الأول'; end if;
  if not exists (select 1 from public.report_target_approvers where admin_id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92') then
    raise exception 'المالك مش في report_target_approvers'; end if;
end $g$;
begin;
create temp view _money as
  select t.metric, t.role, t.month, t.target, t.status, t.note from public.report_targets t
   where t.metric in ('reception_collected', 'nursing_revenue', 'cs_revenue') and t.period = 'month' and t.campaign_code is null
     and t.admin_id is null and t.month between date '2026-12-01' and date '2027-06-01' and t.status in ('approved', 'pending');
select 'before' as step, metric, month, target, status from _money order by metric, month;
select 'before' as step, incentive_month_pct, incentive_year_pct from public.staff_commitment_settings where id;
select 'before_effective' as step, m.metric, g::date as month, public.staff_target_for(m.metric, g::date, null, m.role) target
  from (values ('reception_collected', 'reception'), ('nursing_revenue', 'nursing'), ('cs_revenue', 'customer_service')) m(metric, role),
       generate_series(date '2026-12-01', date '2027-06-01', interval '1 month') g order by 2, 3;

do $t$
declare owner_uid uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'); r record;
begin
  if owner_uid is null then raise exception 'حساب المالك مالوش user_id'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  execute 'set local role authenticated';
  for r in select m.metric, m.role, v.month, v.target
             from (values ('reception_collected', 'reception'), ('nursing_revenue', 'nursing'), ('cs_revenue', 'customer_service')) m(metric, role),
                  (values ('2026-12-01'::date, 50000), ('2027-01-01'::date, 55000), ('2027-02-01'::date, 60000),
                          ('2027-03-01'::date, 60000), ('2027-04-01'::date, 60000), ('2027-05-01'::date, 60000)) v(month, target)
  loop
    perform public.report_targets_admin('set', jsonb_build_object('metric', r.metric, 'role', r.role, 'period', 'month', 'month', r.month,
      'target', r.target, 'note', 'قرار المالك 2026-12-04: 50 ألف ديسمبر، 55 يناير، 60 من فبراير'));
  end loop;
  perform public.staff_targets_admin('settings', jsonb_build_object('incentive_month_pct', jsonb_build_array(5, 7.5, 10),
    'incentive_year_pct', jsonb_build_array(5, 7.5, 10), 'reason', 'قرار المالك 2026-12-04: الحافز الشهري والسنوي 5 / 7.5 / 10%'));
  execute 'reset role';
end $t$;

select 'after' as step, metric, month, target, status from _money order by metric, month;
select 'after' as step, incentive_month_pct, incentive_year_pct from public.staff_commitment_settings where id;
select 'after_effective' as step, m.metric, g::date as month, public.staff_target_for(m.metric, g::date, null, m.role) target
  from (values ('reception_collected', 'reception'), ('nursing_revenue', 'nursing'), ('cs_revenue', 'customer_service')) m(metric, role),
       generate_series(date '2026-12-01', date '2027-06-01', interval '1 month') g order by 2, 3;
-- checks (all t)
select 'check' as step, k, ok from (
  select 'money_targets' k, bool_and(public.staff_target_for(m.metric, g::date, null, m.role) =
           case when g::date = date '2026-12-01' then 50000 when g::date = date '2027-01-01' then 55000 else 60000 end) ok
    from (values ('reception_collected', 'reception'), ('nursing_revenue', 'nursing'), ('cs_revenue', 'customer_service')) m(metric, role),
         generate_series(date '2026-12-01', date '2027-12-01', interval '1 month') g
  union all select 'incentive_pct', incentive_month_pct = array[5, 7.5, 10]::numeric(5,2)[] and incentive_year_pct = array[5, 7.5, 10]::numeric(5,2)[]
    from public.staff_commitment_settings where id
  union all select 'old_values_kept', count(*) >= 18 from public.report_targets
   where metric in ('reception_collected', 'nursing_revenue', 'cs_revenue') and status = 'rejected' and month between date '2026-12-01' and date '2027-05-01'
  union all select 'settings_audited', exists (select 1 from public.report_access_audit where report_code = 'staff_commitment_settings' and after ? 'incentive_year_pct'
   and coalesce(at, now()) >= now() - interval '1 minute')) x;
rollback;
