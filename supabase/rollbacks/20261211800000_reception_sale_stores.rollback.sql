-- Exact rollback of 20261211800000_reception_sale_stores: puts back the three saved bodies (the RPC, the sale row, the store rule),
-- drops the per-line store column, the sale-stores table and the saved bodies.
-- Refused once a sale has a line from a store other than its sale's store (the old return would put that stock back into the wrong
-- store) — undo those sales with «إرجاع» / finance requests first.
begin;
set local lock_timeout = '5s';
do $$
begin
  if to_regclass('clinic_reception.sale_stores_saved_defs') is null then raise exception 'الملف ده مش متطبّق (sale_stores_saved_defs مش موجود)'; end if;
  if exists (select 1 from clinic_reception.supply_sale_lines x join clinic_reception.supply_sales s on s.id = x.sale_id
              where x.location_id is not null and x.location_id <> s.location_id) then
    raise exception 'فيه بيع مستلزمات من أكتر من مخزن في نفس الفاتورة — التراجع هيرجّع المخزون لمخزن غلط، مايترجعش من هنا';
  end if;
  execute (select def from clinic_reception.sale_stores_saved_defs where name = 'supply_sale_location_ok');
  execute (select def from clinic_reception.sale_stores_saved_defs where name = 'supply_sale_row');
  execute (select def from clinic_reception.sale_stores_saved_defs where name = 'clinic_reception_supply_sale');
end $$;
revoke all on function clinic_reception.supply_sale_location_ok(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.supply_sale_row(uuid) from public, anon, authenticated;
revoke all on function public.clinic_reception_supply_sale(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_supply_sale(uuid, text, jsonb) to authenticated;
alter table clinic_reception.supply_sale_lines drop column location_id;
drop table clinic_reception.sale_locations;
drop table clinic_reception.sale_stores_saved_defs;
notify pgrst, 'reload schema';
commit;
