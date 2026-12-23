-- Rollback of 20261223110000_round_after_discount.sql. Lines saved meanwhile keep the price the patient was told: their effective percent stays
-- in orders.discount (the column keeps its wider type, so no invoiced amount moves); the granted percent is kept in clinic_prices.after_discount_granted.
begin;
set local lock_timeout = '5s';
-- >>> body >>>
drop trigger "_0_order_discount_same" on clinic_reception.orders;
drop trigger zzzzz_order_discount_effective on clinic_reception.orders;
drop function clinic_reception.order_discount_same();
drop function clinic_reception.order_discount_effective();
do $$ declare s record; begin
  for s in select * from clinic_prices.after_discount_saved where kind = 'function' loop execute s.def; end loop;
end $$;
create table if not exists clinic_prices.after_discount_granted(order_id uuid primary key, granted numeric not null, effective numeric not null, saved_at timestamptz not null default now());
alter table clinic_prices.after_discount_granted enable row level security;
revoke all on clinic_prices.after_discount_granted from public, anon, authenticated;
insert into clinic_prices.after_discount_granted(order_id, granted, effective)
  select id, discount_granted, discount from clinic_reception.orders where discount_granted is not null on conflict (order_id) do nothing;
alter table clinic_reception.orders drop column discount_granted;
comment on column clinic_reception.orders.discount is null;
drop function clinic_reception.unit_after_discount(uuid, numeric, numeric);
drop table clinic_prices.after_discount_saved;
select nextval('clinic_reception.catalog_input_epoch');
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
