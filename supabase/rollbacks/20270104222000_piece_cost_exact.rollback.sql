-- Exact way back of 20270104222000_piece_cost_exact. Back to 2 decimals, only while no movement or lot needs more (else it stops: rounding them would change recorded values).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from public.inventory_movements where unit_cost <> round(unit_cost, 2)) or exists (select 1 from public.inventory_lots where unit_cost <> round(unit_cost, 2)) then
    raise exception 'فيه حركات اتسجلت بتكلفة أدق من قرشين — الرجوع هيغيّر قيمتها، فمتوقف'; end if;
end $$;
drop trigger a0_piece_cost on public.inventory_movements;
drop trigger a0_piece_cost on public.inventory_lots;
-- this direction does rewrite the two tables: a quiet hour
alter table public.inventory_movements alter column unit_cost type numeric(14, 2);
alter table public.inventory_lots alter column unit_cost type numeric(14, 2);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.inventory_price_new_lot()', array['7a713ac987f53768ba8bb197c9d91767'], array['aeb674225f5f63d13f9e3f81473e0502']),
    ('clinic_finance.inventory_store_cost(uuid)', array['c198d1f7a7e438cdba11dd4e2250cf29'], array['a7490df8a03698fb01eeb7cdd032fd60']),
    ('clinic_finance.inventory_highest_purchase(uuid)', array['392bc86df362b4619544c968b31a4520'], array['f1a54d81a9361529182487b926399795']),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', array['7cd4ec44c04ca7fc08b00677dba8eccc'], array['2661fea092b3a191e0099e5b4f2745b9']),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', array['d6a8e0411df462f125888b8fdca70ad7'], array['294ee2375b97ad70d19be1f54aab8148'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.inventory_price_new_lot()', $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$,
     $q$(select max(l.unit_cost) from$q$),
    ('clinic_finance.inventory_price_new_lot()', $q$select clinic_finance.price_cost(l.unit_cost) into c from$q$,
     $q$select l.unit_cost into c from$q$),
    ('clinic_finance.inventory_store_cost(uuid)', $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$,
     $q$(select max(l.unit_cost) from$q$),
    ('clinic_finance.inventory_highest_purchase(uuid)', $q$select clinic_finance.price_cost(max(unit_cost)) from$q$,
     $q$select max(unit_cost) from$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$cost:=cost+round(round(a.unit_cost,6)*a.qty,2);$q$,
     $q$cost:=cost+round(round(a.unit_cost,2)*a.qty,2);$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$-a.qty,round(a.unit_cost,6),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,6))*a.qty,2)$q$,
     $q$-a.qty,round(a.unit_cost,2),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,2))*a.qty,2)$q$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),6);$q$,
     $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.piece_cost_scale();
drop function clinic_finance.price_cost(numeric);
drop function clinic_finance.price_follows_exact_cost_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
