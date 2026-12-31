-- Supplier invoice: what is written on the invoice is what lands on the supplier, the stock and the books.
-- Before: the cost of one piece was kept with 2 decimals (numeric(14,2)) and multiplied by the quantity again, so 5 packs of 1000 ml at 14 (0.014 a ml) were booked as 50 instead of 70, and
-- a pack of 1000 at 4 was not booked at all. Now the cost of a piece has 6 decimals in the stock movements and the lots. Every place that rounds the VALUE of a line to piastres still does.
-- No row is changed: old costs keep the value they had, and nothing is posted again. The two tables are rewritten once (short lock; run it when the stores are quiet).
-- A return to the supplier takes the goods out at the same exact cost (it cut it to 2 decimals too).
-- Rollback: supabase/rollbacks/20261231590000_piece_cost_six_decimals.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if (select count(*) from information_schema.columns where table_schema = 'public' and table_name in ('inventory_movements', 'inventory_lots') and column_name = 'unit_cost' and numeric_scale = 2) <> 2
    then raise exception 'دقة تكلفة القطعة مش زي المتوقع، أو تم تطبيق هذا الملف من قبل — لم يُطبَّق أي شيء'; end if;
end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);$q$,
     $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),6);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
alter table public.inventory_movements alter column unit_cost type numeric(18, 6);
alter table public.inventory_lots alter column unit_cost type numeric(18, 6);
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
