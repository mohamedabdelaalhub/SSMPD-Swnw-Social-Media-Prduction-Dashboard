-- ROLLBACK of 20261210_unlotted_stock_lots_apply.sql: puts every re-pointed movement back to NO lot, removes the internal lots it created and
-- the reception lots / sync rows that mirror them. Refused if anything was consumed / moved on those lots since (that stock is real history
-- now) — then the lots stay. The audit rows stay as history. Quantities and accounting are untouched either way.
begin;
set local lock_timeout = '5s';
do $r$
declare f record; n int;
begin
  if to_regclass('clinic_reception.unlotted_lots_fix') is null then raise exception 'الملف ده مش متطبّق (unlotted_lots_fix مش موجود)'; end if;
  for f in select * from clinic_reception.unlotted_lots_fix loop
    if exists (select 1 from public.inventory_movements m where m.lot_id = f.lot_id and not (m.id = any(f.movement_ids))) then
      raise exception 'التشغيلة % عليها حركات جديدة بعد التطبيق — مايترجعش', left(f.lot_id::text, 8); end if;
    if exists (select 1 from clinic_reception.movements m join clinic_reception.lots l on l.id = m.lot_id
                where l.inventory_lot_id = f.lot_id and m.source_id is not null) then
      raise exception 'الاستقبال صرف من التشغيلة % — مايترجعش', left(f.lot_id::text, 8); end if;
    delete from clinic_reception.movements m using clinic_reception.lots l where l.id = m.lot_id and l.inventory_lot_id = f.lot_id and m.source_id is null;
    delete from clinic_reception.lots where inventory_lot_id = f.lot_id;
    update public.inventory_movements set lot_id = null where id = any(f.movement_ids) and lot_id = f.lot_id;
    get diagnostics n = row_count;
    if n <> cardinality(f.movement_ids) then raise exception 'رجّع % حركة من % — وقف', n, cardinality(f.movement_ids); end if;
    delete from public.inventory_lots where id = f.lot_id;
  end loop;
  drop table clinic_reception.unlotted_lots_fix;
end $r$;
commit;
