-- The last line of clinic_reception.sync_stock rewrote the cost and price of EVERY reception item on every «تنفيذ» / «تحصيل» / «إنهاء الزيارة» (241 rows a call,
-- 4.4 million row updates since the statistics reset) although almost nothing changed. Now it writes only the items whose row would really change.
-- What each trigger on clinic_reception.items does with a rewrite that changes nothing:
--   zz_reception_fixed_price      sets the fixed price again                          -> same value, no need
--   zzzz_reception_price_keep     billable item, price came out 0: keeps the old one and LOGS it (price_zero_events) -> such items are still written, the log stays
--   zzzzz_reception_price_round   the unit rounding (clinic_prices.round_unit, 20261223100000), under the pharmacy ceiling; LOGS when the ceiling blocks it (price_round_events) -> such items are still written
--   reception_item_price_bridge   copies the price to the store item only when it changed -> nothing to copy
--   items_billable_from_inventory only when the linked store item changes              -> never fired by this line
--   _ro_wall                      refuses a system supervisor's own write             -> no write, nothing to refuse
--   catalog_input_changed         marks the catalogue as changed, only for «update of id, workspace_id, inventory_item_id» (20261212970000) -> never fired by this
--                                 line, before or after: the 241 rewrites did not send the reception screen to the full catalogue sync (measured in the live dry-run)
-- Rollback: supabase/rollbacks/20261224080000_stock_price_line_skip.rollback.sql — live dry-run: tests/stock-price-line-skip-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.price_line_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.sync_stock(uuid)') is null or to_regprocedure('clinic_prices.round_unit(numeric)') is null
     or (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items' and column_name in ('pricing_kind', 'fixed_sale_price', 'max_sale_price')) <> 3 then
    raise exception 'ملفات أسعار الأصناف ناقصة'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.price_line_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.price_line_saved_defs enable row level security;
revoke all on clinic_reception.price_line_saved_defs from public, anon, authenticated;
do $do$
declare d text := pg_get_functiondef('clinic_reception.sync_stock(uuid)'::regprocedure); n int; other text;
  a text := $a$where rx.workspace_id=p_workspace and rx.inventory_item_id is not null;$a$;
  b text := $b$where rx.workspace_id=p_workspace and rx.inventory_item_id is not null
  -- only the items whose row would really change (20261224080000): the row the price triggers would leave (fixed price, then the unit rounding, then the
  -- ceiling) is compared with the stored one. An item whose trigger LOGS something is still written: a billable price that comes out 0, a price the ceiling blocks
  and not exists (select 1 from public.inventory_items i
    cross join lateral (select greatest(rx.highest_cost,coalesce((select max(l2.unit_cost) from public.inventory_lots l2 where l2.item_id=rx.inventory_item_id),0)) cost) c
    cross join lateral (select (case when i.pricing_kind='fixed' and i.fixed_sale_price is not null then i.fixed_sale_price else round(c.cost*(1+rx.markup/100),2) end)::numeric(14,2) price) t
    cross join lateral (select clinic_prices.round_unit(t.price) price) u
    where i.id=rx.inventory_item_id and c.cost::numeric(14,4)=rx.highest_cost
      and case when t.price>0 then rx.sale_price=u.price and (t.price=u.price or i.max_sale_price is null or u.price<=i.max_sale_price)
               else rx.sale_price=t.price and (not coalesce(rx.patient_billable,false) or coalesce(i.current_sale_price,0)<=0) end);$b$;
begin
  -- the skip is right only for the triggers it was written from; and the catalogue mark must still listen to the link columns only, never to the price
  if exists (select 1 from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and t.tgname = 'catalog_input_changed'
              and (cardinality(t.tgattr::int2[]) = 0 or exists (select 1 from unnest(t.tgattr::int2[]) k join pg_attribute x on x.attrelid = t.tgrelid and x.attnum = k and x.attname in ('sale_price', 'highest_cost')))) then
    raise exception 'علامة تغيير الكتالوج بقت بتسمع للأسعار — راجع'; end if;
  select string_agg(t.tgname, ', ') into other from pg_trigger t where t.tgrelid = 'clinic_reception.items'::regclass and not t.tgisinternal and t.tgenabled <> 'D' and (t.tgtype & 16) <> 0
    and t.tgname not in ('zz_reception_fixed_price', 'zzzz_reception_price_keep', 'zzzzz_reception_price_round', 'reception_item_price_bridge', 'items_billable_from_inventory', '_ro_wall', 'catalog_input_changed');
  if other is not null then raise exception 'على جدول الأصناف trigger مش محسوب هنا: %', other; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'سطر الأسعار في sync_stock لقيته % مرة — راجع', n; end if;
  insert into clinic_reception.price_line_saved_defs(name, def) values ('clinic_reception.sync_stock(uuid)', d);
  execute replace(d, a, b);
  update clinic_reception.price_line_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = s.name::regprocedure);
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
