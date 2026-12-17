CREATE OR REPLACE FUNCTION clinic_finance.post_inventory_usage()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare a numeric;
begin if new.reference_type='reception' then return new;end if;
 if new.movement_type='issue' and coalesce(new.reference_type,'')<>'supplier_return' then
  a:=round(-new.quantity_delta*new.unit_cost,2);
  if a>0 then perform clinic_finance.post('inventory_usage',new.id,'استهلاك مستلزمات — '||coalesce(new.note,''),null,'5123','1131',a);end if;
 elsif new.movement_type='count_adjustment' then
  a:=round(abs(new.quantity_delta*new.unit_cost),2);
  if a>0 then perform clinic_finance.post('inventory_count',new.id,'تسوية جرد معتمدة — '||coalesce(new.note,''),null,
   case when new.quantity_delta>0 then '1131' else '5226' end,
   case when new.quantity_delta>0 then '4117' else '1131' end,a);end if;
 end if;
 return new;
end $function$
