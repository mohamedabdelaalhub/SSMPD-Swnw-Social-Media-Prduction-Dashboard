-- Rollback of 20261231590000_piece_cost_six_decimals: back to 2 decimals, only while no movement or lot needs more (else it stops: rounding them would change recorded values).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from public.inventory_movements where unit_cost <> round(unit_cost, 2)) or exists (select 1 from public.inventory_lots where unit_cost <> round(unit_cost, 2)) then
    raise exception 'فيه حركات اتسجلت بتكلفة أدق من قرشين — الرجوع هيغيّر قيمتها، فمتوقف'; end if;
end $$;
alter table public.inventory_movements alter column unit_cost type numeric(14, 2);
alter table public.inventory_lots alter column unit_cost type numeric(14, 2);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),6);$q$,
     $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
