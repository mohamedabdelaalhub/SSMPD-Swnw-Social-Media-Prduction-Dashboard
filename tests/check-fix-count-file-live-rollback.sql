-- LIVE dry-run of 20270104216000_count_file_own_cost: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 12 rows, all ok.
-- a count from a file goes out at the stores own cost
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

create function pg_temp.imp(p_name text, p_q numeric, p_cost numeric, p_mode text default 'count') returns text language plpgsql as $f$ declare b text; begin
  b := pg_temp.try('owner', format('select public.inventory_stage_import(%L, %L, now(), ''cf ملف'', %L::jsonb)', '00000000-0000-4000-8000-000000000001', p_mode, jsonb_build_array(jsonb_build_object('item_id', pg_temp.val(p_name), 'name', 'cf ' || p_name, 'quantity', p_q, 'unit', 'قطعة', 'factor', 1, 'unit_cost', p_cost))));
  if b like 'no:%' then return b; end if;
  return pg_temp.try('gm', format('select public.inventory_approve_import(%L, true)', b)); end $f$;

select pg_temp.item('a', 1), pg_temp.item('b', 1), pg_temp.item('c', 1), pg_temp.item('new', 1);
select pg_temp.put('x', pg_temp.inv('CF-1', '[["a", 20, 3], ["b", 100, 2.5], ["c", 10, 4]]'));
do $b$ begin begin perform pg_temp.put('i', pg_temp.imp('a', 0, null)); raise exception '% pieces, books %', trim_scale(pg_temp.hand('a')), trim_scale(pg_temp.led()); exception when others then perform pg_temp.say(1, 'before: 20 pieces of 3 leave and the books keep their 60', sqlerrm = '0 pieces, books 350', sqlerrm); end; end $b$;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: a cost written in the file of a count is used
create function clinic_finance.count_file_own_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.count_file_own_cost_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', array['6bad6dcc85328da98f2fad23bfc5237d'], array['e17d1c19b94318274906453b8f752341'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', $q$   delta:=qty-expected;
$q$,
     $q$   delta:=qty-expected;
   if clinic_finance.count_file_own_cost_on() or (delta<0 and coalesce(cost,0)=0) then
    cost:=coalesce(nullif(public.inventory_location_cost(b.location_id,iid,lid,false),0),(select nullif(l.unit_cost,0) from public.inventory_lots l where l.id=lid),
    (select nullif(sum(m.quantity_delta*m.unit_cost)/nullif(sum(m.quantity_delta),0),0) from public.inventory_movements m where m.item_id=iid and m.quantity_delta>0),case when delta>0 then cost end);
   end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.put('i', pg_temp.imp('a', 0, null));
select pg_temp.say(2, 'after: 0 counted with no cost posts the shortage of 60', pg_temp.val('i') not like 'no:%' and pg_temp.hand('a') = 0 and pg_temp.led() = 290 and pg_temp.led('5226') = 60, pg_temp.val('i') || ' ' || pg_temp.led());
do $b$ begin begin perform pg_temp.put('i', pg_temp.imp('b', 90, 3)); raise exception '%', trim_scale(pg_temp.led('5226')); exception when others then perform pg_temp.say(8, 'the setting is off: a cost written in the file (3) is used for the ten missing, as today', sqlerrm = '90', sqlerrm); end; end $b$;
create or replace function clinic_finance.count_file_own_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select true $$;
select pg_temp.put('i', pg_temp.imp('b', 90, 99));
select pg_temp.say(3, 'the setting on: a wrong cost in the file (99) is not used: ten missing are 25', pg_temp.val('i') not like 'no:%' and pg_temp.led() = 265 and pg_temp.led('5226') = 85, pg_temp.led()::text);
select pg_temp.put('i', pg_temp.imp('c', 12, 99));
select pg_temp.say(4, 'two more than the store says come in at its own 4', pg_temp.val('i') not like 'no:%' and pg_temp.led() = 273 and pg_temp.hand('c') = 12, pg_temp.led()::text);
select pg_temp.put('i', pg_temp.imp('new', 5, 7));
select pg_temp.say(5, 'an item with no cost of its own takes the cost of the file', pg_temp.val('i') not like 'no:%' and pg_temp.led() = 308 and pg_temp.hand('new') = 5, pg_temp.val('i') || ' ' || pg_temp.led());
select pg_temp.say(6, 'the store and the books agree', round(pg_temp.stk(), 2) = pg_temp.led(), trim_scale(pg_temp.stk())::text);
select pg_temp.say(7, 'a surplus with an empty cost is still asked for', x like 'no: استكمل تكلفة%', x) from pg_temp.imp('c', 13, null) x;
create or replace function clinic_finance.count_file_own_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.count_file_own_cost_on', 'inventory_approve_import']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', array['e17d1c19b94318274906453b8f752341'], array['6bad6dcc85328da98f2fad23bfc5237d'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', $q$   delta:=qty-expected;
   if clinic_finance.count_file_own_cost_on() or (delta<0 and coalesce(cost,0)=0) then
    cost:=coalesce(nullif(public.inventory_location_cost(b.location_id,iid,lid,false),0),(select nullif(l.unit_cost,0) from public.inventory_lots l where l.id=lid),
    (select nullif(sum(m.quantity_delta*m.unit_cost)/nullif(sum(m.quantity_delta),0),0) from public.inventory_movements m where m.item_id=iid and m.quantity_delta>0),case when delta>0 then cost end);
   end if;
$q$,
     $q$   delta:=qty-expected;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.count_file_own_cost_on();
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
