-- 20261219330000_asset_gift — «هدية من شركة (بدون مقابل)»: a fixed asset received free from a company (owner 2026-12-19 «موافق ابني
-- الهدايا», mockup docs/ui-references/mockups/20261219-asset-gift/asset-gift-a-equity-*.png, option «أ»).
-- A fifth funding 'gift' on «مصروف أو أصل ثابت» (public.clinic_finance_asset_choice, 20261217010000):
--   * asset only; the donor = an active supplier from the list (supplier_id) OR a typed company name (donor_name); the estimated market
--     value goes in `cost` (required > 0, as every funding); optional gift-letter reference (gift_ref). No attachment (no reusable
--     attachment store for this screen): reference only.
--   * approval by a different person (maker ≠ checker, unchanged): Dr 1211 / Cr the gift account, and the asset joins the asset register
--     (business_requests kind 'asset', method 'gift') so the existing monthly depreciation runs on it unchanged. No cash shift, no bank,
--     no supplier balance (no supplier_events row), no store movement.
--   * The gift account lives in ONE place: clinic_finance.gift_asset_account() (option «أ»: equity «أصول مهداة», added to capital). To switch
--     to «إيرادات أخرى» later, replace that one function.
-- The four existing fundings (store / supplier / cash / bank) are untouched: anchored patches add a branch each, exactly once; the old
-- bodies are saved in the existing clinic_finance.asset_choice_saved_defs. No new table.
-- Rollback: supabase/rollbacks/20261219330000_asset_gift.rollback.sql (refused once a gift request exists).
-- Live dry-run: tests/asset-gift-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/asset-gift-live-rollback.sql) >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.gift_asset_account()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_asset_choice(text,jsonb)') is null or to_regclass('clinic_finance.asset_choice_saved_defs') is null then
    raise exception 'طبّق «مصروف أو أصل ثابت» (20261217010000) الأول';
  end if;
  if not exists (select 1 from clinic_finance.accounts where code = '1211') then raise exception 'حساب 1211 مش موجود'; end if;
end $$;

-- the gift account: ONE place
create function clinic_finance.gift_asset_account() returns text language sql immutable set search_path = pg_catalog as $$ select '3120'::text $$;
revoke all on function clinic_finance.gift_asset_account() from public, anon, authenticated;
do $$
declare k text := clinic_finance.gift_asset_account();
begin
  if exists (select 1 from clinic_finance.accounts where code = k and (kind <> 'equity' or name <> 'أصول مهداة')) then
    raise exception 'رقم الحساب % مستخدم لحساب تاني', k;
  end if;
  insert into clinic_finance.accounts(code, name, kind) values (k, 'أصول مهداة', 'equity') on conflict (code) do nothing;
  if to_regclass('clinic_finance.account_config') is not null then
    -- under 0301 «رأس المال» (owner option «أ»: added to capital); 030402 «احتياطى راسمالى» is the alternative parent
    insert into clinic_finance.account_config(code, parent_code, is_system)
    values (k, (select code from clinic_finance.account_config
                 where code = '0301' and active and not archived and not is_postable), true) on conflict (code) do nothing;
  end if;
end $$;

-- the request row: donor + letter reference; funding 'gift' (asset only, donor required)
alter table clinic_finance.asset_classifications add column donor_name text, add column gift_ref text;
do $$
declare cn text; cd text;
begin
  select c.conname, pg_get_constraintdef(c.oid) into cn, cd from pg_constraint c
   where c.conrelid = 'clinic_finance.asset_classifications'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%funding = ANY%';
  if cn is null or cd not like '%bank%' or cd like '%gift%' then raise exception 'قيد «اتدفع منين» اتغيّر (%)', coalesce(cd, 'مش موجود'); end if;
  insert into clinic_finance.asset_choice_saved_defs values ('gift:constraint', cn || E'\n' || cd);
  execute format('alter table clinic_finance.asset_classifications drop constraint %I', cn);
end $$;
alter table clinic_finance.asset_classifications
  add constraint asset_classifications_funding_gift check (funding in ('store', 'supplier', 'cash', 'bank', 'gift')),
  add constraint asset_classifications_gift_rules check (funding <> 'gift' or (choice = 'asset' and shift_id is null and movement_id is null
    and (supplier_id is not null or length(btrim(coalesce(donor_name, ''))) >= 2)));

-- anchored patches (each anchor exactly once; the old bodies saved)
insert into clinic_finance.asset_choice_saved_defs values
  ('gift:public.clinic_finance_asset_choice(text,jsonb)', pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure)),
  ('gift:clinic_finance.asset_choice_row', pg_get_functiondef('clinic_finance.asset_choice_row(clinic_finance.asset_classifications)'::regprocedure));
do $$
declare d text; n int; i int;
  a text[] := array[
    $a1$if c.funding is null or c.funding not in ('store', 'supplier', 'cash', 'bank') then raise exception 'اختار اتدفع منين'; end if;$a1$,
    $a2$        if c.shift_id is null then raise exception 'اختار الوردية النقدية'; end if;
      end if;$a2$,
    $a3$cre := case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' else '1112' end;$a3$];
  b text[] := array[
    $b1$if c.funding is null or c.funding not in ('store', 'supplier', 'cash', 'bank', 'gift') then raise exception 'اختار اتدفع منين'; end if;
    if c.funding = 'gift' and c.choice <> 'asset' then raise exception 'الهدية بتتسجّل أصل ثابت بس'; end if;$b1$,
    $b2$        if c.shift_id is null then raise exception 'اختار الوردية النقدية'; end if;
      elsif c.funding = 'gift' then
        select id into c.supplier_id from public.inventory_suppliers where id = nullif(p->>'supplier_id', '')::uuid and active;
        if c.supplier_id is null then
          c.donor_name := btrim(coalesce(p->>'donor_name', ''));
          if length(c.donor_name) < 2 then raise exception 'اختار الشركة المُهدية أو اكتب اسمها'; end if;
        end if;
        c.gift_ref := nullif(btrim(coalesce(p->>'gift_ref', '')), '');
      end if;$b2$,
    $b3$cre := case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' when 'gift' then clinic_finance.gift_asset_account() else '1112' end;$b3$];
begin
  d := pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure);
  for i in 1 .. array_length(a, 1) loop
    n := (length(d) - length(replace(d, a[i], ''))) / length(a[i]);
    if n <> 1 then raise exception 'نقطة الربط % في clinic_finance_asset_choice اتغيّرت (% مرة، md5 %)', i, n, md5(d); end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
  d := pg_get_functiondef('clinic_finance.asset_choice_row(clinic_finance.asset_classifications)'::regprocedure);
  a := array[$c1$'credit', case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' else '1112' end,$c1$];
  b := array[$d1$'credit', case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' when 'gift' then clinic_finance.gift_asset_account() else '1112' end,
    'credit_name', (select name from clinic_finance.accounts where code = case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' when 'gift' then clinic_finance.gift_asset_account() else '1112' end),
    'donor', case when c.funding = 'gift' then coalesce((select name from public.inventory_suppliers where id = c.supplier_id), c.donor_name) end, 'gift_ref', c.gift_ref,$d1$];
  n := (length(d) - length(replace(d, a[1], ''))) / length(a[1]);
  if n <> 1 then raise exception 'نقطة الربط في asset_choice_row اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  execute replace(d, a[1], b[1]);
end $$;
revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;
revoke all on function clinic_finance.asset_choice_row(clinic_finance.asset_classifications) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
