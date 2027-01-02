-- Exact way back of 20270104306000_included_supplies_at_cost.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.command_before_home_split(uuid,text,jsonb,uuid)', array['635ff6d6a5709e7684c2dcb70ee87507'], array['29792dd07cca64cd69f9f06935c0705e']),
    ('clinic_reception.service_operation(uuid,text,jsonb,uuid)', array['42055f74a8f9e2bd2313cd4c8ff21539'], array['3b317fa08f189ec552b8ea5b256d76e9'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.command_before_home_split(uuid,text,jsonb,uuid)', $q$if (m->>'quantity')::numeric > inc and not (clinic_reception.included_extra_at_cost_on() and clinic_reception.order_supplies_included(o.id)) and (not clinic_reception.unpriced_item_at_cost_on() or exists (select 1 from clinic_reception.items i0 where i0.id = nullif(m->>'item_id', '')::uuid and i0.sale_price > 0)) then$q$,
     $q$if (m->>'quantity')::numeric > inc then$q$),
    ('clinic_reception.service_operation(uuid,text,jsonb,uuid)', $q$if extra_qty>0 and ((coalesce((p_payload->>'additional_confirmed')::boolean,false) is not true and (item.sale_price>0 or not clinic_reception.unpriced_item_at_cost_on())) or (item.sale_price<=0 and not clinic_reception.unpriced_item_at_cost_on())) then$q$,
     $q$if extra_qty>0 and (coalesce((p_payload->>'additional_confirmed')::boolean,false) is not true or item.sale_price<=0) then$q$),
    ('clinic_reception.service_operation(uuid,text,jsonb,uuid)', $q$included_qty:=least(actual_qty,included_qty);extra_qty:=actual_qty-included_qty;
   -- a piece above the components that the patient does not pay for: an included service, or an item with no sale price (20270104306000)
   if extra_qty>0 and not clinic_reception.item_billable(o.service_id,item.id) and ((item.sale_price<=0 and clinic_reception.unpriced_item_at_cost_on()) or (clinic_reception.included_extra_at_cost_on() and clinic_reception.order_supplies_included(o.id))) then included_qty:=actual_qty;extra_qty:=0;end if;$q$,
     $q$included_qty:=least(actual_qty,included_qty);extra_qty:=actual_qty-included_qty;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.unpriced_item_at_cost_on();
drop function clinic_reception.included_extra_at_cost_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
