-- LIVE dry-run of 20270104217000_stock_out_once: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 10 rows, all ok.
-- a second press moves nothing
-- The body and the way back are the files themselves, word for word.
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
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices', 'clinic_people', 'clinic_inventory') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || case x.k when 'owner' then 'مالك' when 'gm' then 'مدير عام' when 'fm' then 'مدير مالي' when 'acc' then 'محاسب' when 'desk' then 'استقبال أول' else 'استقبال ثان' end, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
create temp table t_keep_s on commit drop as select id, md5(s::text) m from clinic_finance.shifts s where status = 'open';
create temp table t_keep_l on commit drop as select count(*) n, coalesce(sum(l.debit), 0) d, coalesce(sum(l.credit), 0) c, coalesce(max(e.event_no), 0) e from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id;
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

select pg_temp.item('a', 10); select pg_temp.put('x', pg_temp.inv('CF-1', '[["a", 100, 25]]'));
create function pg_temp.req() returns text language plpgsql as $f$ declare r text; begin r := pg_temp.try('owner', format('select public.inventory_create_request(''issue'', ''للعيادة'', '''', %L::jsonb)', jsonb_build_array(jsonb_build_object('item_id', pg_temp.val('a'), 'quantity', 10)))); perform pg_temp.try('gm', format('select public.inventory_review_request(%L, true, '''')', r)); return r; end $f$;
select pg_temp.put('q', pg_temp.req());

-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('public.inventory_stock_out_once(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create function public.inventory_stock_out_once(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); op clinic_finance.journal_operations%rowtype; v jsonb;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' or p_action is null or p_action not in ('consume', 'fulfill') then raise exception 'طلب غير صالح'; end if;
  perform pg_advisory_xact_lock(hashtextextended(me::text || p_token::text, 0));
  select * into op from clinic_finance.journal_operations where actor = me and token = p_token;
  if found then
    if op.action <> 'stock_out_' || p_action or op.payload <> p_payload then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
    return op.result || jsonb_build_object('repeat', true);
  end if;
  if p_action = 'consume' then   -- every check stays where it was: inside the two functions
    v := jsonb_build_object('id', public.inventory_consume_at((p_payload->>'location')::uuid, (p_payload->>'item')::uuid, (p_payload->>'quantity')::numeric, p_payload->>'kind',
           coalesce(p_payload->>'note', ''), '', '', nullif(p_payload->>'lot', '')::uuid));
  else
    perform public.inventory_fulfill_issue((p_payload->>'id')::uuid, p_payload->'lines', coalesce(p_payload->>'note', ''));
    v := jsonb_build_object('id', p_payload->>'id');
  end if;
  insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'stock_out_' || p_action, p_payload, v, now());
  return v;
end $$;
revoke all on function public.inventory_stock_out_once(text, jsonb, uuid) from public, anon;
grant execute on function public.inventory_stock_out_once(text, jsonb, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.once(p_who text, p_a text, p jsonb, p_key text) returns text language sql as $f$ select pg_temp.try(p_who, format('select public.inventory_stock_out_once(%L, %L::jsonb, %L)', p_a, p, p_key)) $f$;
select pg_temp.put('k1', gen_random_uuid()::text), pg_temp.put('k2', gen_random_uuid()::text);
create function pg_temp.w() returns jsonb language sql as $f$ select jsonb_build_object('location', '00000000-0000-4000-8000-000000000001', 'item', pg_temp.val('a'), 'quantity', 4, 'kind', 'waste', 'lot', null, 'note', 'اتكسر') $f$;
select pg_temp.put('a1', pg_temp.once('owner', 'consume', pg_temp.w(), pg_temp.val('k1'))); select pg_temp.put('a2', pg_temp.once('owner', 'consume', pg_temp.w(), pg_temp.val('k1')));
select pg_temp.say(1, 'the same waste pressed twice: 96 left, 10 in the books once, the same answer', pg_temp.hand('a') = 96 and pg_temp.led('5217') = 10 and pg_temp.val('a1')::jsonb->>'id' = pg_temp.val('a2')::jsonb->>'id' and (pg_temp.val('a2')::jsonb->>'repeat')::boolean, pg_temp.val('a2'));
select pg_temp.say(2, 'the same key with another quantity is refused', x like 'no: مفتاح مكرر%', x) from pg_temp.once('owner', 'consume', pg_temp.w() || '{"quantity":5}', pg_temp.val('k1')) x;
select pg_temp.put('b1', pg_temp.once('owner', 'consume', pg_temp.w(), gen_random_uuid()::text)); select pg_temp.say(3, 'a new window is a new movement', pg_temp.hand('a') = 92, pg_temp.hand('a')::text);
select pg_temp.put('f1', pg_temp.once('owner', 'fulfill', jsonb_build_object('id', pg_temp.val('q'), 'note', '', 'lines', jsonb_build_array(jsonb_build_object('item_id', pg_temp.val('a'), 'quantity', 3))), pg_temp.val('k2')));
select pg_temp.put('f2', pg_temp.once('owner', 'fulfill', jsonb_build_object('id', pg_temp.val('q'), 'note', '', 'lines', jsonb_build_array(jsonb_build_object('item_id', pg_temp.val('a'), 'quantity', 3))), pg_temp.val('k2')));
select pg_temp.say(4, 'part of a request pressed twice: 3 once', pg_temp.hand('a') = 89 and pg_temp.val('f1') not like 'no:%' and (select fulfilled_quantity from public.inventory_request_lines where request_id = pg_temp.val('q')::uuid) = 3, pg_temp.val('f2'));
select pg_temp.say(5, 'the checks of the two functions still hold: reception is refused, waste needs a reason', a like 'no:%' and b like 'no:%', a || ' / ' || b) from pg_temp.once('desk', 'consume', pg_temp.w(), gen_random_uuid()::text) a, pg_temp.once('owner', 'consume', pg_temp.w() || '{"note":""}', gen_random_uuid()::text) b;
select pg_temp.say(6, 'nobody without a sign-in can call it', has_function_privilege('authenticated', 'public.inventory_stock_out_once(text,jsonb,uuid)', 'execute') and not has_function_privilege('anon', 'public.inventory_stock_out_once(text,jsonb,uuid)', 'execute'), null);
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['inventory_stock_out_once']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.inventory_stock_out_once(text, jsonb, uuid);
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
