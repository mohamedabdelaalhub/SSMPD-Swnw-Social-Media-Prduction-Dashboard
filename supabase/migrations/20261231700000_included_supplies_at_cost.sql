-- «شاملة الأدوية والمستلزمات»: a supply above the service's own components is no longer charged to the patient at «تنفيذ».
-- The owner's rule (2026-12-06, 20261206650000): an included service → the patient pays the service only and the items go out at cost; an item keeps being billed
-- inside it only when it is marked so (clinic_reception.item_billable: the per-service exception, else the item's own mark). «مستلزمات الزيارة» already works that way.
-- Before: «تنفيذ» counted every piece above the components as a paid extra without asking the rule: it refused («أكد موافقة المريض…»), and after «وافق المريض» it charged
--   the piece and still wrote «شاملة» on the invoice.
-- Now, for a piece above the components:
--   1) included service and the item is not marked as billed → 'included': at cost, no consent asked, nothing on the invoice.
--   2) an item with no sale price that is not marked as billed → the same («an item with no sale price stays at cost, so it never blocks an execution»). It used to stop
--      with the consent message even when consent was given. An item marked as billed with no price is still refused, now by its own message (reception_price_missing_guard).
-- Unchanged: a service that is not included (a priced item is billed, the same consent), the components, packages, stock, the entries of every other case.
-- The doctor's share: a contract that deducts «تكلفة المشمول» deducts these pieces too, as it does for the components.
-- The «overage» of the execute wrapper leaves such a piece out too, or a billed item of the same service would be stopped by it.
-- Patched in place on exact anchors: clinic_reception.service_operation (two lines) and the execute wrapper of 20261125200000 (one condition).
-- Rollback: supabase/rollbacks/20261231700000_included_supplies_at_cost.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^clinic_reception\.service_operation$',
       $a$included_qty:=least(actual_qty,included_qty);extra_qty:=actual_qty-included_qty;$a$,
       $b$included_qty:=least(actual_qty,included_qty);extra_qty:=actual_qty-included_qty;
   -- a piece above the components that the patient does not pay for: an included service, or an item with no sale price (20261231700000)
   if extra_qty>0 and not clinic_reception.item_billable(o.service_id,item.id) and (item.sale_price<=0 or clinic_reception.order_supplies_included(o.id)) then included_qty:=actual_qty;extra_qty:=0;end if;$b$),
      (2, '^clinic_reception\.service_operation$',
       $a$if extra_qty>0 and (coalesce((p_payload->>'additional_confirmed')::boolean,false) is not true or item.sale_price<=0) then$a$,
       $b$if extra_qty>0 and item.sale_price>0 and coalesce((p_payload->>'additional_confirmed')::boolean,false) is not true then$b$),
      (3, '^(clinic_reception\.command_before_|public\.clinic_reception_command$)',
       $a$if (m->>'quantity')::numeric > inc then$a$,
       $b$if (m->>'quantity')::numeric > inc and not clinic_reception.order_supplies_included(o.id) and exists (select 1 from clinic_reception.items i0 where i0.id = nullif(m->>'item_id', '')::uuid and i0.sale_price > 0) then$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
