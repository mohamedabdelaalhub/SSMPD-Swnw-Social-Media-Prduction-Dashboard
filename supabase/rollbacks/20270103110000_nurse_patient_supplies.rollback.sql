-- Rollback of 20270103110000_nurse_patient_supplies.sql. Refused while a line still waits for an answer, a confirmed line waits for «إنهاء الزيارة» or a line without a price is not settled:
-- answer them first, or the record of what was used would be lost. Supplies already added to a bill stay as they are. The recorded lines go to a kept copy.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure);
  a1 text := $t$and m.source_id = od.id and m.kind = 'included') bom_cost$t$;
  b1 text := $t$and (m.source_id = od.id and (m.kind = 'included' or m.kind = 'sale' and clinic_reception.nurse_supplies_on())
                    or clinic_reception.nurse_supplies_on() and m.source_id in (select va.id from clinic_reception.visit_supply_adds va where va.order_id = od.id))) bom_cost$t$;
  b2 text := $t$
      if clinic_reception.nurse_supplies_on() and (exists (select 1 from clinic_reception.movements bm where bm.source_id = ord.id and bm.item_id = rx and bm.kind = 'sale')
           or exists (select 1 from clinic_reception.visit_supply_adds va where va.order_id = ord.id and va.item_id = rx)) then
        raise exception 'صنف «%» مسجل على هذه الخدمة من قبل. احذفه من القائمة حتى لا يُخصم مرتين.', it.name; end if;$t$;
begin
  if exists (select 1 from clinic_reception.nurse_supplies where status in ('waiting', 'confirmed', 'parked')) then raise exception 'توجد مستلزمات سجلها التمريض ولم تُراجَع بعد — لم يُرجَع أي شيء'; end if;
  if md5(d) <> '0049ebf972cf8f28db8f2aaebc9da542' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(replace(d, b1, a1), b2, '');
  if md5(pg_get_functiondef('clinic_reception.visit_usage_full(uuid,text,jsonb)'::regprocedure)) <> 'd12109fcf1ee46fe28c59df84ef2a1ee' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop trigger nurse_supplies_at_close on clinic_reception.visits;
drop function public.nurse_supplies(uuid, text, jsonb);
drop function clinic_reception.nurse_supplies_at_close();
drop function clinic_reception.nurse_supply_post(clinic_reception.nurse_supplies);
drop function clinic_reception.nurse_supply_free(uuid, uuid, uuid);
drop function clinic_reception.nurse_supply_seen(uuid, uuid, uuid);
drop function clinic_reception.nurse_supply_kind(uuid, uuid);
drop function clinic_reception.nurse_supplies_on();
do $$ begin
  if exists (select 1 from clinic_reception.nurse_supplies) then
    execute 'create table clinic_reception.nurse_supplies_kept_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS') || ' as select * from clinic_reception.nurse_supplies'; end if;
end $$;
do $$ declare t text; begin
  for t in select c.relname from pg_class c where c.relnamespace = 'clinic_reception'::regnamespace and c.relkind = 'r' and c.relname like 'nurse\_supplies\_kept\_%' loop
    execute format('alter table clinic_reception.%I enable row level security', t); execute format('revoke all on clinic_reception.%I from public, anon, authenticated', t); end loop;
end $$;
drop table clinic_reception.nurse_supplies;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
