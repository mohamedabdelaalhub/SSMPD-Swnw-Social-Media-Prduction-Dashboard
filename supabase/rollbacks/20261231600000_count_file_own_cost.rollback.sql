-- Rollback of 20261231600000_count_file_own_cost: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', $q$   delta:=qty-expected;
   cost:=coalesce(nullif(public.inventory_location_cost(b.location_id,iid,lid,false),0),(select nullif(l.unit_cost,0) from public.inventory_lots l where l.id=lid),
    (select nullif(sum(m.quantity_delta*m.unit_cost)/nullif(sum(m.quantity_delta),0),0) from public.inventory_movements m where m.item_id=iid and m.quantity_delta>0),case when delta>0 then cost end);
$q$,
     $q$   delta:=qty-expected;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
