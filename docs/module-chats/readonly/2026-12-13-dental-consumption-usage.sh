# READ-ONLY
# Reception chat 2 — dental partial consumption (owner «لا اعملها» → build; method to show Huda / Shorouk). Real usage first:
# for the live Sono workspace's DENTAL services and the «رئيسي أسنان» store: which items the dental BOMs use and at what quantities
# (fractions?), how much was consumed / wasted / counted per item in the last 90 days, how many dental executions, and how often the
# stock went short. Item / service names, units and quantities only — no patient data. One transaction, ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table ws on commit drop as select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
create temp table dsvc on commit drop as select s.* from clinic_reception.services s where s.workspace_id = (select id from ws) and s.active and coalesce(s.department, '') ~ '(اسنان|أسنان|dental)';
-- 01 dental services and BOM size
select '01 services' q, count(*) services, count(*) filter (where jsonb_typeof(bom) = 'array' and jsonb_array_length(bom) > 0) with_bom from dsvc;
-- 02 BOM lines: item, unit, quantity per service (fractions show here)
select '02 bom' q, i.name item, i.unit, (b->>'quantity')::numeric qty, count(*) services
  from dsvc s, jsonb_array_elements(case when jsonb_typeof(s.bom) = 'array' then s.bom else '[]'::jsonb end) b
  join clinic_reception.items i on i.id = (b->>'item_id')::uuid
 group by 2, 3, 4 order by 2, 4 limit 120;
-- 03 last 90 days in the dental store(s): movements per item and kind
select '03 moves' q, i.name item, i.unit, m.kind, round(sum(m.quantity), 3) qty, count(*) n
  from clinic_reception.movements m join clinic_reception.items i on i.id = m.item_id
 where m.workspace_id = (select id from ws) and m.created_at > now() - interval '90 days'
   and m.location_id in (select location_id from clinic_reception.consume_locations where workspace_id = (select id from ws) and section = 'dental')
 group by 2, 3, 4 order by 2, 4 limit 200;
-- 04 dental executions in 90 days
select '04 dental executed' q, count(*) from clinic_reception.orders o join dsvc s on s.id = o.service_id where o.status = 'completed' and o.created_at > now() - interval '90 days';
-- 05 smallest non-integer consumption quantities ever recorded (do fractions happen today?)
select '05 fractions' q, i.name item, i.unit, min(abs(m.quantity)) smallest, count(*) filter (where abs(m.quantity) <> trunc(abs(m.quantity))) fractional_moves
  from clinic_reception.movements m join clinic_reception.items i on i.id = m.item_id
 where m.workspace_id = (select id from ws) and m.kind in ('included', 'sale', 'waste') and m.created_at > now() - interval '90 days'
 group by 2, 3 having count(*) filter (where abs(m.quantity) <> trunc(abs(m.quantity))) > 0 order by 5 desc limit 60;
rollback;
SQL
