-- READ-ONLY check (owner relay 2026-12-16 «ممكن نضيف دكتور داليا سعيد في تخصص الاسنان»): Dr Dalia Saeed, doctor_key EMP-000036.
-- Earlier owner rule 2026-11-25 (supabase/ops/20261126050000_dalia_ortho_scopes.sql): «بتشتغل في الاسنان تقويم فقط وفي الجلدية ليزر فقط»
-- — home dept الجلدية + الاسنان as an EXTRA department (clinic_reception.provider_departments), both restricted to her scope rows.
-- This file only SELECTs. One result set per numbered query. Ids / codes / counts only — no patient names or phones.
-- 1) her provider rows (live + training twin), home department, extra departments, restriction list
select p.id, w.mode, coalesce((to_jsonb(w)->>'training')::boolean, false) training, p.name, p.doctor_key, p.department home_dept, p.active,
       (select string_agg(pd.department, '، ' order by pd.department) from clinic_reception.provider_departments pd where pd.provider_id = p.id) extra_depts,
       (select string_agg(r.department, '، ' order by r.department) from clinic_reception.provider_restricted_departments_set r where r.provider_id = p.id) restricted_depts
  from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
 where p.doctor_key = 'EMP-000036' or p.id in ('c51b2a21-becb-4c11-908a-54e1bd0accec')
    or p.id::text like '8cf14a30%' order by w.mode, p.id;
-- 2) the dental department name(s) as written in each workspace's services
select s.workspace_id, s.department, count(*) active_services
  from clinic_reception.services s
 where s.active and clinic_reception.norm_ar(s.department) = 'الاسنان' group by 1, 2 order by 1;
-- 3) her scope rows per department (live + twin)
select p.id provider, s.department, count(*) scope_rows, string_agg(sc.service_code, ' ' order by sc.service_code) codes
  from clinic_reception.providers p
  join clinic_reception.provider_service_scopes sc on sc.provider_id = p.id
  left join lateral (select x.department from clinic_reception.services x where x.workspace_id = p.workspace_id and x.code = sc.service_code
                      order by x.active desc limit 1) s on true
 where p.doctor_key = 'EMP-000036' or p.id::text like '8cf14a30%'
 group by 1, 2 order by 1, 2;
-- 4) reception doctor agreements (rate per service code) per department and status
select p.id provider, s.department, a.status, count(*) agreements, min(a.valid_from) from_, max(a.valid_to) to_,
       string_agg(distinct a.service_code || '=' || a.rate::text, ' ') code_rates
  from clinic_reception.doctor_agreements a join clinic_reception.providers p on p.id = a.provider_id
  left join lateral (select x.department from clinic_reception.services x where x.workspace_id = a.workspace_id and x.code = a.service_code
                      order by x.active desc limit 1) s on true
 where p.doctor_key = 'EMP-000036' or p.id::text like '8cf14a30%'
 group by 1, 2, 3 order by 1, 2, 3;
-- 5) finance doctor contracts (clinic_finance.doctor_contracts) for EMP-000036
select c.id, c.service_scope, c.status, c.valid_from, c.valid_to from clinic_finance.doctor_contracts c where c.doctor_key = 'EMP-000036' order by c.valid_from, c.service_scope;
-- 6) her work by department, last 365 days: bookings (by status) and executed orders — does she do dermatology work?
select 'appointments' what, s.department, a.status, count(*) n, min((a.starts_at at time zone 'Africa/Cairo')::date) first_day, max((a.starts_at at time zone 'Africa/Cairo')::date) last_day
  from clinic_reception.appointments a join clinic_reception.providers p on p.id = a.provider_id
  left join clinic_reception.services s on s.id = a.service_id
 where p.doctor_key = 'EMP-000036' and a.starts_at > now() - interval '365 days' group by 2, 3
union all
select 'orders', s.department, o.status, count(*), min((o.created_at at time zone 'Africa/Cairo')::date), max((o.created_at at time zone 'Africa/Cairo')::date)
  from clinic_reception.orders o join clinic_reception.providers p on p.id = o.provider_id
  left join clinic_reception.services s on s.id = o.service_id
 where p.doctor_key = 'EMP-000036' and o.created_at > now() - interval '365 days' group by 2, 3
 order by 1, 2, 3;
-- 7) her upcoming bookings (from today) by department / service code
select s.department, s.code, count(*) n, min(a.starts_at at time zone 'Africa/Cairo') first_at
  from clinic_reception.appointments a join clinic_reception.providers p on p.id = a.provider_id
  join clinic_reception.services s on s.id = a.service_id
 where p.doctor_key = 'EMP-000036' and a.status in ('booked', 'arrived') and a.starts_at >= date_trunc('day', now()) group by 1, 2 order by 1, 2;
-- 8) what the booking picker sees today for a dental service: does provider_serves_code say yes for her? (first 15 dental codes)
select s.code, s.name, clinic_reception.is_basic_service(s.department, s.name) basic, clinic_reception.provider_serves_code(p.id, s.department, s.code, null) she_serves
  from clinic_reception.providers p
  join clinic_reception.services s on s.workspace_id = p.workspace_id and s.active and not coalesce(s.placeholder, false) and clinic_reception.norm_ar(s.department) = 'الاسنان'
 where p.id = 'c51b2a21-becb-4c11-908a-54e1bd0accec' order by she_serves desc, s.name limit 15;
