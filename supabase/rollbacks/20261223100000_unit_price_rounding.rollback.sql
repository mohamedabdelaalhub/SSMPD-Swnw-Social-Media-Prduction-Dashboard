-- Exact rollback of 20261223100000_unit_price_rounding: every saved body comes back (whole-pound rule of 20261220100000 / 20261223040000). Prices and invoices written meanwhile stay as written.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_prices.unit_round_saved_defs loop execute d; end loop;
end $$;
drop function clinic_prices.set_unit_rounding(text);
drop function clinic_prices.round_unit(numeric);
drop table clinic_prices.unit_rounding;
drop table clinic_prices.unit_round_saved_defs;
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
