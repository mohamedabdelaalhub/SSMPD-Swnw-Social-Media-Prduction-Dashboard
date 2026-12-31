-- Rollback of 20261231700000_included_supplies_at_cost: the execution asks and charges as before. No data to undo: what was already recorded keeps its own amounts.
begin;
-- >>> rollback >>>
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
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
