-- «التارجت والالتزام» — the owner's targets from his Google Sheet (1QjYd3XEVPlQame1Siw1fj78avSt4JeeqoeZ1RHt36jQ, via main chat 7,
-- 2026-12-01). Run as postgres ONLY AFTER 20261201200000 + 20261201210000 + 20261201220000 are applied. It WRITES (commits).
-- Every target goes through the real RPC public.report_targets_admin('set', …) as the owner (login = admins.user_id of
-- bd5a528f-af8d-4ada-afe9-ce64e68b1d92), so it is approved at once, audited in report_access_audit, and replaces an earlier
-- target of the same metric / role / period (the old one becomes «rejected — اتستبدل», nothing is deleted).
--   * monthly targets from December 2026 (they carry forward to the following months until changed);
--   * explicit 3-month / year targets from v_explicit_from (default 2027-01-01 = Q1 2027 / year 2027, carried forward).
--     Q4 2026 and the year 2026 then use the sum of their months (only December has a target = 100 / 60,000 …), because the
--     dashboard starts on 2026-12-06. To make the explicit figures count for Q4 2026 / 2026 too, set v_explicit_from to '2026-10-01'.
-- Per employee (role targets): reception, nursing, customer service. Center (whole branch): branch_visits / branch_revenue.
-- Output: one table (target, period, result).
do $g$ begin
  if to_regprocedure('public.staff_target_period_for(text,text,date,uuid,text)') is null then
    raise exception 'طبّق 20261201220000 الأول'; end if;
  if not exists (select 1 from public.report_target_approvers where admin_id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92') then
    raise exception 'المالك مش في report_target_approvers'; end if;
end $g$;
begin;
create temp table _t(n serial, target text, period text, result text) on commit drop;
grant select, insert on _t to authenticated; grant usage on sequence _t_n_seq to authenticated;
do $t$
declare owner_uid uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
  v_month date := '2026-12-01'; v_explicit_from date := '2027-01-01';
  r record; per text; r_out jsonb;
begin
  if owner_uid is null then raise exception 'حساب المالك مالوش user_id'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  execute 'set local role authenticated';
  for r in select * from (values
      ('reception_arrivals', 'reception', 100, 300, 1200), ('reception_collected', 'reception', 60000, 180000, 720000),
      ('nursing_services', 'nursing', 100, 300, 1200), ('nursing_revenue', 'nursing', 60000, 180000, 720000),
      ('cs_lead_attempts', 'customer_service', 100, 300, 1200), ('cs_revenue', 'customer_service', 60000, 180000, 720000),
      ('branch_visits', null, 300, 900, 4000), ('branch_revenue', null, 200000, 600000, 2500000)) v(metric, role, m, q, y)
  loop
    foreach per in array array['month', 'quarter', 'year'] loop
      r_out := public.report_targets_admin('set', jsonb_strip_nulls(jsonb_build_object('metric', r.metric, 'role', r.role, 'period', per,
        'month', case when per = 'month' then v_month else v_explicit_from end,
        'target', case per when 'month' then r.m when 'quarter' then r.q else r.y end,
        'note', 'فايل التارجت من المالك 2026-12-01')));
      insert into _t(target, period, result) values (r.metric || coalesce(' / ' || r.role, ' / الفرع كله'), per, 'sent');
    end loop;
  end loop;
  execute 'reset role';
end $t$;
-- what is stored now (approved, from this script)
select t.metric || coalesce(' / ' || t.role, ' / الفرع كله') target, t.period, t.month starts, t.target, t.status, a.name approved_by
  from public.report_targets t left join public.admins a on a.id = t.approved_by
 where t.note = 'فايل التارجت من المالك 2026-12-01' and t.status <> 'rejected'
 order by t.metric, case t.period when 'month' then 1 when 'quarter' then 2 else 3 end;
select count(*) filter (where result = 'sent') sent from _t;
commit;
