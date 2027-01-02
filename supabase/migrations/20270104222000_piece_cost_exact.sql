-- Supplier invoice: what is written on the invoice is what lands on the supplier, the stock and the books.
-- Before: the cost of one piece was kept with 2 decimals and multiplied by the quantity again, so 5 packs of 1000 ml at 14 (0.014 a ml) were booked as 50 instead of 70, and a pack of 1000 at 4
-- was not booked at all. Now the cost of a piece is kept with up to 6 decimals in the stock movements and the lots. Every place that rounds the VALUE of a line to piastres still does.
-- No row is changed: old costs keep the value they had, and nothing is posted again. The two columns become numeric without a fixed scale, so PostgreSQL does not rewrite the tables (a fixed
-- (18,6) would); a small trigger keeps new costs at 6 decimals. Both tables are still locked for a moment: run it in a quiet hour of the stores. lock_timeout stops it, with nothing applied, if busy.
-- A return to the supplier and a clinic invoice take the goods out at the same exact cost (they cut it to 2 decimals too).
-- SALE PRICES DO NOT MOVE: where a price is worked out from the cost, the cost is still cut to 2 decimals (clinic_finance.price_cost). Whether prices should follow the exact cost is the
-- financial manager's answer: clinic_finance.price_follows_exact_cost_on() is false = as today.
-- THE WAY BACK is refused once a cost with more than 2 decimals was recorded: in practice, after the first supplier invoice of small pieces.
-- Rollback: supabase/rollbacks/20270104222000_piece_cost_exact.rollback.sql — live test: tests/check-fix-piece-cost-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if (select count(*) from information_schema.columns where table_schema = 'public' and table_name in ('inventory_movements', 'inventory_lots') and column_name = 'unit_cost' and numeric_scale = 2) <> 2
    then raise exception 'دقة تكلفة القطعة مش زي المتوقع، أو تم تطبيق هذا الملف من قبل — لم يُطبَّق أي شيء'; end if;
end $$;
-- false = as today: a sale price is worked out from the cost of a piece cut to 2 decimals
create function clinic_finance.price_follows_exact_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.price_follows_exact_cost_on() from public, anon, authenticated;
create function clinic_finance.price_cost(p_cost numeric) returns numeric language sql stable set search_path = pg_catalog as $$
  select case when clinic_finance.price_follows_exact_cost_on() then p_cost else round(p_cost, 2) end $$;
revoke all on function clinic_finance.price_cost(numeric) from public, anon, authenticated;
create function clinic_finance.piece_cost_scale() returns trigger language plpgsql set search_path = pg_catalog as $$ begin new.unit_cost := round(new.unit_cost, 6); return new; end $$;
revoke all on function clinic_finance.piece_cost_scale() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', array['294ee2375b97ad70d19be1f54aab8148'], array['d6a8e0411df462f125888b8fdca70ad7']),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', array['2661fea092b3a191e0099e5b4f2745b9'], array['7cd4ec44c04ca7fc08b00677dba8eccc']),
    ('clinic_finance.inventory_highest_purchase(uuid)', array['f1a54d81a9361529182487b926399795'], array['392bc86df362b4619544c968b31a4520']),
    ('clinic_finance.inventory_store_cost(uuid)', array['a7490df8a03698fb01eeb7cdd032fd60'], array['c198d1f7a7e438cdba11dd4e2250cf29']),
    ('clinic_finance.inventory_price_new_lot()', array['aeb674225f5f63d13f9e3f81473e0502'], array['7a713ac987f53768ba8bb197c9d91767'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);$q$,
     $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),6);$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$-a.qty,round(a.unit_cost,2),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,2))*a.qty,2)$q$,
     $q$-a.qty,round(a.unit_cost,6),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,6))*a.qty,2)$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$cost:=cost+round(round(a.unit_cost,2)*a.qty,2);$q$,
     $q$cost:=cost+round(round(a.unit_cost,6)*a.qty,2);$q$),
    ('clinic_finance.inventory_highest_purchase(uuid)', $q$select max(unit_cost) from$q$,
     $q$select clinic_finance.price_cost(max(unit_cost)) from$q$),
    ('clinic_finance.inventory_store_cost(uuid)', $q$(select max(l.unit_cost) from$q$,
     $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$),
    ('clinic_finance.inventory_price_new_lot()', $q$select l.unit_cost into c from$q$,
     $q$select clinic_finance.price_cost(l.unit_cost) into c from$q$),
    ('clinic_finance.inventory_price_new_lot()', $q$(select max(l.unit_cost) from$q$,
     $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
alter table public.inventory_movements alter column unit_cost type numeric;
alter table public.inventory_lots alter column unit_cost type numeric;
create trigger a0_piece_cost before insert or update of unit_cost on public.inventory_movements for each row execute function clinic_finance.piece_cost_scale();
create trigger a0_piece_cost before insert or update of unit_cost on public.inventory_lots for each row execute function clinic_finance.piece_cost_scale();
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
