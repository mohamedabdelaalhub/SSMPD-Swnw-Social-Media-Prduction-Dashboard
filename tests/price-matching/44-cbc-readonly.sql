-- CBC missing at reception (main 7, 2026-12-01) — READ ONLY probe. BEGIN READ ONLY … ROLLBACK, no writes.
begin read only;
-- 1. anything named CBC / Complete Blood in the catalogue, reception and proposals
select 'pricing_services' part, s.id, s.name, s.category, s.base_price, s.active, s.booking_enabled, s.booking_code, s.booking_department, s.booking_minutes, s.canonical_code
  from public.pricing_services s where s.name ~* '(^|[^a-z])cbc([^a-z]|$)|complete blood|صورة الدم|صوره الدم';
select 'reception services' part, r.workspace_id, w.mode, r.code, r.name, r.department, r.price, r.active, r.pricing_service_id
  from clinic_reception.services r join clinic_reception.workspaces w on w.id = r.workspace_id where r.name ~* 'cbc|complete blood|صورة الدم|صوره الدم';
select 'proposal' part, p.id, p.name, p.category, p.unit, p.note, p.status, p.service_id, p.created_at,
       (select a.name from public.admins a where a.id = p.created_by) by_name from clinic_prices.service_proposals p where p.id::text like 'f68e6cb1%' or p.name ~* 'cbc|complete blood';
-- 2. which list batch d5abbc40 belongs to, and its row 711 (0-based index 711 and 710 shown)
select 'batch d5abbc40' part, b.id, b.status, b.filename, l.id list_id, l.name list, l.list_kind, l.status list_status, l.contract_id is not null has_contract,
       b.rows->711 row_711, b.rows->710 row_710 from clinic_prices.batches b join clinic_prices.lists l on l.id = b.list_id where b.id::text like 'd5abbc40%';
-- 3. CBC lines in every list (items + open batch rows)
select 'items named CBC' part, l.name list, l.status, l.list_kind, i.external_code, i.external_name, i.fixed_price, s.name service
  from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id left join public.pricing_services s on s.id = i.service_id
 where l.deleted_at is null and (i.external_name ~* 'cbc|complete blood' or s.name ~* '(^|[^a-z])cbc([^a-z]|$)');
select 'open batch rows CBC' part, l.name list, l.status, b.id batch, (o.i - 1) idx, o.x->>'code' code, o.x->>'name' name, o.x->>'price' price, o.x->>'confirmed' confirmed
  from clinic_prices.batches b join clinic_prices.lists l on l.id = b.list_id, jsonb_array_elements(b.rows) with ordinality o(x, i)
 where l.deleted_at is null and b.status = 'draft' and (o.x->>'name') ~* 'cbc|complete blood' order by 2;
-- 4. the Sono (center) list: does it block services it does not list?
select 'center list' part, l.id, l.name, l.version, l.status, l.mode, l.fallback, l.discount_percent, l.valid_from, l.valid_to,
       (select count(*) from clinic_prices.items i where i.list_id = l.id) items
  from clinic_prices.lists l where l.list_kind = 'center' and l.contract_id is null and l.deleted_at is null and l.status = 'active';
-- 5. how lab services are set up for booking (department / minutes / code pattern) and the next free lab code
select 'lab booking setup' part, s.booking_department, s.booking_minutes, s.category, count(*) n, min(s.booking_code) min_code, max(s.booking_code) max_code
  from public.pricing_services s where s.active and s.booking_enabled and (s.category ~ 'تحاليل' or s.booking_department ~ 'معمل|تحاليل')
 group by 2, 3, 4 order by n desc limit 8;
select 'sample lab services' part, s.name, s.booking_code, s.base_price, s.profit_margin_percent,
       (select i.fixed_price from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id where i.service_id = s.id and l.list_kind = 'center' and l.status = 'active' and l.contract_id is null limit 1) center_price
  from public.pricing_services s where s.active and s.booking_enabled and s.category ~ 'تحاليل' and s.name ~* 'esr|hb ?a1c|ferritin|tsh|urine|glucose|crp|lipid|platelet|hemoglobin|hb\M' order by s.name limit 15;
-- 6. evidence for the Sono CBC price: Sono list price vs syndicate 2026 price of the same lab services (center list items only)
select 'sono list vs syndicate 2026 (lab)' part, count(*) n, round(avg(c.fixed_price / i.fixed_price), 2) avg_ratio,
       round(percentile_cont(0.5) within group (order by c.fixed_price / i.fixed_price)::numeric, 2) median_ratio,
       round(min(c.fixed_price / i.fixed_price), 2) min_ratio, round(max(c.fixed_price / i.fixed_price), 2) max_ratio
  from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id and l.name = 'لائحة نقابة الأطباء 2026'
  join clinic_prices.sections sec on sec.id = i.section_id and sec.name = 'تحاليل'
  join clinic_prices.items c on c.service_id = i.service_id and c.fixed_price > 0
  join clinic_prices.lists cl on cl.id = c.list_id and cl.list_kind = 'center' and cl.status = 'active' and cl.contract_id is null and cl.deleted_at is null
 where i.fixed_price > 0;
select 'sono list price of close lab tests' part, s.name, c.fixed_price sono, i.fixed_price syndicate_2026
  from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id and l.name = 'لائحة نقابة الأطباء 2026'
  join public.pricing_services s on s.id = i.service_id
  join clinic_prices.items c on c.service_id = i.service_id
  join clinic_prices.lists cl on cl.id = c.list_id and cl.list_kind = 'center' and cl.status = 'active' and cl.contract_id is null and cl.deleted_at is null
 where i.external_code in ('5302', '5303', '5304', '5305', '5306', '5307', '5308', '5309', '5310', '5311') order by i.external_code;
-- 7. live reception workspaces and lab providers (who would book CBC)
select 'workspaces' part, w.id, w.mode, w.name from clinic_reception.workspaces w order by w.mode;
rollback;
