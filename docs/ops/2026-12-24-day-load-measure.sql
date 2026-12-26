-- READ-ONLY (step 0 of the light reception screen). How many rows and bytes one day really needs, today and on the busiest day of the last two weeks,
-- against what every opening sends now. No snapshot call, no lock, no names: keys, counts and bytes only.
begin transaction read only;
set local statement_timeout = '30s';
with ws as (select id from clinic_reception.workspaces where mode = 'live'),
days as (select clinic_reception.today() d, 'today' k union all (select (a.starts_at at time zone 'Africa/Cairo')::date, 'busiest of 14 days' from clinic_reception.appointments a, ws where a.workspace_id = ws.id
     and a.starts_at > now() - interval '14 days' and a.starts_at <= now() group by 1 order by count(*) desc limit 1)),
ap as (select d.k, a.* from days d, ws, clinic_reception.appointments a where a.workspace_id = ws.id and (a.starts_at at time zone 'Africa/Cairo')::date = d.d),
vi as (select d.k, v.* from days d, ws, clinic_reception.visits v where v.workspace_id = ws.id and (v.opened_at at time zone 'Africa/Cairo')::date = d.d),
od as (select v.k, o.* from vi v join clinic_reception.orders o on o.visit_id = v.id),
pt as (select k, patient_id from ap union select k, patient_id from vi),
iv as (select p.k, i.id from pt p join clinic_reception.invoices i on i.patient_id = p.patient_id where clinic_reception.due(i.id) > 0 union select o.k, i.id from od o join clinic_reception.invoices i on i.order_id = o.id),
need as (
  select k, 'appointments' key, to_jsonb(ap) - 'k' j from ap union all select k, 'visits', to_jsonb(vi) - 'k' from vi union all select k, 'orders', to_jsonb(od) - 'k' from od
  union all select p.k, 'patients', to_jsonb(x) from pt p join clinic_reception.patients x on x.id = p.patient_id
  union all select q.k, 'services', clinic_reception.snapshot_light_service(to_jsonb(s)) from (select k, service_id from ap union select k, service_id from od) q join clinic_reception.services s on s.id = q.service_id
  union all select iv.k, 'invoices', to_jsonb(i) from iv join clinic_reception.invoices i on i.id = iv.id
  union all select p.k, 'packages', to_jsonb(x) from pt p join clinic_reception.packages x on x.patient_id = p.patient_id
  union all select a.k, 'outbox', to_jsonb(o) from ap a join clinic_reception.outbox o on o.appointment_id = a.id),
now_ as (
  select 'patients' key, count(*) n, sum(octet_length(to_jsonb(x)::text)) b from clinic_reception.patients x, ws where x.workspace_id = ws.id
  union all select 'services', count(*), sum(octet_length(clinic_reception.snapshot_light_service(to_jsonb(x))::text)) from clinic_reception.services x, ws where x.workspace_id = ws.id and x.active
  union all select 'invoices', count(*), sum(octet_length(to_jsonb(x)::text)) from clinic_reception.invoices x, ws where x.workspace_id = ws.id
  union all select 'packages', count(*), sum(octet_length(to_jsonb(x)::text)) from clinic_reception.packages x, ws where x.workspace_id = ws.id
  union all select 'templates', count(*), sum(octet_length(to_jsonb(x)::text)) from clinic_reception.package_templates x, ws where x.workspace_id = ws.id and x.active
  union all select 'items', count(*), sum(octet_length(to_jsonb(x)::text)) from clinic_reception.items x, ws where x.workspace_id = ws.id)
select coalesce(n.key, w.key) key, max(n.c) filter (where n.k = 'today') rows_today, max(n.b) filter (where n.k = 'today') bytes_today, max(n.c) filter (where n.k <> 'today') rows_busiest, max(n.b) filter (where n.k <> 'today') bytes_busiest, max(w.n) rows_sent_now, max(w.b) bytes_sent_now
  from (select k, key, count(*) c, sum(octet_length(j::text)) b from need group by 1, 2) n full join now_ w on w.key = n.key group by 1 order by 1;
-- the services one doctor could need: how long the lists are
select count(*) doctors, percentile_cont(0.5) within group (order by c) median_services, max(c) most_services from (
  select p.id, count(*) c from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' join clinic_reception.services s on s.workspace_id = p.workspace_id and s.active
     and (s.department = p.department or exists (select 1 from clinic_reception.provider_departments d where d.provider_id = p.id and d.department = s.department) or exists (select 1 from clinic_reception.provider_service_scopes c where c.provider_id = p.id and c.service_code = s.code)
          or clinic_reception.is_basic_service(s.department, s.name)) where p.active group by p.id) q;
rollback;
