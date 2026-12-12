-- Exact rollback of 20261211600000_reception_supply_sale: puts back the saved body of clinic_finance.dept_net_month(date, uuid) and drops
-- the «بيع مستلزمات» function, helpers and tables.
-- Refused once a supply sale exists: its invoice, stock movements and postings are real history (undo each sale with «إرجاع» /
-- finance requests instead).
begin;
set local lock_timeout = '5s';
do $$
begin
  if to_regclass('clinic_finance.supply_sale_saved_defs') is null then raise exception 'الملف ده مش متطبّق (supply_sale_saved_defs مش موجود)'; end if;
  if exists (select 1 from clinic_reception.supply_sales) then
    raise exception 'فيه بيع مستلزمات متسجّل — التراجع هيكسر السجل، مايترجعش من هنا';
  end if;
  execute (select def from clinic_finance.supply_sale_saved_defs where name = 'dept_net_month');
end $$;
revoke all on function clinic_finance.dept_net_month(date, uuid) from public, anon, authenticated;
drop function public.clinic_reception_supply_sale(uuid, text, jsonb);
drop function clinic_reception.supply_sale_row(uuid);
drop function clinic_reception.supply_sale_location_ok(uuid, uuid);
drop function clinic_reception.supply_sale_cost(uuid);
drop table clinic_reception.supply_sale_returns;
drop table clinic_reception.supply_sale_lines;
drop table clinic_reception.supply_sales;
drop table clinic_finance.supply_sale_saved_defs;
notify pgrst, 'reload schema';
commit;
