-- READ-ONLY for the clinic's data (it only makes temporary tables, and ends in ROLLBACK). Doctor + service pairs that booking allows and «إنهاء الزيارة» would refuse (no single live contract). The accounts complete the contracts from
-- it BEFORE the switch of 20261223310000 is turned on. Doctors, services and counts only: no patients. Works before that file is applied.
--   1 = summary per doctor and department · 2 = pairs really used in the last 90 days or booked ahead, plus every consult · 3 = open visits and coming bookings
begin;
set local statement_timeout = '60s';
create temp table dg_pair on commit drop as
  with ws as (select id from clinic_reception.workspaces where mode = 'live'),
  doc as (select p.id, p.name, p.department, btrim(p.doctor_key) k from clinic_reception.providers p, ws where p.workspace_id = ws.id and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null),
  svc as (select s.id, s.code, s.name, s.department, s.price, clinic_reception.is_basic_service(s.department, s.name) basic from clinic_reception.services s, ws where s.workspace_id = ws.id and s.active and not coalesce(s.placeholder, false)),
  live as (select c.* from clinic_finance.doctor_contracts c where c.status = 'active' and clinic_reception.today() between c.valid_from and c.valid_to),
  pair as (select d.id provider_id, d.name doctor, d.k, s.code, s.name service, s.department, s.price, s.basic from doc d cross join svc s
     where s.department = d.department or s.basic or exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = d.id and pd.department = s.department)
        or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = d.id and sc.service_code = s.code))
  select p.*, e.n exact_n, g.n dept_n,
         case when coalesce(nullif(e.n, 0), g.n) = 0 then 'no contract' when coalesce(nullif(e.n, 0), g.n) > 1 then 'more than one contract'
              when not (case when e.n > 0 then e.good else g.good end) then 'contract terms' end problem
    from pair p cross join lateral (select count(*) n, bool_and(c.basis = 'performed' and c.base_scope = 'service' and c.deduction in ('none', 'cost')) good from live c where c.doctor_key = p.k and c.service_scope = p.code) e
    cross join lateral (select count(*) n, bool_and(c.basis = 'performed' and c.base_scope = 'service' and c.deduction in ('none', 'cost')) good from live c where c.doctor_key = p.k and c.service_scope = 'قسم:' || btrim(coalesce(p.department, ''))) g;
create temp table dg_use on commit drop as
  select a.provider_id, s.code, count(*) filter (where a.starts_at < now()) used_90, count(*) filter (where a.starts_at >= now() and a.status = 'booked') ahead
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
   where a.starts_at > now() - interval '90 days' and a.status not in ('cancelled', 'no_show') group by 1, 2;
select 1 part, doctor, department, count(*) services, count(*) filter (where problem is null) fine, count(*) filter (where problem = 'no contract') no_contract, count(*) filter (where problem = 'more than one contract') many, count(*) filter (where problem = 'contract terms') terms
  from dg_pair group by doctor, department having count(problem) > 0 order by no_contract desc, doctor, department;
-- the restriction rules of booking are asked here for each printed pair, so a pair booking already refuses is not listed
select 2 part, p.doctor, p.code, p.service, p.department, p.price, p.problem, coalesce(u.used_90, 0) used_90, coalesce(u.ahead, 0) booked_ahead
  from dg_pair p left join dg_use u on u.provider_id = p.provider_id and u.code = p.code
 where p.problem is not null and (u.code is not null or p.basic) and clinic_reception.provider_serves_code(p.provider_id, p.department, p.code, clinic_reception.today())
 order by coalesce(u.ahead, 0) + coalesce(u.used_90, 0) desc, p.doctor, p.code limit 500;
select 3 part, x.what, x.problem, count(*) n from (
  select case when (v.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today() then 'open visits today' else 'open visits, older' end what, p.problem from clinic_reception.visits v join clinic_reception.orders o on o.visit_id = v.id and o.status = 'ordered'
      join dg_pair p on p.provider_id = o.provider_id and p.code = o.snapshot->>'code' where v.status = 'open' and p.problem is not null
  union all select case when (a.starts_at at time zone 'Africa/Cairo')::date = clinic_reception.today() then 'booked today, not arrived' else 'booked, coming days' end, p.problem from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
      join dg_pair p on p.provider_id = a.provider_id and p.code = s.code where a.status = 'booked' and (a.starts_at at time zone 'Africa/Cairo')::date >= clinic_reception.today() and p.problem is not null) x group by 2, 3 order by 2, 3;
rollback;
