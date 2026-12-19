-- Live dry-run of 20261219330000_asset_gift («هدية من شركة (بدون مقابل)») — ONE transaction ending in ROLLBACK: nothing is kept.
-- No fixture rows: real plain-role accounts act through the RPC (a real ACCOUNTANT files, a real FINANCIAL MANAGER approves), an existing
-- active supplier is the donor, amounts are 1.00. Checks: the four existing fundings are byte-identical apart from the added gift
-- branches; gift refusals; maker ≠ checker; approval posts Dr 1211 / Cr the gift account only — no cash / bank / supplier / store
-- movement — and registers the asset with its monthly depreciation; bank and supplier assets still post 1112 / 2111 (+ supplier balance);
-- the rollback refuses once a gift exists. Output: one table + «999 all checks». No names printed; ids cut to 8 characters.
begin;
set local statement_timeout = '60s';
create temp table gf_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table gf_ctx(k text primary key, v text) on commit drop;
do $pre$
declare acc uuid; accu uuid := gen_random_uuid(); fm uuid; fmu uuid := gen_random_uuid(); x record; d text := '';
begin
  -- actors: two THROWAWAY accounts (rolled back), exactly as the passing tests/asset-or-expense-live-rollback.sql does — a maker
  -- (super_admin) and a different checker (general_manager); real accounts' module grants vary on live.
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (accu, 'authenticated', 'authenticated', 'gf-mk-dryrun-' || left(accu::text, 8) || '@invalid.test', now(), now()),
    (fmu, 'authenticated', 'authenticated', 'gf-ck-dryrun-' || left(fmu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (accu, 'gf-mk-dryrun-' || left(accu::text, 8) || '@invalid.test', 'تجربة محاسب هدايا (rollback)', 'super_admin', true),
    (fmu, 'gf-ck-dryrun-' || left(fmu::text, 8) || '@invalid.test', 'تجربة معتمد هدايا (rollback)', 'general_manager', true);
  select id into acc from public.admins where user_id = accu;
  select id into fm from public.admins where user_id = fmu;
  -- diagnostic only (never fails the run): what allowed() answers for the first real plain FM, as postgres and as authenticated
  for x in select ad.id, ad.user_id from public.admins ad
            where ad.active and ad.role = 'financial_manager' and ad.user_id is not null
              and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = ad.id
                               and xr_e.role in ('super_admin','general_manager','head_nursing','accountant','owner'))
            order by ad.created_at limit 1 loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', x.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', x.user_id::text, true);
    d := 'real fm ' || left(x.id::text, 8) || ' (with its JWT, evaluated as ' || current_user || '): review=' || clinic_finance.allowed('review')
         || ' my_admin_id=' || coalesce(left(public.my_admin_id()::text, 8), '-');
  end loop;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  insert into gf_res(chk, ok, detail) values ('00d diagnostic (info only)', true, coalesce(nullif(d, ''), 'no plain FM'));
  insert into gf_ctx values ('acc', acc), ('accu', accu), ('fm', fm), ('fmu', fmu),
    ('sup', (select id::text from public.inventory_suppliers where active order by name limit 1)),
    ('type', (select id::text from clinic_finance.asset_types where active and life_years = 6 order by sort limit 1)),
    ('rpc_md5', md5(pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure))),
    ('row_md5', md5(pg_get_functiondef('clinic_finance.asset_choice_row(clinic_finance.asset_classifications)'::regprocedure)));
  insert into gf_res(chk, ok, detail) values ('00 actors (throwaway maker + different throwaway checker, rolled back), an active supplier, a 6-year asset type',
    acc is not null and fm is not null and (select v from gf_ctx where k = 'sup') is not null and (select v from gf_ctx where k = 'type') is not null,
    'acc ' || coalesce(left(acc::text, 8), '-') || ' · fm ' || coalesce(left(fm::text, 8), '-'));
end $pre$;

-- >>> body >>>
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

do $run$
declare accu uuid := (select v::uuid from gf_ctx where k = 'accu'); fmu uuid := (select v::uuid from gf_ctx where k = 'fmu');
  sup uuid := (select v::uuid from gf_ctx where k = 'sup'); ty uuid := (select v::uuid from gf_ctx where k = 'type');
  gk text := clinic_finance.gift_asset_account(); today date := (now() at time zone 'Africa/Cairo')::date;
  cfg text; old_rpc text; old_row text; new_rpc text; new_row text; rev text; i int; pa text[] := array[
    $a1$if c.funding is null or c.funding not in ('store', 'supplier', 'cash', 'bank') then raise exception 'اختار اتدفع منين'; end if;$a1$,
    $a2$        if c.shift_id is null then raise exception 'اختار الوردية النقدية'; end if;
      end if;$a2$,
    $a3$cre := case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' else '1112' end;$a3$];
  pb text[] := array[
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
  ra1 text := $c1$'credit', case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' else '1112' end,$c1$;
  rb1 text := $d1$'credit', case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' when 'gift' then clinic_finance.gift_asset_account() else '1112' end,
    'credit_name', (select name from clinic_finance.accounts where code = case c.funding when 'store' then '1131' when 'supplier' then '2111' when 'cash' then '1111' when 'gift' then clinic_finance.gift_asset_account() else '1112' end),
    'donor', case when c.funding = 'gift' then coalesce((select name from public.inventory_suppliers where id = c.supplier_id), c.donor_name) end, 'gift_ref', c.gift_ref,$d1$;
  e1 text; e2 text; e3 text; e4 text; dm text; dc text; okm boolean; okc boolean;
  acc uuid := (select v::uuid from gf_ctx where k = 'acc'); fm uuid := (select v::uuid from gf_ctx where k = 'fm');
  g1 jsonb; g2 jsonb; b1 jsonb; s1 jsonb; bal0 numeric; ev0 int; mv0 int; ok boolean; br record; lines text;
begin
  -- 01 the four existing fundings: the new bodies minus the gift branches == the saved old bodies
  select def into old_rpc from clinic_finance.asset_choice_saved_defs where sig = 'gift:public.clinic_finance_asset_choice(text,jsonb)';
  select def into old_row from clinic_finance.asset_choice_saved_defs where sig = 'gift:clinic_finance.asset_choice_row';
  new_rpc := pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure);
  new_row := pg_get_functiondef('clinic_finance.asset_choice_row(clinic_finance.asset_classifications)'::regprocedure);
  insert into gf_res(chk, ok, detail) values ('01 saved old bodies = the live ones before the patch',
    md5(old_rpc) = (select v from gf_ctx where k = 'rpc_md5') and md5(old_row) = (select v from gf_ctx where k = 'row_md5'), md5(old_rpc));
  -- the migration's anchored replacements, reverted: what is left must be the old body byte for byte
  rev := new_rpc;
  for i in 1 .. array_length(pa, 1) loop rev := replace(rev, pb[i], pa[i]); end loop;
  insert into gf_res(chk, ok, detail) values ('02 store / supplier / cash / bank code unchanged (new body minus the gift branches = old body)',
    rev = old_rpc and replace(new_row, rb1, ra1) = old_row, 'rpc ' || length(old_rpc) || ' → ' || length(new_rpc) || ' · row ' || length(old_row) || ' → ' || length(new_row));

  perform set_config('request.jwt.claims', jsonb_build_object('sub', accu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', accu::text, true);
  -- diagnostics as postgres with the maker's JWT (authenticated has no USAGE on schema clinic_finance on live: it acts only through public.*)
  dm := left(coalesce(public.my_admin_id()::text, '-'), 8) || ' · create=' || clinic_finance.allowed('create'); okm := public.my_admin_id() is not distinct from acc;
  execute 'set local role authenticated';
  begin perform public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'expense', 'funding', 'gift', 'supplier_id', sup, 'cost', 1, 'name', 'تجربة هدية',
    'expense_account', '05', 'token', gen_random_uuid())); e1 := 'ALLOWED'; exception when others then e1 := sqlerrm; end;
  begin perform public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'gift', 'cost', 1, 'name', 'تجربة هدية',
    'asset_type_id', ty, 'start_date', today, 'token', gen_random_uuid())); e2 := 'ALLOWED'; exception when others then e2 := sqlerrm; end;
  begin perform public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'gift', 'supplier_id', sup, 'cost', 0, 'name', 'تجربة هدية',
    'asset_type_id', ty, 'start_date', today, 'token', gen_random_uuid())); e3 := 'ALLOWED'; exception when others then e3 := sqlerrm; end;
  g1 := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'gift', 'supplier_id', sup, 'gift_ref', 'DRY-GIFT-1',
    'cost', 1, 'name', 'تجربة جهاز مهدى (rollback)', 'asset_type_id', ty, 'start_date', today, 'token', gen_random_uuid()));
  g2 := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'gift', 'donor_name', 'شركة تجربة (rollback)',
    'cost', 1, 'name', 'تجربة جهاز مهدى 2 (rollback)', 'asset_type_id', ty, 'start_date', today, 'token', gen_random_uuid()));
  b1 := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'bank', 'cost', 1, 'name', 'تجربة بنك (rollback)',
    'asset_type_id', ty, 'start_date', today, 'token', gen_random_uuid()));
  s1 := public.clinic_finance_asset_choice('request', jsonb_build_object('choice', 'asset', 'funding', 'supplier', 'supplier_id', sup, 'supplier_ref', 'DRY-SUP-1', 'cost', 1,
    'name', 'تجربة آجل (rollback)', 'asset_type_id', ty, 'start_date', today, 'token', gen_random_uuid()));
  begin perform public.clinic_finance_asset_choice('review', jsonb_build_object('id', g1->>'id', 'approve', true, 'note', 'اعتماد نفسي')); e4 := 'ALLOWED'; exception when others then e4 := sqlerrm; end;
  execute 'reset role';
  if to_regclass('clinic_finance.account_config') is not null then
    execute format('select coalesce(parent_code, ''-'') || '' · system '' || is_system from clinic_finance.account_config where code = %L', gk) into cfg;
  end if;
  insert into gf_res(chk, ok, detail) values ('02b the gift account: equity «أصول مهداة», a system account under 0301 «رأس المال»',
    coalesce((select kind = 'equity' and name = 'أصول مهداة' from clinic_finance.accounts where code = gk), false)
      and (to_regclass('clinic_finance.account_config') is null or cfg = '0301 · system true'), gk || ' · ' || coalesce(cfg, '-'));
  insert into gf_res(chk, ok, detail) values ('02c acting as the maker (throwaway account)', okm, dm);
  insert into gf_res(chk, ok, detail) values ('03 refused: gift as expense, gift without a donor, gift value 0',
    e1 like '%أصل ثابت بس%' and e2 like '%الشركة المُهدية%' and e3 like '%اكتب التمن%', e1 || ' | ' || e2 || ' | ' || e3);
  insert into gf_res(chk, ok, detail) values ('04 gift requests saved: donor = supplier / typed name, letter ref, Cr shown as the gift account',
    g1->>'credit' = gk and g1->>'credit_name' = 'أصول مهداة' and g1->>'donor' is not null and g1->>'gift_ref' = 'DRY-GIFT-1'
      and g2->>'donor' = 'شركة تجربة (rollback)' and g1->>'status' = 'pending' and (g1->>'months')::int = 72,
    'credit ' || coalesce(g1->>'credit', '-') || ' · months ' || coalesce(g1->>'months', '-'));
  insert into gf_res(chk, ok, detail) values ('05 the maker cannot approve', e4 <> 'ALLOWED', e4);

  bal0 := clinic_finance.supplier_balance(sup);
  select count(*) into ev0 from clinic_finance.supplier_events;
  select count(*) into mv0 from public.inventory_movements;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fmu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fmu::text, true);
  -- diagnostics as postgres with the checker's JWT
  dc := left(coalesce(public.my_admin_id()::text, '-'), 8) || ' · review=' || clinic_finance.allowed('review'); okc := public.my_admin_id() is not distinct from fm;
  execute 'set local role authenticated';
  begin
    g1 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', g1->>'id', 'approve', true, 'note', 'معتمد تجربة'));
    g2 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', g2->>'id', 'approve', true, 'note', 'معتمد تجربة'));
    e4 := 'ok';
  exception when others then e4 := sqlerrm; end;
  execute 'reset role';
  insert into gf_res(chk, ok, detail) values ('05b acting as the checker (different throwaway account)', okc, dc);
  insert into gf_res(chk, ok, detail) values ('05c the checker approves without error', e4 = 'ok', e4);
  select string_agg(l.account || ':' || l.debit::numeric(14,2) || '/' || l.credit::numeric(14,2), ' ' order by l.debit desc, l.account) into lines
    from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'asset_classification' and e.source_id in ((g1->>'id')::uuid, (g2->>'id')::uuid);
  insert into gf_res(chk, ok, detail) values ('06 approved by a different person: Dr 1211 / Cr the gift account, nothing else',
    g1->>'status' = 'approved' and g2->>'status' = 'approved'
      and lines = '1211:1.00/0.00 1211:1.00/0.00 ' || gk || ':0.00/1.00 ' || gk || ':0.00/1.00', lines);
  insert into gf_res(chk, ok, detail) values ('07 no cash / bank / supplier / store movement',
    clinic_finance.supplier_balance(sup) = bal0 and (select count(*) from clinic_finance.supplier_events) = ev0 and (select count(*) from public.inventory_movements) = mv0
      and not exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
                       where e.source = 'asset_classification' and e.source_id in ((g1->>'id')::uuid, (g2->>'id')::uuid) and (l.account in ('1111', '1112', '2111', '1131') or e.shift_id is not null)),
    'supplier balance ' || bal0 || ' → ' || clinic_finance.supplier_balance(sup));
  select kind, status, amount, payload into br from clinic_finance.business_requests where id = (select asset_request_id from clinic_finance.asset_classifications where id = (g1->>'id')::uuid);
  insert into gf_res(chk, ok, detail) values ('08 the asset is in the register with its monthly depreciation (method gift)',
    br.kind = 'asset' and br.status = 'approved' and br.amount = 1 and br.payload->>'method' = 'gift' and (br.payload->>'months')::int = 72
      and round((br.amount - (br.payload->>'residual')::numeric) / (br.payload->>'months')::int, 4) = round(1 / 72.0, 4),
    coalesce(br.kind, '-') || ' · ' || coalesce(br.payload->>'months', '-') || ' months');

  -- 09 bank and supplier still post as before
  execute 'set local role authenticated';
  begin
    b1 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', b1->>'id', 'approve', true, 'note', 'معتمد تجربة'));
    s1 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', s1->>'id', 'approve', true, 'note', 'معتمد تجربة'));
    e4 := 'ok';
  exception when others then e4 := sqlerrm; end;
  execute 'reset role';
  insert into gf_res(chk, ok, detail) values ('08b bank / supplier approvals without error', e4 = 'ok', e4);
  insert into gf_res(chk, ok, detail) values ('09 bank asset → 1211 / 1112; supplier asset → 1211 / 2111 + supplier balance +1.00',
    (select string_agg(l.account || ':' || l.debit::numeric(14,2) || '/' || l.credit::numeric(14,2), ' ' order by l.debit desc) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
      where e.source = 'asset_classification' and e.source_id = (b1->>'id')::uuid) = '1211:1.00/0.00 1112:0.00/1.00'
    and (select string_agg(l.account || ':' || l.debit::numeric(14,2) || '/' || l.credit::numeric(14,2), ' ' order by l.debit desc) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
      where e.source = 'asset_classification' and e.source_id = (s1->>'id')::uuid) = '1211:1.00/0.00 2111:0.00/1.00'
    and clinic_finance.supplier_balance(sup) = bal0 + 1 and b1->>'credit' = '1112' and s1->>'credit' = '2111', '');
  -- 10 the rollback's guard block (verbatim) refuses while a gift exists
  begin
    execute $rbq$do $$
declare d text; k text; cn text; cd text;
begin
  if to_regprocedure('clinic_finance.gift_asset_account()') is null then raise exception 'الملف 20261219330000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.asset_classifications where funding = 'gift') then raise exception 'فيه هدايا متسجّلة — مينفعش الرجوع'; end if;
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'gift:public.clinic_finance_asset_choice(text,jsonb)'; execute d;
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'gift:clinic_finance.asset_choice_row'; execute d;
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'gift:constraint';
  cn := split_part(d, E'\n', 1); cd := substr(d, length(cn) + 2);
  alter table clinic_finance.asset_classifications drop constraint asset_classifications_gift_rules, drop constraint asset_classifications_funding_gift;
  execute format('alter table clinic_finance.asset_classifications add constraint %I %s', cn, cd);
  alter table clinic_finance.asset_classifications drop column donor_name, drop column gift_ref;
  k := clinic_finance.gift_asset_account();
  if not exists (select 1 from clinic_finance.lines where account = k) then
    if to_regclass('clinic_finance.account_config') is not null then delete from clinic_finance.account_config where code = k; end if;
    delete from clinic_finance.accounts where code = k;
  end if;
  delete from clinic_finance.asset_choice_saved_defs where sig like 'gift:%';
end $$;$rbq$;
    e1 := 'ALLOWED';
  exception when others then e1 := sqlerrm; end;
  insert into gf_res(chk, ok, detail) values ('10 rollback refused once a gift exists', e1 like '%فيه هدايا متسجّلة%', e1);
end $run$;

insert into gf_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from gf_res;
select chk, ok, detail from gf_res order by n;
rollback;
