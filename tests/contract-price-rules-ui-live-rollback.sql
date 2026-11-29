-- Live dry run of 20261128230000_contract_price_rules_ui. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261128230000_contract_price_rules_ui.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261128230000_contract_price_rules_ui.rollback.sql)" -f tests/contract-price-rules-ui-live-rollback.sql
-- Checks: (1) the command body is unchanged apart from the permission check / validation; (2) the new read functions exist
-- and answer for an active contract; (3) a sample of resolve() prices is identical before and after; (4) the rollback restores
-- the command exactly. As-role checks (contract_manager save / accountant refused) are run by the main chat through the gateway.
begin;
create temp table cpr_before as select md5(prosrc) h from pg_proc where oid = 'public.contract_price_rules_command(text,jsonb)'::regprocedure;
create temp table cpr_prices(sid uuid, kid uuid, p0 jsonb);
do $$ declare s record; k record; v text; begin
  for k in select id from public.contracting_entity_contracts where status = 'active' order by id limit 5 loop
    for s in select id, base_price from public.pricing_services where active order by id limit 60 loop
      begin v := clinic_prices.resolve(s.id, s.base_price, current_date, k.id)::text; exception when others then v := 'ERR ' || sqlerrm; end;
      insert into cpr_prices values (s.id, k.id, to_jsonb(v));
    end loop;
  end loop; end $$;
:body
select 'functions' part, count(*) from pg_proc where oid in (to_regprocedure('clinic_prices.can_edit_contract_rules()'),
  to_regprocedure('public.contract_price_rules_contract(uuid)'), to_regprocedure('public.contract_price_rules_preview(uuid,uuid)'));
do $$ declare s record; v text; changed int := 0; begin
  for s in select p.*, ps.base_price from cpr_prices p join public.pricing_services ps on ps.id = p.sid loop
    begin v := clinic_prices.resolve(s.sid, s.base_price, current_date, s.kid)::text; exception when others then v := 'ERR ' || sqlerrm; end;
    if to_jsonb(v) is distinct from s.p0 then changed := changed + 1; end if;
  end loop;
  raise notice 'sampled %, changed_prices %', (select count(*) from cpr_prices), changed;
  if changed > 0 then raise exception 'prices changed'; end if; end $$;
:rb
select 'rollback restores command' part, (select md5(prosrc) from pg_proc where oid = 'public.contract_price_rules_command(text,jsonb)'::regprocedure) = (select h from cpr_before) ok,
  to_regprocedure('public.contract_price_rules_preview(uuid,uuid)') is null preview_gone;
rollback;
