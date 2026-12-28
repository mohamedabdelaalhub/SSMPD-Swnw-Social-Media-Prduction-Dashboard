-- rollback of 20261228130000_missing_items_request: the six functions get their text back. Refused while there is a «طلب نواقص» row: without its mark it would turn into an
-- ordinary «طلب مستلزمات» that can be dispatched from the stock.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ declare r record; begin
  if to_regclass('clinic_finance.missing_items_saved_defs') is null then raise exception 'مش متطبّق'; end if;
  if exists (select 1 from public.inventory_requests where supply_missing) then raise exception 'فيه طلبات نواقص متسجلة'; end if;
  for r in select def from clinic_finance.missing_items_saved_defs loop execute r.def; end loop;
end $$;
drop function public.inventory_missing(text, jsonb);
drop function clinic_finance.supply_plain_nurse();
drop table clinic_finance.missing_items_saved_defs;
alter table public.inventory_requests drop column supply_missing, drop column supply_needed;
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
