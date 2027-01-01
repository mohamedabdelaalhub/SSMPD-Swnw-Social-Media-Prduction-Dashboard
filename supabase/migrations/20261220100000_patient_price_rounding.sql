-- «بلاش القروش» — every amount the PATIENT is charged is a whole pound, rounded UP, never down (owner rule 2026-12-20, standing:
-- «وديما بلاش القروش، يا تقرب لاقرب نصف جنيه يا أقرب جنيه بالزيادة مش بالنقصان»; main chat: whole pound, build A–E approved,
-- resolve-time only for price lists, a dedicated revenue account «فروق تقريب أسعار»). Live probe 2026-12-20 (read only): 88 / 241
-- reception item prices and 95 inventory prices carry piasters; 2 of 312 December service lines; price lists only a few single items;
-- no pharmacy ceiling set yet.
-- Helper: clinic_prices.round_patient(v) = ceil(v).
--   A. Item sale prices — BEFORE INSERT/UPDATE triggers that fire LAST (after the fixed-price, ceiling and zero-price triggers) on
--      clinic_reception.items.sale_price and public.inventory_items.current_sale_price round UP to the pound, whatever path writes
--      them (sync_stock cost × margin, the mirror, the standard markup, a pharmacy fixed price, an edit). With a pharmacy ceiling
--      (inventory_items.max_sale_price) the whole pound may not pass it: then the 0.50 step that stays ≤ the ceiling, else the price
--      stays as it is — that case is logged in clinic_reception.price_round_events. Existing prices round at their next write (every
--      execute runs sync_stock); nothing is rewritten here.
--   B. Price lists — clinic_prices.resolve (rename-wrapper, previous → clinic_prices.resolve_before_rounding, still called for
--      everything) returns a whole-pound 'price' (+ 'price_before_rounding') for a patient-paid line (no contract). The list data is
--      NOT rewritten. Contract / insurer prices are what the payer is billed: unchanged here (the patient's share is D).
--   C. Service invoice — BEFORE INSERT on clinic_reception.invoices: a service invoice of an order (not a package line) whose amount
--      has piasters (a % discount, a list price, …) is rounded UP; the difference is kept on invoices.patient_rounding and posted
--      after the insert as its own revenue line: 1122 → 4118 «فروق تقريب أسعار» (new income account), source 'price_rounding'.
--      The order, its discount %, the doctor fee, payouts and every report keep their exact cents (the doctor's share is computed on
--      the exact net, as before) — only the patient's invoice and this one revenue line change.
--   D. Coverage — the payer's share (claim) on a service invoice is reduced by the piasters so that the patient's share
--      (amount − payer) is a whole pound: one anchored line after the cover computation in the reception command (the function is
--      found by its text, exactly one, old body saved in clinic_prices.rounding_saved_defs for the exact rollback).
--   E. Issued invoices, receipts, claims and the journal are untouched: the rule applies to what is written from now on.
-- Rollback: supabase/rollbacks/20261220100000_patient_price_rounding.rollback.sql — live dry-run: tests/patient-price-rounding-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_prices.round_patient(numeric)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_prices.resolve(uuid,numeric,date,uuid)') is null or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regclass('clinic_finance.accounts') is null or to_regclass('clinic_reception.invoices') is null then
    raise exception 'ملفات الاستقبال / لوائح الأسعار / الحسابات غير مطبّقة'; end if;
  if (select count(*) from pg_proc where prosrc like '%left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;%') <> 1 then
    raise exception 'سطر حساب حصة جهة التغطية مش موجود مرة واحدة بالظبط'; end if;
end $$;
-- >>> body >>>
create function clinic_prices.round_patient(v numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$ select ceil(v) $$;
revoke all on function clinic_prices.round_patient(numeric) from public, anon, authenticated;

create table clinic_prices.rounding_saved_defs(sig text primary key, def text not null);
alter table clinic_prices.rounding_saved_defs enable row level security;
revoke all on clinic_prices.rounding_saved_defs from public, anon, authenticated;

create table clinic_reception.price_round_events(
  id bigserial primary key,
  at timestamptz not null default now(),
  source text not null check (source in ('reception_items', 'inventory_items')),
  inventory_item_id uuid,
  reception_item_id uuid,
  from_price numeric(14,2),
  to_price numeric(14,2),
  ceiling numeric(14,2));
alter table clinic_reception.price_round_events enable row level security;
revoke all on clinic_reception.price_round_events from public, anon, authenticated;
revoke all on sequence clinic_reception.price_round_events_id_seq from public, anon, authenticated;

-- A. an item price, rounded up, never above a pharmacy ceiling (whole pound, else the 0.50 step, else unchanged)
create function clinic_reception.round_item_price(v numeric, cap numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$
  select case when v is null or v <= 0 then v
              when cap is null or ceil(v) <= cap then ceil(v)
              when ceil(v * 2) / 2 <= cap then ceil(v * 2) / 2
              else v end
$$;
revoke all on function clinic_reception.round_item_price(numeric, numeric) from public, anon, authenticated;

create function clinic_reception.price_round_reception() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric; r numeric;
begin
  if new.sale_price is not null and new.sale_price > 0 and new.sale_price <> ceil(new.sale_price) then
    select nullif(to_jsonb(i)->>'max_sale_price', '')::numeric into cap from public.inventory_items i where i.id = new.inventory_item_id;
    r := clinic_reception.round_item_price(new.sale_price, cap);
    if r <> ceil(new.sale_price) then
      insert into clinic_reception.price_round_events(source, inventory_item_id, reception_item_id, from_price, to_price, ceiling)
        values ('reception_items', new.inventory_item_id, new.id, new.sale_price, r, cap);
    end if;
    new.sale_price := r;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_round_reception() from public, anon, authenticated;
create trigger zzzzz_reception_price_round before insert or update on clinic_reception.items
  for each row execute function clinic_reception.price_round_reception();

create function clinic_reception.price_round_inventory() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric := nullif(to_jsonb(new)->>'max_sale_price', '')::numeric; r numeric;
begin
  if new.current_sale_price is not null and new.current_sale_price > 0 and new.current_sale_price <> ceil(new.current_sale_price) then
    r := clinic_reception.round_item_price(new.current_sale_price, cap);
    if r <> ceil(new.current_sale_price) then
      insert into clinic_reception.price_round_events(source, inventory_item_id, from_price, to_price, ceiling)
        values ('inventory_items', new.id, new.current_sale_price, r, cap);
    end if;
    new.current_sale_price := r;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_round_inventory() from public, anon, authenticated;
create trigger zzzzz_inventory_price_round before insert or update on public.inventory_items
  for each row execute function clinic_reception.price_round_inventory();

-- B. price lists: a whole-pound patient price at resolve time (list data unchanged; contract prices unchanged)
alter function clinic_prices.resolve(uuid, numeric, date, uuid) rename to resolve_before_rounding;
revoke all on function clinic_prices.resolve_before_rounding(uuid, numeric, date, uuid) from public, anon, authenticated;
create function clinic_prices.resolve(p_service uuid, p_base numeric, p_date date, p_contract uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; pr numeric;
begin
  r := clinic_prices.resolve_before_rounding(p_service, p_base, p_date, p_contract);   -- arguments passed through unchanged (its refusals too)
  if p_contract is null and jsonb_typeof(r->'price') = 'number' then
    pr := (r->>'price')::numeric;
    if pr > 0 and pr <> ceil(pr) then
      r := r || jsonb_build_object('price', clinic_prices.round_patient(pr), 'price_before_rounding', pr);
    end if;
  end if;
  return r;
end $$;
revoke all on function clinic_prices.resolve(uuid, numeric, date, uuid) from public, anon, authenticated;

-- C. the patient's service invoice, rounded up; the difference is its own revenue line
insert into clinic_finance.accounts(code, name, kind) values ('4118', 'فروق تقريب أسعار', 'income') on conflict (code) do nothing;
do $$ begin   -- the chart's own row (system account, like every account created by a migration)
  if to_regclass('clinic_finance.account_config') is not null then
    insert into clinic_finance.account_config(code, is_system) values ('4118', true) on conflict (code) do nothing; end if;
end $$;
alter table clinic_reception.invoices add column patient_rounding numeric(14,2) not null default 0;

create function clinic_reception.invoice_round_patient() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.kind = 'service' and new.order_id is not null and new.package_id is null and new.amount <> ceil(new.amount) then
    new.patient_rounding := ceil(new.amount) - new.amount;
    new.amount := ceil(new.amount);
  end if;
  return new;
end $$;
revoke all on function clinic_reception.invoice_round_patient() from public, anon, authenticated;
create trigger invoice_round_patient before insert on clinic_reception.invoices
  for each row execute function clinic_reception.invoice_round_patient();

create function clinic_reception.invoice_round_post() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.patient_rounding > 0 then
    perform clinic_reception.post(new.workspace_id, 'price_rounding', new.id, 'فروق تقريب أسعار — ' || coalesce(new.description, 'خدمة'),
      '1122', '4118', new.patient_rounding,
      jsonb_build_object('patient_id', new.patient_id, 'visit_id', new.visit_id, 'order_id', new.order_id, 'invoice_id', new.id));
  end if;
  return null;
end $$;
revoke all on function clinic_reception.invoice_round_post() from public, anon, authenticated;
create trigger invoice_round_post after insert on clinic_reception.invoices
  for each row execute function clinic_reception.invoice_round_post();

-- D. coverage: the payer's share gives up the piasters so the patient's share is a whole pound
do $$
declare fn oid; d text; n int;
  a text := 'left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;';
  b text := 'left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;
    -- the patient pays whole pounds (20261220100000): the payer gives up the piasters
    if cover>0 and cover<i.amount then cover:=i.amount-clinic_prices.round_patient(i.amount-cover);end if;';
begin
  select p.oid into fn from pg_proc p where p.prosrc like '%' || a || '%';
  d := pg_get_functiondef(fn);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'cover anchor found % times (expected 1)', n; end if;
  insert into clinic_prices.rounding_saved_defs values (fn::regprocedure::text, d);
  execute replace(d, a, b);
end $$;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
