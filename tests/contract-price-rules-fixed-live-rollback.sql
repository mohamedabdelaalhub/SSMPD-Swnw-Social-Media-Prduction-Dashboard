-- Live dry run of 20261128240000_contract_price_rules_fixed. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261128240000_contract_price_rules_fixed.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261128240000_contract_price_rules_fixed.rollback.sql)" -f tests/contract-price-rules-ui-live-rollback.sql
-- Checks: (1) the fixed_price column and 'fixed' source constraint are in; (2) a sample of resolve() prices is identical before
-- and after (no fixed rule exists yet); (3) the rollback restores contract_price_rules_command and resolve_contract_rules exactly
-- and drops the column.
begin;
create temp table cpr_before as select (select md5(prosrc) from pg_proc where oid = 'public.contract_price_rules_command(text,jsonb)'::regprocedure) h,
  (select md5(prosrc) from pg_proc where oid = 'clinic_prices.resolve_contract_rules(uuid,numeric,date,uuid)'::regprocedure) hr,
  (select md5(prosrc) from pg_proc where oid = 'public.contract_price_rules_contract(uuid)'::regprocedure) hc;
create temp table cpr_prices(sid uuid, kid uuid, p0 jsonb);
do $$ declare s record; k record; v text; begin
  for k in select id from public.contracting_entity_contracts where status = 'active' order by id limit 5 loop
    for s in select id, base_price from public.pricing_services where active order by id limit 60 loop
      begin v := clinic_prices.resolve(s.id, s.base_price, current_date, k.id)::text; exception when others then v := 'ERR ' || sqlerrm; end;
      insert into cpr_prices values (s.id, k.id, to_jsonb(v));
    end loop;
  end loop; end $$;
:body
select 'fixed column + constraint' part, exists (select 1 from information_schema.columns where table_schema = 'clinic_prices' and table_name = 'contract_price_rules' and column_name = 'fixed_price') col,
  exists (select 1 from pg_constraint where conrelid = 'clinic_prices.contract_price_rules'::regclass and conname = 'contract_price_rules_source_kind') con,
  (select prosrc from pg_proc where oid = 'public.contract_price_rules_contract(uuid)'::regprocedure) like '%can_fixed%' can_fixed;
do $$ declare s record; v text; changed int := 0; begin
  for s in select p.*, ps.base_price from cpr_prices p join public.pricing_services ps on ps.id = p.sid loop
    begin v := clinic_prices.resolve(s.sid, s.base_price, current_date, s.kid)::text; exception when others then v := 'ERR ' || sqlerrm; end;
    if to_jsonb(v) is distinct from s.p0 then changed := changed + 1; end if;
  end loop;
  raise notice 'sampled %, changed_prices %', (select count(*) from cpr_prices), changed;
  if changed > 0 then raise exception 'prices changed'; end if; end $$;
:rb
select 'rollback restores' part, (select md5(prosrc) from pg_proc where oid = 'public.contract_price_rules_command(text,jsonb)'::regprocedure) = (select h from cpr_before) command,
  (select md5(prosrc) from pg_proc where oid = 'clinic_prices.resolve_contract_rules(uuid,numeric,date,uuid)'::regprocedure) = (select hr from cpr_before) resolve_rules,
  (select md5(prosrc) from pg_proc where oid = 'public.contract_price_rules_contract(uuid)'::regprocedure) = (select hc from cpr_before) contract_reader,
  not exists (select 1 from information_schema.columns where table_schema = 'clinic_prices' and table_name = 'contract_price_rules' and column_name = 'fixed_price') column_gone;
rollback;
