-- Live dry run of 20261129140000_sehha_one_consult_200. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129140000_sehha_one_consult_200.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261129140000_sehha_one_consult_200.rollback.sql)" -f tests/sehha-one-consult-200-live-rollback.sql
-- Prints before/after for every consultation service (item in the صحة وان list + the price reception gets through the contract),
-- proves nothing else moved (every other item of that list, and resolve() for 300 other services through the contract), checks
-- re-run is a no-op and that the rollback restores the list items exactly.
begin;
create temp table s1_ctx as
  select k.id kid, k.price_list_id lid from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
  where e.name ~* 'صح[ةه]\s*وان' and k.status = 'active' and k.price_list_id is not null limit 1;
create temp table s1_items0 as select i.service_id, i.fixed_price, i.section_id from clinic_prices.items i where i.list_id = (select lid from s1_ctx);
create or replace function pg_temp.s1_price(p uuid) returns text language plpgsql as $f$ declare v jsonb; begin
  v := clinic_prices.resolve(p, (select base_price from public.pricing_services where id = p), current_date, (select kid from s1_ctx));
  return (v->>'price') || ' (' || coalesce(v->>'reason', '') || ')'; exception when others then return 'ERR ' || sqlerrm; end $f$;
create temp table s1_consults as
  select s.id, s.canonical_code, s.name, pg_temp.s1_price(s.id) before from public.pricing_services s
  where s.active and s.name ~ '^\s*(كشف|إعادة كشف|اعادة كشف)';
create temp table s1_others as
  select s.id, pg_temp.s1_price(s.id) before from public.pricing_services s
  where s.active and s.name !~ '^\s*(كشف|إعادة كشف|اعادة كشف)' order by s.id limit 300;
:body
select 'consult' part, c.canonical_code, c.name, c.before, pg_temp.s1_price(c.id) after,
  (c.before is distinct from pg_temp.s1_price(c.id)) changed
  from s1_consults c order by changed desc, c.canonical_code;
select 'other list items changed (must be 0)' part, count(*) from s1_items0 o
  join public.pricing_services s on s.id = o.service_id
  where s.canonical_code not in ('SVC-0001371', 'SVC-0001372')
    and not exists (select 1 from clinic_prices.items i where i.list_id = (select lid from s1_ctx) and i.service_id = o.service_id and i.fixed_price = o.fixed_price);
select 'items added' part, s.canonical_code, i.fixed_price from clinic_prices.items i join public.pricing_services s on s.id = i.service_id
  where i.list_id = (select lid from s1_ctx) and i.service_id not in (select service_id from s1_items0);
select 'other services changed (must be 0)' part, count(*) from s1_others o where o.before is distinct from pg_temp.s1_price(o.id);
create temp table s1_after as select service_id, fixed_price from clinic_prices.items where list_id = (select lid from s1_ctx);
:body
select 're-run is a no-op' part, not exists (
  (select service_id, fixed_price from clinic_prices.items where list_id = (select lid from s1_ctx)) except (select * from s1_after)) ok;
:rb
select 'rollback restores the list exactly' part, not exists (
  (select service_id, fixed_price, section_id from clinic_prices.items where list_id = (select lid from s1_ctx))
  except (select * from s1_items0)) and not exists (
  (select * from s1_items0) except (select service_id, fixed_price, section_id from clinic_prices.items where list_id = (select lid from s1_ctx))) ok;
rollback;
