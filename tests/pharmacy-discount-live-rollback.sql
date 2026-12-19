-- Live dry-run of 20261219360000_pharmacy_discount_invoice («فاتورة صيدلية بسعر البيع») — ONE transaction ending in ROLLBACK: nothing is kept.
-- A THROWAWAY super_admin (rolled back) saves, through public.inventory_direct_invoice, a pharmacy invoice of 3 real active items from a real
-- active supplier into the central store, then an ORDINARY invoice of the same items at the same computed cost. Checks: the cost per package
-- is sale × (1 − %) (the client figure ignored); stock and posting of the pharmacy invoice equal the ordinary invoice's; each item becomes
-- «سعر ثابت» = pharmacy price per piece with the same ceiling + a price-history row; a higher price is refused, a lower one allowed; a retry
-- returns the same invoice; every other item and every older invoice untouched; the rollback block refuses once a line exists.
-- Output: one table + «999 all checks». No names printed; ids cut to 8 characters.
begin;
set local statement_timeout = '60s';
create temp table ph_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ph_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare au uuid := gen_random_uuid(); a uuid;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (au, 'authenticated', 'authenticated', 'ph-dryrun-' || left(au::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (au, 'ph-dryrun-' || left(au::text, 8) || '@invalid.test', 'تجربة فاتورة صيدلية (rollback)', 'super_admin', true);
  select id into a from public.admins where user_id = au;
  insert into ph_ctx values ('au', au), ('a', a),
    ('sup', (select id::text from public.inventory_suppliers where active order by name limit 1)),
    ('items', (select string_agg(id::text, ',' order by n) from (select i.id, row_number() over (order by i.name) n from public.inventory_items i
                where i.active and i.units_per_pack > 0 and i.pricing_kind <> 'fixed' order by i.name limit 3) z)),
    ('receipts', (select count(*)::text from clinic_finance.supplier_receipts)),
    ('receipts_md5', (select md5(coalesce(string_agg(r.id::text || ':' || r.invoice_total, ',' order by r.id), '')) from clinic_finance.supplier_receipts r)),
    ('rpc_md5', md5(pg_get_functiondef('public.inventory_direct_invoice(text,jsonb)'::regprocedure)));
  insert into ph_ctx values ('others_md5', (select md5(string_agg(i.id::text || ':' || i.current_sale_price || ':' || i.pricing_kind || ':' || coalesce(i.fixed_sale_price::text, '-'), ',' order by i.id))
    from public.inventory_items i where not (i.id::text = any (string_to_array((select vv from ph_ctx where kk = 'items'), ',')))));
  insert into ph_res(chk, ok, detail) values ('00 throwaway super_admin (rolled back), an active supplier, 3 active non-fixed items',
    a is not null and (select vv from ph_ctx where kk = 'sup') is not null and array_length(string_to_array((select vv from ph_ctx where kk = 'items'), ','), 1) = 3,
    'actor ' || left(a::text, 8));
end $pre$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_direct_invoice(text,jsonb)') is null then raise exception 'طبّق «فاتورة مورد مباشرة» (20261122270000) الأول'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items' and column_name = 'fixed_sale_price') then
    raise exception 'طبّق «سعر بيع ثابت» (20261127280000) الأول'; end if;
end $$;

-- the ceiling (null = no ceiling: every existing item unchanged)
alter table public.inventory_items add column max_sale_price numeric(14,2) check (max_sale_price is null or max_sale_price >= 0);
create function public.inventory_max_sale_price_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.max_sale_price is not null and new.current_sale_price > new.max_sale_price then
    raise exception 'لا يُباع الصنف بأعلى من سعر الصيدلية (% ج.م للقطعة) — «%»', new.max_sale_price, new.name
      using errcode = '23514', hint = 'max_sale_price';
  end if;
  return new;
end $$;
revoke all on function public.inventory_max_sale_price_guard() from public, anon, authenticated;
create trigger zzz_inventory_max_sale_price before insert or update on public.inventory_items
  for each row execute function public.inventory_max_sale_price_guard();

-- the paper's figures per line
create table clinic_finance.pharmacy_invoice_lines(
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null,
  item_id uuid not null references public.inventory_items(id),
  packs numeric(14,3) not null check (packs > 0),
  sale_package_price numeric(14,2) not null check (sale_package_price > 0),
  discount_percent numeric(6,3) not null check (discount_percent >= 0 and discount_percent < 100),
  package_cost numeric(14,2) not null check (package_cost >= 0),
  unit_sale_price numeric(14,2) not null check (unit_sale_price >= 0),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  unique (receipt_id, item_id));
alter table clinic_finance.pharmacy_invoice_lines enable row level security;
revoke all on clinic_finance.pharmacy_invoice_lines from public, anon, authenticated;

-- the save: rename-wrapper
alter function public.inventory_direct_invoice(text, jsonb) set schema clinic_finance;
alter function clinic_finance.inventory_direct_invoice(text, jsonb) rename to inventory_direct_invoice_before_pharmacy;
revoke all on function clinic_finance.inventory_direct_invoice_before_pharmacy(text, jsonb) from public, anon, authenticated;

create function public.inventory_direct_invoice(p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- pharmacy_discount wrapper
declare me uuid := public.my_admin_id(); r jsonb; res jsonb; it public.inventory_items%rowtype; lines jsonb := '[]'; fig jsonb := '[]';
  sp numeric; pct numeric; pc numeric; up numeric; packs numeric; x jsonb;
begin
  if p_action <> 'save' or coalesce(p_payload->>'pharmacy', '') <> 'true' or jsonb_typeof(p_payload->'lines') is distinct from 'array' then
    return clinic_finance.inventory_direct_invoice_before_pharmacy(p_action, p_payload);
  end if;
  for r in select * from jsonb_array_elements(p_payload->'lines') loop
    select * into it from public.inventory_items where id = case when r->>'item_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (r->>'item_id')::uuid end and active;
    if not found then raise exception 'صنف غير موجود في الفاتورة'; end if;
    begin sp := (r->>'sale_package_price')::numeric; pct := coalesce(nullif(r->>'discount_percent', '')::numeric, 0);
    exception when others then raise exception 'راجع سعر البيع والخصم لـ«%»', it.name; end;
    if sp is null or sp <= 0 or sp > 1000000 or sp <> round(sp, 2) or sp::text in ('NaN', 'Infinity', '-Infinity') then
      raise exception 'اكتب سعر البيع للعبوة لـ«%»', it.name; end if;
    if pct < 0 or pct >= 100 or pct <> round(pct, 3) or pct::text in ('NaN', 'Infinity', '-Infinity') then
      raise exception 'نسبة الخصم لـ«%» لازم تكون من 0 لأقل من 100', it.name; end if;
    pc := round(sp * (1 - pct / 100), 2);
    up := round(sp / it.units_per_pack, 2);
    packs := round(nullif(r->>'quantity', '')::numeric / it.units_per_pack, 3);
    lines := lines || jsonb_build_array((r - 'sale_package_price' - 'discount_percent') || jsonb_build_object('package_cost', pc));
    fig := fig || jsonb_build_array(jsonb_build_object('item_id', it.id, 'packs', packs, 'sp', sp, 'pct', pct, 'pc', pc, 'up', up));
  end loop;
  res := clinic_finance.inventory_direct_invoice_before_pharmacy('save', (p_payload - 'pharmacy') || jsonb_build_object('lines', lines));
  if coalesce((res->>'repeat')::boolean, false) then return res || jsonb_build_object('pharmacy', true); end if;
  for x in select * from jsonb_array_elements(fig) loop
    insert into clinic_finance.pharmacy_invoice_lines(receipt_id, item_id, packs, sale_package_price, discount_percent, package_cost, unit_sale_price, created_by)
      values ((res->>'id')::uuid, (x->>'item_id')::uuid, (x->>'packs')::numeric, (x->>'sp')::numeric, (x->>'pct')::numeric, (x->>'pc')::numeric, (x->>'up')::numeric, me);
    select * into it from public.inventory_items where id = (x->>'item_id')::uuid for update;
    perform set_config('inventory.fixed_price_change', '1', true);
    if it.current_sale_price is distinct from (x->>'up')::numeric or it.pricing_kind <> 'fixed' then
      insert into public.inventory_price_history(item_id, previous_price, new_price, previous_markup, new_markup, changed_by)
        values (it.id, it.current_sale_price, (x->>'up')::numeric, it.markup_percent, it.markup_percent, me);
    end if;
    update public.inventory_items set pricing_kind = 'fixed', fixed_sale_price = (x->>'up')::numeric, max_sale_price = (x->>'up')::numeric, updated_at = now()
     where id = it.id;
    perform set_config('inventory.fixed_price_change', '', true);
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail)
      values (it.id, 'pharmacy_price', me, 'سعر الصيدلية ' || (x->>'up') || ' للقطعة (سعر البيع ' || (x->>'sp') || ' للعبوة، خصم ' || (x->>'pct') || '%) — فاتورة ' || coalesce(res->>'reference', ''));
  end loop;
  return res || jsonb_build_object('pharmacy', true,
    'sale_total', (select round(sum((fx->>'sp')::numeric * (fx->>'packs')::numeric), 2) from jsonb_array_elements(fig) fx),
    'items', fig);
end $$;
revoke all on function public.inventory_direct_invoice(text, jsonb) from public, anon;
grant execute on function public.inventory_direct_invoice(text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $run$
declare au uuid := (select vv::uuid from ph_ctx where kk = 'au'); sup uuid := (select vv::uuid from ph_ctx where kk = 'sup');
  its uuid[] := string_to_array((select vv from ph_ctx where kk = 'items'), ',')::uuid[]; upp numeric[]; sp numeric[] := array[100, 65, 240];
  pct numeric[] := array[12, 5, 8]; packs numeric[] := array[2, 1, 1]; pc numeric[]; i int; tok uuid := gen_random_uuid();
  today date := (now() at time zone 'Africa/Cairo')::date; ref text := 'DRY-PH-' || left(gen_random_uuid()::text, 6);
  ph jsonb; ord jsonb; rep jsonb; pl jsonb := '[]'; ol jsonb := '[]'; e1 text; e2 text; e3 text; e4 text; ok_hist boolean := true; ok_px boolean := true;
  st0 numeric[]; st1 numeric[]; st2 numeric[]; bal0 numeric; bal1 numeric; bal2 numeric; acc_ph text; acc_ord text; exp_total numeric := 0;
begin
  select array_agg(i.units_per_pack order by x.n) into upp from unnest(its) with ordinality x(id, n) join public.inventory_items i on i.id = x.id;
  for i in 1 .. 3 loop
    pc[i] := round(sp[i] * (1 - pct[i] / 100), 2); exp_total := exp_total + round(packs[i] * upp[i] * pc[i] / upp[i], 2);
    pl := pl || jsonb_build_array(jsonb_build_object('item_id', its[i], 'quantity', packs[i] * upp[i], 'package_cost', 1, 'sale_package_price', sp[i], 'discount_percent', pct[i],
      'lot_number', 'DRY-L' || i, 'expiry_date', (today + 400)::text));
    ol := ol || jsonb_build_array(jsonb_build_object('item_id', its[i], 'quantity', packs[i] * upp[i], 'package_cost', pc[i], 'lot_number', 'DRY-O' || i, 'expiry_date', (today + 400)::text));
  end loop;
  select array_agg(public.inventory_location_balance('00000000-0000-4000-8000-000000000001', x.id) order by x.n) into st0 from unnest(its) with ordinality x(id, n);
  bal0 := clinic_finance.supplier_balance(sup);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', au, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', au::text, true);
  execute 'set local role authenticated';
  begin perform public.inventory_direct_invoice('save', jsonb_build_object('pharmacy', true, 'supplier_id', sup, 'location_id', '00000000-0000-4000-8000-000000000001',
      'reference', ref || '-X', 'invoice_date', today, 'token', gen_random_uuid(), 'lines', jsonb_build_array(pl->0 || '{"discount_percent": 100}')));
    e1 := 'ALLOWED'; exception when others then e1 := sqlerrm; end;
  ph := public.inventory_direct_invoice('save', jsonb_build_object('pharmacy', true, 'supplier_id', sup, 'location_id', '00000000-0000-4000-8000-000000000001',
    'reference', ref, 'invoice_date', today, 'token', tok, 'lines', pl));
  rep := public.inventory_direct_invoice('save', jsonb_build_object('pharmacy', true, 'supplier_id', sup, 'location_id', '00000000-0000-4000-8000-000000000001',
    'reference', ref, 'invoice_date', today, 'token', tok, 'lines', pl));
  execute 'reset role';
  select array_agg(public.inventory_location_balance('00000000-0000-4000-8000-000000000001', x.id) order by x.n) into st1 from unnest(its) with ordinality x(id, n);
  bal1 := clinic_finance.supplier_balance(sup);
  select string_agg(l.account || ':' || (sum_d - sum_c), ' ' order by l.account) into acc_ph from (
    select l.account, sum(l.debit) sum_d, sum(l.credit) sum_c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
     where e.created_at = now() group by l.account) l;
  insert into ph_res(chk, ok, detail) values ('01 refused: discount 100%', e1 like '%نسبة الخصم%', e1);
  insert into ph_res(chk, ok, detail) values ('02 saved: total = Σ packs × sale × (1 − %) (the client package cost 1 ignored); retry = same invoice',
    (ph->>'total')::numeric = exp_total and (ph->>'pharmacy')::boolean and rep->>'id' = ph->>'id' and (rep->>'repeat')::boolean
      and (select count(*) from clinic_finance.pharmacy_invoice_lines where receipt_id = (ph->>'id')::uuid) = 3,
    'total ' || coalesce(ph->>'total', '-') || ' expected ' || exp_total);

  -- items: fixed at the pharmacy price per piece, ceiling = same, history row
  for i in 1 .. 3 loop
    if not exists (select 1 from public.inventory_items where id = its[i] and pricing_kind = 'fixed' and fixed_sale_price = round(sp[i] / upp[i], 2)
                    and current_sale_price = round(sp[i] / upp[i], 2) and max_sale_price = round(sp[i] / upp[i], 2)) then ok_px := false; end if;
    if not exists (select 1 from public.inventory_price_history where item_id = its[i] and new_price = round(sp[i] / upp[i], 2) and changed_at = now()) then ok_hist := false; end if;
  end loop;
  insert into ph_res(chk, ok, detail) values ('03 each item: «سعر ثابت» = pharmacy price per piece, ceiling = the same, a price-history row', ok_px and ok_hist,
    (select string_agg(left(i.id::text, 8) || ' ' || i.current_sale_price || '/' || coalesce(i.max_sale_price::text, '-'), ' · ') from public.inventory_items i where i.id = any (its)));

  -- an ordinary invoice of the same items at the same cost: same stock and posting
  perform set_config('request.jwt.claims', jsonb_build_object('sub', au, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  ord := public.inventory_direct_invoice('save', jsonb_build_object('supplier_id', sup, 'location_id', '00000000-0000-4000-8000-000000000001',
    'reference', ref || '-O', 'invoice_date', today, 'token', gen_random_uuid(), 'lines', ol));
  begin perform public.inventory_set_fixed_price(its[1], round(sp[1] / upp[1], 2) + 0.01); e2 := 'ALLOWED'; exception when others then e2 := sqlerrm; end;
  begin perform public.inventory_set_fixed_price(its[1], round(sp[1] / upp[1], 2) - 0.01); e3 := 'ok'; exception when others then e3 := sqlerrm; end;
  execute 'reset role';
  select array_agg(public.inventory_location_balance('00000000-0000-4000-8000-000000000001', x.id) order by x.n) into st2 from unnest(its) with ordinality x(id, n);
  bal2 := clinic_finance.supplier_balance(sup);
  select string_agg(l.account || ':' || (sum_d - sum_c), ' ' order by l.account) into acc_ord from (
    select l.account, sum(l.debit) sum_d, sum(l.credit) sum_c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
     where e.created_at = now() group by l.account) l;
  insert into ph_res(chk, ok, detail) values ('04 stock and supplier balance: pharmacy invoice = ordinary invoice of the same cost',
    (ord->>'total')::numeric = (ph->>'total')::numeric and bal1 - bal0 = bal2 - bal1
      and (select bool_and(st1[k] - st0[k] = st2[k] - st1[k] and st1[k] - st0[k] = packs[k] * upp[k]) from generate_series(1, 3) k),
    'balance +' || (bal1 - bal0) || ' / +' || (bal2 - bal1));
  insert into ph_res(chk, ok, detail) values ('05 posting: the two invoices post the same accounts and amounts (all entries of this run doubled)',
    acc_ph is not null and acc_ord = (select string_agg(split_part(t, ':', 1) || ':' || (split_part(t, ':', 2)::numeric * 2), ' ' order by split_part(t, ':', 1))
                                        from unnest(string_to_array(acc_ph, ' ')) t), coalesce(acc_ph, '-'));
  insert into ph_res(chk, ok, detail) values ('06 a price above the pharmacy price is refused; below is allowed', e2 like '%سعر الصيدلية%' and e3 = 'ok', e2 || ' | ' || e3);
  insert into ph_res(chk, ok, detail) values ('07 every other item unchanged (price / kind / fixed price), none has a ceiling; older invoices unchanged',
    (select md5(string_agg(i.id::text || ':' || i.current_sale_price || ':' || i.pricing_kind || ':' || coalesce(i.fixed_sale_price::text, '-'), ',' order by i.id))
       from public.inventory_items i where not (i.id = any (its))) = (select vv from ph_ctx where kk = 'others_md5')
    and not exists (select 1 from public.inventory_items where max_sale_price is not null and not (id = any (its)))
      and (select md5(coalesce(string_agg(r.id::text || ':' || r.invoice_total, ',' order by r.id), '')) from clinic_finance.supplier_receipts r
            where r.id not in ((ph->>'id')::uuid, (ord->>'id')::uuid)) = (select vv from ph_ctx where kk = 'receipts_md5'), '');
  -- 08 the rollback block (verbatim) refuses once a pharmacy line exists
  begin
    execute $rbq$do $$
begin
  if to_regprocedure('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)') is null then raise exception 'الملف 20261219360000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.pharmacy_invoice_lines) then raise exception 'فيه فواتير صيدلية متسجّلة — مينفعش الرجوع'; end if;
  drop function public.inventory_direct_invoice(text, jsonb);
  alter function clinic_finance.inventory_direct_invoice_before_pharmacy(text, jsonb) rename to inventory_direct_invoice;
  alter function clinic_finance.inventory_direct_invoice(text, jsonb) set schema public;
  revoke all on function public.inventory_direct_invoice(text, jsonb) from public, anon;
  grant execute on function public.inventory_direct_invoice(text, jsonb) to authenticated;
  drop table clinic_finance.pharmacy_invoice_lines;
  drop trigger zzz_inventory_max_sale_price on public.inventory_items;
  drop function public.inventory_max_sale_price_guard();
  alter table public.inventory_items drop column max_sale_price;
end $$;$rbq$;
    e4 := 'ALLOWED';
  exception when others then e4 := sqlerrm; end;
  insert into ph_res(chk, ok, detail) values ('08 rollback refused once a pharmacy invoice exists', e4 like '%فيه فواتير صيدلية%', e4);
end $run$;

insert into ph_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from ph_res;
select chk, ok, detail from ph_res order by n;
rollback;
