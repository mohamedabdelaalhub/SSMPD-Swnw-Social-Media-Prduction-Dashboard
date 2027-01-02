-- «تنفيذ» and the pieces above a service's own components: two settings, both OFF until the answers come. With both off «تنفيذ» works exactly as today.
-- 1. clinic_reception.included_extra_at_cost_on(): in an «شاملة» service a piece above the components that is not marked as billed goes out at cost, no consent asked, nothing on the invoice.
--    The owner's rule of 2026-12-06 (20261206650000) says so and «مستلزمات الزيارة» already works that way; today «تنفيذ» asks for the consent and charges it. It lowers the fee of a doctor whose
--    contract deducts the cost of the included supplies, which is why it waits for a word.
-- 2. clinic_reception.unpriced_item_at_cost_on(): a piece with no sale price that is not marked as billed goes out at cost instead of stopping the execution (today it stops even with the consent).
--    An item marked as billed with no price is still refused.
-- Unchanged: a service that is not included (a priced item is billed, the same consent), the components, packages, stock, the entries of every other case.
-- Patched: clinic_reception.service_operation (two lines) and the execute wrapper of 20261125200000 (one condition).
-- Rollback: supabase/rollbacks/20270104306000_included_supplies_at_cost.rollback.sql — live test: tests/desk-fix-included-supplies-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: pieces above the components of an included service need «وافق المريض» and are charged
create function clinic_reception.included_extra_at_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_reception.included_extra_at_cost_on() from public, anon, authenticated;
-- false = as today: a piece with no sale price stops the execution
create function clinic_reception.unpriced_item_at_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_reception.unpriced_item_at_cost_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.service_operation(uuid,text,jsonb,uuid)', array['3b317fa08f189ec552b8ea5b256d76e9'], array['42055f74a8f9e2bd2313cd4c8ff21539']),
    ('clinic_reception.command_before_home_split(uuid,text,jsonb,uuid)', array['29792dd07cca64cd69f9f06935c0705e'], array['635ff6d6a5709e7684c2dcb70ee87507'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.service_operation(uuid,text,jsonb,uuid)', $q$included_qty:=least(actual_qty,included_qty);extra_qty:=actual_qty-included_qty;$q$,
     $q$included_qty:=least(actual_qty,included_qty);extra_qty:=actual_qty-included_qty;
   -- a piece above the components that the patient does not pay for: an included service, or an item with no sale price (20270104306000)
   if extra_qty>0 and not clinic_reception.item_billable(o.service_id,item.id) and ((item.sale_price<=0 and clinic_reception.unpriced_item_at_cost_on()) or (clinic_reception.included_extra_at_cost_on() and clinic_reception.order_supplies_included(o.id))) then included_qty:=actual_qty;extra_qty:=0;end if;$q$),
    ('clinic_reception.service_operation(uuid,text,jsonb,uuid)', $q$if extra_qty>0 and (coalesce((p_payload->>'additional_confirmed')::boolean,false) is not true or item.sale_price<=0) then$q$,
     $q$if extra_qty>0 and ((coalesce((p_payload->>'additional_confirmed')::boolean,false) is not true and (item.sale_price>0 or not clinic_reception.unpriced_item_at_cost_on())) or (item.sale_price<=0 and not clinic_reception.unpriced_item_at_cost_on())) then$q$),
    ('clinic_reception.command_before_home_split(uuid,text,jsonb,uuid)', $q$if (m->>'quantity')::numeric > inc then$q$,
     $q$if (m->>'quantity')::numeric > inc and not (clinic_reception.included_extra_at_cost_on() and clinic_reception.order_supplies_included(o.id)) and (not clinic_reception.unpriced_item_at_cost_on() or exists (select 1 from clinic_reception.items i0 where i0.id = nullif(m->>'item_id', '')::uuid and i0.sale_price > 0)) then$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
