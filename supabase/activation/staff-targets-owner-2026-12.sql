-- «التارجت والالتزام» — the owner's STARTING targets, rising every month (owner 2026-12-01, via main chat 7: «حط أرقام البداية
-- دي وتزيد كل شهر» — his sheet figures are far above the last 30 days, so they ramp up). Run as postgres ONLY AFTER
-- 20261201200000 + 20261201210000 + 20261201220000 are applied. It WRITES (commits).
-- Every target goes through the real RPC public.report_targets_admin('set', …) as the owner (login = admins.user_id of
-- bd5a528f-af8d-4ada-afe9-ce64e68b1d92): approved at once, audited in report_access_audit; an earlier target of the same metric /
-- role / month becomes «rejected — اتستبدل» (nothing is deleted).
-- Monthly targets only (no explicit 3-month / year target now: a quarter / year = the sum of its months). A month without its own row
-- uses the latest earlier month (staff_target_for carries forward), so the last figure («مايو وبعده» / «يونيو وبعده») needs one row.
-- Per employee (role targets): reception, nursing, customer service. Center (whole branch): branch_visits / branch_revenue.
-- 44 rows. Output: the stored targets.
do $g$ begin
  if to_regprocedure('public.staff_target_period_for(text,text,date,uuid,text)') is null then
    raise exception 'طبّق 20261201220000 الأول'; end if;
  if not exists (select 1 from public.report_target_approvers where admin_id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92') then
    raise exception 'المالك مش في report_target_approvers'; end if;
end $g$;
begin;
create temp table _t(n serial, target text, month date, result text) on commit drop;
grant select, insert on _t to authenticated; grant usage on sequence _t_n_seq to authenticated;
do $t$
declare owner_uid uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'); r record;
begin
  if owner_uid is null then raise exception 'حساب المالك مالوش user_id'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  execute 'set local role authenticated';
  for r in select * from (values
      ('reception_arrivals', 'reception', '2026-12-01'::date, 50),
      ('reception_arrivals', 'reception', '2027-01-01'::date, 60),
      ('reception_arrivals', 'reception', '2027-02-01'::date, 70),
      ('reception_arrivals', 'reception', '2027-03-01'::date, 80),
      ('reception_arrivals', 'reception', '2027-04-01'::date, 90),
      ('reception_arrivals', 'reception', '2027-05-01'::date, 100),
      ('reception_collected', 'reception', '2026-12-01'::date, 17000),
      ('reception_collected', 'reception', '2027-01-01'::date, 25000),
      ('reception_collected', 'reception', '2027-02-01'::date, 33000),
      ('reception_collected', 'reception', '2027-03-01'::date, 42000),
      ('reception_collected', 'reception', '2027-04-01'::date, 50000),
      ('reception_collected', 'reception', '2027-05-01'::date, 60000),
      ('nursing_services', 'nursing', '2026-12-01'::date, 30),
      ('nursing_services', 'nursing', '2027-01-01'::date, 45),
      ('nursing_services', 'nursing', '2027-02-01'::date, 60),
      ('nursing_services', 'nursing', '2027-03-01'::date, 75),
      ('nursing_services', 'nursing', '2027-04-01'::date, 90),
      ('nursing_services', 'nursing', '2027-05-01'::date, 100),
      ('nursing_revenue', 'nursing', '2026-12-01'::date, 17000),
      ('nursing_revenue', 'nursing', '2027-01-01'::date, 25000),
      ('nursing_revenue', 'nursing', '2027-02-01'::date, 33000),
      ('nursing_revenue', 'nursing', '2027-03-01'::date, 42000),
      ('nursing_revenue', 'nursing', '2027-04-01'::date, 50000),
      ('nursing_revenue', 'nursing', '2027-05-01'::date, 60000),
      ('cs_lead_attempts', 'customer_service', '2026-12-01'::date, 100),
      ('cs_revenue', 'customer_service', '2026-12-01'::date, 10000),
      ('cs_revenue', 'customer_service', '2027-01-01'::date, 20000),
      ('cs_revenue', 'customer_service', '2027-02-01'::date, 30000),
      ('cs_revenue', 'customer_service', '2027-03-01'::date, 40000),
      ('cs_revenue', 'customer_service', '2027-04-01'::date, 50000),
      ('cs_revenue', 'customer_service', '2027-05-01'::date, 60000),
      ('branch_visits', null, '2026-12-01'::date, 150),
      ('branch_visits', null, '2027-01-01'::date, 180),
      ('branch_visits', null, '2027-02-01'::date, 210),
      ('branch_visits', null, '2027-03-01'::date, 240),
      ('branch_visits', null, '2027-04-01'::date, 270),
      ('branch_visits', null, '2027-05-01'::date, 300),
      ('branch_revenue', null, '2026-12-01'::date, 50000),
      ('branch_revenue', null, '2027-01-01'::date, 75000),
      ('branch_revenue', null, '2027-02-01'::date, 100000),
      ('branch_revenue', null, '2027-03-01'::date, 125000),
      ('branch_revenue', null, '2027-04-01'::date, 150000),
      ('branch_revenue', null, '2027-05-01'::date, 175000),
      ('branch_revenue', null, '2027-06-01'::date, 200000)) v(metric, role, month, target)
  loop
    perform public.report_targets_admin('set', jsonb_strip_nulls(jsonb_build_object('metric', r.metric, 'role', r.role, 'period', 'month',
      'month', r.month, 'target', r.target, 'note', 'أرقام البداية من المالك وبتزيد كل شهر 2026-12-01')));
    insert into _t(target, month, result) values (r.metric || coalesce(' / ' || r.role, ' / الفرع كله'), r.month, 'sent');
  end loop;
  execute 'reset role';
end $t$;
select t.metric || coalesce(' / ' || t.role, ' / الفرع كله') target, t.month, t.target, t.status, a.name approved_by
  from public.report_targets t left join public.admins a on a.id = t.approved_by
 where t.note = 'أرقام البداية من المالك وبتزيد كل شهر 2026-12-01' and t.status <> 'rejected'
 order by t.metric, t.month;
select count(*) sent from _t;
commit;
