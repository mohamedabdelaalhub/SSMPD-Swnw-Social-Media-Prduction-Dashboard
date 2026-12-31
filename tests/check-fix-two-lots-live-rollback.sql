-- LIVE dry-run of 20261231620000_two_lots_one_invoice: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 8 rows, all ok.
-- one medicine with two expiry dates on one supplier invoice
-- The body and the way back are the files themselves, word for word (tests/check-fix-finance-sql.cjs checks it).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table t_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table t_who(k text primary key, id uuid, u uuid) on commit drop;
create temp table t_v(k text primary key, v text) on commit drop;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into t_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.put(p_k text, p_v text) returns text language sql as $f$ insert into t_v values (p_k, p_v) on conflict (k) do update set v = excluded.v returning v $f$;
create function pg_temp.val(p_k text) returns text language sql stable as $f$ select v from t_v where k = p_k $f$;
create function pg_temp.act(p_k text) returns void language sql as $f$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u::text, true) from t_who where k = p_k $f$;
-- runs one statement as that person: its value, or «no: » and the server's message
create function pg_temp.try(p_k text, p_sql text) returns text language plpgsql as $f$ declare r text; begin perform pg_temp.act(p_k); execute p_sql into r; return coalesce(r, '-'); exception when others then return 'no: ' || sqlerrm; end $f$;
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || x.k, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
create function pg_temp.sup() returns uuid language sql as $f$ select id from public.inventory_suppliers where name = 'مورد تجربة cf' $f$;
create function pg_temp.item(p_name text, p_pack numeric, p_lots boolean default false) returns uuid language plpgsql as $f$ declare v uuid; begin
  insert into public.inventory_items(name, category, base_unit, pack_unit, units_per_pack, track_lots, created_by) select 'cf ' || p_name, 'عام', 'قطعة', 'علبة', p_pack, p_lots, id from t_who where k = 'owner' returning id into v; perform pg_temp.put(p_name, v::text); return v; end $f$;
insert into public.inventory_suppliers(name, created_by) select 'مورد تجربة cf', id from t_who where k = 'owner';
-- a direct supplier invoice of the main store, as the screen sends it: lines [[item, pieces, price of a pack, lot, expiry]]
create function pg_temp.inv(p_ref text, p_lines jsonb, p_more jsonb default '{}') returns text language sql as $f$ select pg_temp.try('owner', format('select public.inventory_direct_invoice(''save'', %L::jsonb)', jsonb_build_object('token', gen_random_uuid(), 'supplier_id', pg_temp.sup(),
  'location_id', '00000000-0000-4000-8000-000000000001', 'reference', p_ref, 'invoice_date', (now() at time zone 'Africa/Cairo')::date, 'document_url', '',
  'lines', (select jsonb_agg(jsonb_build_object('item_id', pg_temp.val(x->>0), 'quantity', x->>1, 'package_cost', x->>2, 'lot_number', coalesce(x->>3, ''), 'expiry_date', x->>4) || case when p_more ? 'pharmacy' then jsonb_build_object('sale_package_price', x->>2, 'discount_percent', 0) else '{}' end) from jsonb_array_elements(p_lines) x)) || p_more)) $f$;
create function pg_temp.owed() returns numeric language sql as $f$ select coalesce(clinic_finance.supplier_balance(pg_temp.sup()), 0) $f$;
create function pg_temp.led(p text default '1131') returns numeric language sql as $f$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no > (select n from t_ent) and l.account = p $f$;
create function pg_temp.stk() returns numeric language sql as $f$ select coalesce(sum(m.quantity_delta * m.unit_cost), 0) from public.inventory_movements m join public.inventory_items i on i.id = m.item_id where i.name like 'cf %' $f$;
create function pg_temp.hand(p_name text) returns numeric language sql as $f$ select coalesce(sum(quantity_delta), 0) from public.inventory_movements where item_id = pg_temp.val(p_name)::uuid $f$;

select pg_temp.item('amp', 10, true), pg_temp.item('plain', 1);
create function pg_temp.d(n int) returns text language sql as $f$ select ((now() at time zone 'Africa/Cairo')::date + n)::text $f$;
create function pg_temp.two(p_ref text, p2 numeric, p_more jsonb default '{}') returns text language sql as $f$ select pg_temp.inv(p_ref, jsonb_build_array(jsonb_build_array('amp', 10, 50, 'A1', pg_temp.d(60)), jsonb_build_array('amp', 20, p2, 'B2', pg_temp.d(600)), jsonb_build_array('plain', 2, 5)), p_more) $f$;
select pg_temp.say(1, 'before: refused', x like 'no: الصنف متكرر في الفاتورة%', x) from pg_temp.two('CF-0', 50) x;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', $q$  if (select count(distinct x->>'item_id') from jsonb_array_elements(p_payload->'lines') x) <> jsonb_array_length(p_payload->'lines') then
    raise exception 'الصنف متكرر في الفاتورة؛ اجمع كميته في سطر واحد';$q$,
     $q$  if (select count(distinct (x->>'item_id', lower(trim(coalesce(x->>'lot_number', ''))), coalesce(x->>'expiry_date', ''), coalesce(x->>'production_date', ''))) from jsonb_array_elements(p_payload->'lines') x) <> jsonb_array_length(p_payload->'lines') then
    raise exception 'الصنف متكرر بنفس التشغيلة في الفاتورة؛ اجمع كميته في سطر واحد';$q$),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', $q$  -- An approved purchase request for exactly this invoice$q$,
     $q$  -- two lots of one item: one request line with the whole quantity, two receipt lines
  if exists (select 1 from jsonb_array_elements(reqlines) x group by x->>'item_id' having count(distinct (x->>'unit_cost')::numeric) > 1) then
    raise exception 'نفس الصنف مكتوب بسعرين في الفاتورة؛ لازم سعر العبوة يبقى واحد في كل سطوره'; end if;
  select jsonb_agg(g.one || jsonb_build_object('quantity', g.q) order by g.first_) into reqlines
    from (select (array_agg(x.v order by x.n))[1] one, sum((x.v->>'quantity')::numeric) q, min(x.n) first_ from jsonb_array_elements(reqlines) with ordinality x(v, n) group by x.v->>'item_id') g;

  -- An approved purchase request for exactly this invoice$q$),
    ('public.inventory_direct_invoice(text,jsonb)', $q$(x->>'pc')::numeric, (x->>'up')::numeric, me);$q$,
     $q$(x->>'pc')::numeric, (x->>'up')::numeric, me)
      on conflict (receipt_id, item_id) do update set packs = clinic_finance.pharmacy_invoice_lines.packs + excluded.packs;   -- a second lot of the same item$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
select pg_temp.put('x', pg_temp.two('CF-1', 50));
select pg_temp.say(2, 'after: recorded, 160 on the supplier', pg_temp.val('x') not like 'no:%' and pg_temp.owed() = 160 and (pg_temp.val('x')::jsonb->>'total')::numeric = 160, left(pg_temp.val('x'), 200));
select pg_temp.say(3, 'each lot in the store with its own date', count(*) = 2 and bool_and(case lot_number when 'A1' then received_quantity = 10 and expiry_date::text = pg_temp.d(60) when 'B2' then received_quantity = 20 and expiry_date::text = pg_temp.d(600) end), string_agg(lot_number || ' ' || expiry_date, ', ')) from public.inventory_lots where item_id = pg_temp.val('amp')::uuid;
select pg_temp.say(4, 'the request behind it is closed: one line of 30', count(*) = 1 and bool_and(l.quantity = 30 and l.received_quantity = 30 and r.status = 'completed'), null) from public.inventory_request_lines l join public.inventory_requests r on r.id = l.request_id where l.item_id = pg_temp.val('amp')::uuid;
select pg_temp.say(5, 'the same lot twice is refused, and so are two prices of one item', a like 'no: الصنف متكرر بنفس التشغيلة%' and b like 'no: نفس الصنف مكتوب بسعرين%', a || ' / ' || b)
  from pg_temp.inv('CF-2', jsonb_build_array(jsonb_build_array('amp', 10, 50, 'A1', pg_temp.d(60)), jsonb_build_array('amp', 10, 50, 'a1 ', pg_temp.d(60)))) a, pg_temp.two('CF-3', 55) b;
select pg_temp.put('y', pg_temp.two('CF-4', 50, '{"pharmacy":true}'));
select pg_temp.say(6, 'a pharmacy invoice too: its line holds the 3 packs', pg_temp.val('y') not like 'no:%' and (select packs from clinic_finance.pharmacy_invoice_lines where item_id = pg_temp.val('amp')::uuid) = 3, left(pg_temp.val('y'), 200));
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.inventory_direct_invoice_before_pharmacy', 'inventory_direct_invoice']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_direct_invoice(text,jsonb)', $q$(x->>'pc')::numeric, (x->>'up')::numeric, me)
      on conflict (receipt_id, item_id) do update set packs = clinic_finance.pharmacy_invoice_lines.packs + excluded.packs;   -- a second lot of the same item$q$,
     $q$(x->>'pc')::numeric, (x->>'up')::numeric, me);$q$),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', $q$  -- two lots of one item: one request line with the whole quantity, two receipt lines
  if exists (select 1 from jsonb_array_elements(reqlines) x group by x->>'item_id' having count(distinct (x->>'unit_cost')::numeric) > 1) then
    raise exception 'نفس الصنف مكتوب بسعرين في الفاتورة؛ لازم سعر العبوة يبقى واحد في كل سطوره'; end if;
  select jsonb_agg(g.one || jsonb_build_object('quantity', g.q) order by g.first_) into reqlines
    from (select (array_agg(x.v order by x.n))[1] one, sum((x.v->>'quantity')::numeric) q, min(x.n) first_ from jsonb_array_elements(reqlines) with ordinality x(v, n) group by x.v->>'item_id') g;

  -- An approved purchase request for exactly this invoice$q$,
     $q$  -- An approved purchase request for exactly this invoice$q$),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', $q$  if (select count(distinct (x->>'item_id', lower(trim(coalesce(x->>'lot_number', ''))), coalesce(x->>'expiry_date', ''), coalesce(x->>'production_date', ''))) from jsonb_array_elements(p_payload->'lines') x) <> jsonb_array_length(p_payload->'lines') then
    raise exception 'الصنف متكرر بنفس التشغيلة في الفاتورة؛ اجمع كميته في سطر واحد';$q$,
     $q$  if (select count(distinct x->>'item_id') from jsonb_array_elements(p_payload->'lines') x) <> jsonb_array_length(p_payload->'lines') then
    raise exception 'الصنف متكرر في الفاتورة؛ اجمع كميته في سطر واحد';$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select n, chk, ok, detail from t_out order by n;
rollback;
