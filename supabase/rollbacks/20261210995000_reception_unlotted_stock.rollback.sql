-- Exact rollback of 20261210995000_reception_unlotted_stock: puts back the saved bodies of clinic_reception.sync_stock and mirror_stock,
-- removes the «بدون تشغيلة» reception lots and their sync («count», no source) rows, and drops lots.inventory_unlotted.
-- Refused once reception has really moved stock on such a lot (a movement with a source — consumption / transfer): that is real history.
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_reception.unlotted_stock_saved_defs') is null then raise exception 'الملف ده مش متطبّق (unlotted_stock_saved_defs مش موجود)'; end if;
  if exists (select 1 from clinic_reception.movements m join clinic_reception.lots l on l.id = m.lot_id where l.inventory_unlotted and m.source_id is not null) then
    raise exception 'الاستقبال صرف / نقل من رصيد «بدون تشغيلة» — التراجع هيكسر السجل، مايترجعش من هنا';
  end if;
  for r in select sig, def from clinic_reception.unlotted_stock_saved_defs order by sig loop
    execute r.def; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'متوقع دالتين محفوظتين، لقيت %', n; end if;
  delete from clinic_reception.movements m using clinic_reception.lots l where l.id = m.lot_id and l.inventory_unlotted and m.source_id is null;
  delete from clinic_reception.lots where inventory_unlotted;
end $$;
alter table clinic_reception.lots drop column inventory_unlotted;
drop table clinic_reception.unlotted_stock_saved_defs;
notify pgrst, 'reload schema';
commit;
