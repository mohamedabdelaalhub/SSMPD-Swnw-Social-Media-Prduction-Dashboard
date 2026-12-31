-- A count approved from a file takes the stock's own cost, like the count of the screen (inventory_approve_count).
-- Before: it took the cost typed in the file. With 0 pieces and no cost the goods left and nothing was posted, so the books kept their value and the next purchase got a wrong average;
-- with a wrong cost in the file the shortage was posted at it.
-- Now, in count mode: a shortage always goes out at the lot's / the store's own cost; a surplus too, and the file's cost is used only when the item has no cost of its own.
-- The opening balance from a file is as before. Movements already recorded are not touched.
-- Rollback: supabase/rollbacks/20261231600000_count_file_own_cost.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', $q$   delta:=qty-expected;
$q$,
     $q$   delta:=qty-expected;
   cost:=coalesce(nullif(public.inventory_location_cost(b.location_id,iid,lid,false),0),(select nullif(l.unit_cost,0) from public.inventory_lots l where l.id=lid),
    (select nullif(sum(m.quantity_delta*m.unit_cost)/nullif(sum(m.quantity_delta),0),0) from public.inventory_movements m where m.item_id=iid and m.quantity_delta>0),case when delta>0 then cost end);
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
