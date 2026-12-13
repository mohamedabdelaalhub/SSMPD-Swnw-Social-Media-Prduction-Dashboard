# READ-ONLY
# Reception chat 2 — meeting 2026-12-13 item 5 (packages): which live packages are sellable at reception (price editor booking_enabled →
# reception template), with a sell window («يتباع من / لحد»), first-payment %, variable visits («عدد الزيارات تحدده المريضة»), and which
# cosmetic / derma / laser ones are NOT variable yet (candidates to switch in the price editor). Package names / counts / prices only —
# no patient data. One transaction, ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '60s';
create temp table ws on commit drop as
  select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
-- 01 price-editor packages: totals
select '01 pricing totals' q, count(*) all_pk, count(*) filter (where active) active, count(*) filter (where booking_enabled) booking_enabled,
       count(*) filter (where booking_enabled and booking_variable_visits) variable_visits,
       count(*) filter (where booking_enabled and (booking_sell_from is not null or booking_sell_until is not null)) with_sell_window,
       count(*) filter (where booking_enabled and booking_min_first_percent is not null) with_first_pct
  from public.pricing_packages;
-- 02 every booking-enabled package: name, visits, validity, window, variable, first %, reception template active + price
select '02 sellable' q, p.name, p.active, p.booking_visits visits, p.booking_validity_days days, p.booking_sell_from sell_from, p.booking_sell_until sell_until,
       p.booking_variable_visits variable, p.booking_min_first_percent first_pct,
       (select t.price from clinic_reception.package_templates t where t.pricing_package_id = p.id and t.workspace_id = (select id from ws) and t.active order by t.version desc limit 1) rx_price,
       (select count(*) from clinic_reception.packages k join clinic_reception.package_templates t on t.id = k.template_id where t.pricing_package_id = p.id) sold
  from public.pricing_packages p where p.booking_enabled order by p.name;
-- 03 sell windows: open now / expired / future
select '03 windows' q, case when booking_sell_until < current_date then 'ended' when booking_sell_from > current_date then 'future' else 'open' end st, count(*)
  from public.pricing_packages where booking_enabled and (booking_sell_from is not null or booking_sell_until is not null) group by 2;
-- 04 cosmetic / derma / laser packages that are NOT variable visits (candidates)
select '04 candidates' q, p.name, p.booking_visits visits
  from public.pricing_packages p
 where p.booking_enabled and not p.booking_variable_visits and p.name ~ '(تجميل|جلد|ليزر|بشرة|نضارة|بوتوكس|فيلر|تقشير|cosmetic|derma|laser)'
 order by p.name;
-- 05 reception templates without a price-editor source (made by hand before the cutover) — should be none
select '05 rx templates w/o source' q, count(*) from clinic_reception.package_templates t where t.workspace_id = (select id from ws) and t.active and t.pricing_package_id is null;
rollback;
SQL
