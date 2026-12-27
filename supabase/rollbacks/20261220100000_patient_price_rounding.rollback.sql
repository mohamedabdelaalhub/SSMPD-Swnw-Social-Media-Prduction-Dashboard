-- Exact rollback of 20261220100000_patient_price_rounding. Restores the reception command body saved before the coverage line (D),
-- puts clinic_prices.resolve back (B), drops the rounding triggers / functions (A, C), the column invoices.patient_rounding and the
-- two new tables. Prices already rounded and rounding lines already posted stay as written (no history rewrite); account 4118 is
-- removed only when nothing was posted on it.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ declare d text; begin
  for d in select def from clinic_prices.rounding_saved_defs loop execute d; end loop;
end $$;
drop trigger if exists invoice_round_post on clinic_reception.invoices;
drop trigger if exists invoice_round_patient on clinic_reception.invoices;
drop function if exists clinic_reception.invoice_round_post();
drop function if exists clinic_reception.invoice_round_patient();
alter table clinic_reception.invoices drop column if exists patient_rounding;
do $$ begin   -- account 4118 (and its chart row) only when nothing was posted on it
  if not exists (select 1 from clinic_finance.lines l where l.account = '4118') then
    if to_regclass('clinic_finance.account_config') is not null then delete from clinic_finance.account_config where code = '4118'; end if;
    delete from clinic_finance.accounts where code = '4118';
  end if;
end $$;
drop function if exists clinic_prices.resolve(uuid, numeric, date, uuid);
alter function clinic_prices.resolve_before_rounding(uuid, numeric, date, uuid) rename to resolve;
revoke all on function clinic_prices.resolve(uuid, numeric, date, uuid) from public, anon, authenticated;
drop trigger if exists zzzzz_inventory_price_round on public.inventory_items;
drop trigger if exists zzzzz_reception_price_round on clinic_reception.items;
drop function if exists clinic_reception.price_round_inventory();
drop function if exists clinic_reception.price_round_reception();
drop function if exists clinic_reception.round_item_price(numeric, numeric);
drop table if exists clinic_reception.price_round_events;
drop table if exists clinic_prices.rounding_saved_defs;
drop function if exists clinic_prices.round_patient(numeric);
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
