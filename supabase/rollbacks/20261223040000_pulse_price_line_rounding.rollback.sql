-- Exact rollback of 20261223040000: puts the five saved bodies back; the reception re-reads the prices on its next load.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_prices.pulse_saved_defs loop execute d; end loop;
end $$;
drop table clinic_prices.pulse_saved_defs;
drop function clinic_prices.is_pulse(uuid);
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
