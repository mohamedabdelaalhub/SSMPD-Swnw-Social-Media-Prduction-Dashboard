-- LIVE dry-run of 20270104222000_piece_cost_exact: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 14 rows, all ok.
-- the invoice, the supplier, the stock and the books say one number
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

select pg_temp.item('ml', 1000), pg_temp.item('three', 3), pg_temp.item('gauze', 100), pg_temp.item('back', 1000);
create temp table t_old on commit drop as select count(*) n, sum(quantity_delta * unit_cost) v, md5(string_agg(id || trim_scale(unit_cost)::text, ',' order by id)) h from public.inventory_movements where created_at < now();
create temp table t_oldl on commit drop as select md5(string_agg(id || trim_scale(unit_cost)::text, ',' order by id)) h from public.inventory_lots where received_at < now();
do $b$ begin begin perform pg_temp.put('x', pg_temp.inv('CF-0', '[["ml", 5000, 14]]')); raise exception '% %', pg_temp.val('x')::jsonb->>'total', trim_scale(pg_temp.owed()); exception when others then perform pg_temp.say(1, 'before: an invoice of 70 (5 packs of 1000 at 14) is 50 on the supplier', sqlerrm like '70% 50', sqlerrm); end; end $b$;
create temp table t_node on commit drop as select relname, pg_relation_filenode(oid) f, reltuples from pg_class where oid in ('public.inventory_movements'::regclass, 'public.inventory_lots'::regclass);
create function pg_temp.prices() returns text language sql as $f$ select count(*) || ' items ' || coalesce(md5(string_agg(concat_ws(':', i.id, i.current_sale_price, clinic_finance.inventory_highest_purchase(i.id), clinic_finance.inventory_store_cost(i.id)), ',' order by i.id)), '') from public.inventory_items i where i.name not like 'cf %' $f$;
select pg_temp.put('prices', pg_temp.prices());
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if (select count(*) from information_schema.columns where table_schema = 'public' and table_name in ('inventory_movements', 'inventory_lots') and column_name = 'unit_cost' and numeric_scale = 2) <> 2
    then raise exception 'دقة تكلفة القطعة مش زي المتوقع، أو تم تطبيق هذا الملف من قبل — لم يُطبَّق أي شيء'; end if;
end $$;
-- false = as today: a sale price is worked out from the cost of a piece cut to 2 decimals
create function clinic_finance.price_follows_exact_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.price_follows_exact_cost_on() from public, anon, authenticated;
create function clinic_finance.price_cost(p_cost numeric) returns numeric language sql stable set search_path = pg_catalog as $$
  select case when clinic_finance.price_follows_exact_cost_on() then p_cost else round(p_cost, 2) end $$;
revoke all on function clinic_finance.price_cost(numeric) from public, anon, authenticated;
create function clinic_finance.piece_cost_scale() returns trigger language plpgsql set search_path = pg_catalog as $$ begin new.unit_cost := round(new.unit_cost, 6); return new; end $$;
revoke all on function clinic_finance.piece_cost_scale() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', array['294ee2375b97ad70d19be1f54aab8148'], array['d6a8e0411df462f125888b8fdca70ad7']),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', array['2661fea092b3a191e0099e5b4f2745b9'], array['7cd4ec44c04ca7fc08b00677dba8eccc']),
    ('clinic_finance.inventory_highest_purchase(uuid)', array['f1a54d81a9361529182487b926399795'], array['392bc86df362b4619544c968b31a4520']),
    ('clinic_finance.inventory_store_cost(uuid)', array['a7490df8a03698fb01eeb7cdd032fd60'], array['c198d1f7a7e438cdba11dd4e2250cf29']),
    ('clinic_finance.inventory_price_new_lot()', array['aeb674225f5f63d13f9e3f81473e0502'], array['7a713ac987f53768ba8bb197c9d91767'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);$q$,
     $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),6);$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$-a.qty,round(a.unit_cost,2),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,2))*a.qty,2)$q$,
     $q$-a.qty,round(a.unit_cost,6),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,6))*a.qty,2)$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$cost:=cost+round(round(a.unit_cost,2)*a.qty,2);$q$,
     $q$cost:=cost+round(round(a.unit_cost,6)*a.qty,2);$q$),
    ('clinic_finance.inventory_highest_purchase(uuid)', $q$select max(unit_cost) from$q$,
     $q$select clinic_finance.price_cost(max(unit_cost)) from$q$),
    ('clinic_finance.inventory_store_cost(uuid)', $q$(select max(l.unit_cost) from$q$,
     $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$),
    ('clinic_finance.inventory_price_new_lot()', $q$select l.unit_cost into c from$q$,
     $q$select clinic_finance.price_cost(l.unit_cost) into c from$q$),
    ('clinic_finance.inventory_price_new_lot()', $q$(select max(l.unit_cost) from$q$,
     $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
alter table public.inventory_movements alter column unit_cost type numeric;
alter table public.inventory_lots alter column unit_cost type numeric;
create trigger a0_piece_cost before insert or update of unit_cost on public.inventory_movements for each row execute function clinic_finance.piece_cost_scale();
create trigger a0_piece_cost before insert or update of unit_cost on public.inventory_lots for each row execute function clinic_finance.piece_cost_scale();
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(7, 'the tables were not rewritten', bool_and(pg_relation_filenode(c.oid) = n.f), string_agg(n.relname || ' ' || n.reltuples::bigint, ', ')) from t_node n join pg_class c on c.relname = n.relname and c.relnamespace = 'public'::regnamespace;
select pg_temp.say(8, 'no sale price and no cost a price is worked out from has moved', pg_temp.prices() = pg_temp.val('prices'), pg_temp.prices());
select pg_temp.say(2, 'no old movement or lot changed', (select h from t_old) is not distinct from (select md5(string_agg(id || trim_scale(unit_cost)::text, ',' order by id)) from public.inventory_movements where created_at < now())
  and (select h from t_oldl) is not distinct from (select md5(string_agg(id || trim_scale(unit_cost)::text, ',' order by id)) from public.inventory_lots where received_at < now()), (select n from t_old) || ' movements');
select pg_temp.put('x', pg_temp.inv('CF-1', '[["ml", 5000, 14], ["three", 3, 10], ["gauze", 100, 12.5], ["back", 1000, 4]]'));
select pg_temp.say(3, 'an invoice of 96.50 is 96.50 on the supplier, in the store and in the books', (pg_temp.val('x')::jsonb->>'total')::numeric = 96.5 and pg_temp.owed() = 96.5 and pg_temp.led() = 96.5 and round(pg_temp.stk(), 2) = 96.5, concat_ws(' / ', pg_temp.owed(), pg_temp.led(), trim_scale(pg_temp.stk())));
select pg_temp.put('u', pg_temp.try('owner', format('select public.inventory_consume_at(%L, %L, 2500, ''issue'', ''استهلاك'')', '00000000-0000-4000-8000-000000000001', pg_temp.val('ml'))));
select pg_temp.say(4, 'half of the 5000 ml is used: 35 leaves the store and the books', pg_temp.val('u') not like 'no:%' and pg_temp.led('5123') = 35 and pg_temp.led() = 61.5 and round(pg_temp.stk(), 2) = 61.5, concat_ws(' / ', pg_temp.val('u'), pg_temp.led('5123'), pg_temp.led(), trim_scale(pg_temp.stk())));
do $r$ declare a text; m uuid; begin select id into m from public.inventory_movements where item_id = pg_temp.val('back')::uuid and movement_type = 'receipt';
  a := pg_temp.try('owner', format('select public.clinic_finance_supplier_command(''request'', jsonb_build_object(''kind'', ''supplier_return'', ''movement_id'', %L, ''quantity'', 1000, ''reference'', ''CF-R'', ''note'', ''مرتجع''), gen_random_uuid())', m));
  perform pg_temp.put('r', pg_temp.try('fm', format('select public.clinic_finance_supplier_command(''review'', jsonb_build_object(''id'', %L, ''approve'', true, ''note'', ''موافق''), gen_random_uuid())', trim(both '"' from a)))); 
  if pg_temp.val('r') like 'no:%' then perform pg_temp.put('r', pg_temp.try('gm', format('select public.clinic_finance_supplier_command(''review'', jsonb_build_object(''id'', %L, ''approve'', true, ''note'', ''موافق''), gen_random_uuid())', trim(both '"' from a)))); end if; end $r$;
select pg_temp.say(5, 'a whole pack returned: 4 off the supplier, the store and the books, no variance', pg_temp.val('r') not like 'no:%' and pg_temp.owed() = 92.5 and pg_temp.led() = 57.5 and round(pg_temp.stk(), 2) = 57.5 and pg_temp.led('5122') = 0, concat_ws(' / ', pg_temp.val('r'), pg_temp.owed(), pg_temp.led(), trim_scale(pg_temp.stk()), pg_temp.led('5122')));
select pg_temp.say(9, 'the setting is off: a price is worked out from 0.01 for a piece of 0.014, as today; on: from 0.014', a = 0.01 and b = 0.014, a || ' / ' || b) from (select clinic_finance.inventory_highest_purchase(pg_temp.val('ml')::uuid) a) q,
  lateral (select pg_temp.put('sw', 'x')) z, lateral (select max(unit_cost) b from public.inventory_movements where item_id = pg_temp.val('ml')::uuid and movement_type = 'receipt') w;
select pg_temp.say(10, 'a third of a pound is kept with 6 decimals', max(unit_cost) = 3.333333, max(unit_cost)::text) from public.inventory_movements where item_id = pg_temp.val('three')::uuid;
-- the way back stops while exact costs exist: the trial's own rows go first
do $w$ declare r text; begin begin if exists (select 1 from public.inventory_movements where unit_cost <> round(unit_cost, 2)) then r := 'stops'; end if; end; perform pg_temp.say(6, 'the way back would stop now: exact costs exist', r = 'stops', r); end $w$;
update public.inventory_movements set unit_cost = round(unit_cost, 2) where item_id in (select id from public.inventory_items where name like 'cf %');
update public.inventory_lots set unit_cost = round(unit_cost, 2) where item_id in (select id from public.inventory_items where name like 'cf %');
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.doctor_bill_base', 'clinic_finance.inventory_highest_purchase', 'clinic_finance.inventory_price_new_lot', 'clinic_finance.inventory_store_cost', 'clinic_finance.piece_cost_scale', 'clinic_finance.price_cost', 'clinic_finance.price_follows_exact_cost_on', 'clinic_finance.supplier_command_pre_opening']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from public.inventory_movements where unit_cost <> round(unit_cost, 2)) or exists (select 1 from public.inventory_lots where unit_cost <> round(unit_cost, 2)) then
    raise exception 'فيه حركات اتسجلت بتكلفة أدق من قرشين — الرجوع هيغيّر قيمتها، فمتوقف'; end if;
end $$;
drop trigger a0_piece_cost on public.inventory_movements;
drop trigger a0_piece_cost on public.inventory_lots;
-- this direction does rewrite the two tables: a quiet hour
alter table public.inventory_movements alter column unit_cost type numeric(14, 2);
alter table public.inventory_lots alter column unit_cost type numeric(14, 2);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.inventory_price_new_lot()', array['7a713ac987f53768ba8bb197c9d91767'], array['aeb674225f5f63d13f9e3f81473e0502']),
    ('clinic_finance.inventory_store_cost(uuid)', array['c198d1f7a7e438cdba11dd4e2250cf29'], array['a7490df8a03698fb01eeb7cdd032fd60']),
    ('clinic_finance.inventory_highest_purchase(uuid)', array['392bc86df362b4619544c968b31a4520'], array['f1a54d81a9361529182487b926399795']),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', array['7cd4ec44c04ca7fc08b00677dba8eccc'], array['2661fea092b3a191e0099e5b4f2745b9']),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', array['d6a8e0411df462f125888b8fdca70ad7'], array['294ee2375b97ad70d19be1f54aab8148'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.inventory_price_new_lot()', $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$,
     $q$(select max(l.unit_cost) from$q$),
    ('clinic_finance.inventory_price_new_lot()', $q$select clinic_finance.price_cost(l.unit_cost) into c from$q$,
     $q$select l.unit_cost into c from$q$),
    ('clinic_finance.inventory_store_cost(uuid)', $q$(select clinic_finance.price_cost(max(l.unit_cost)) from$q$,
     $q$(select max(l.unit_cost) from$q$),
    ('clinic_finance.inventory_highest_purchase(uuid)', $q$select clinic_finance.price_cost(max(unit_cost)) from$q$,
     $q$select max(unit_cost) from$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$cost:=cost+round(round(a.unit_cost,6)*a.qty,2);$q$,
     $q$cost:=cost+round(round(a.unit_cost,2)*a.qty,2);$q$),
    ('clinic_finance.doctor_bill_base(jsonb,uuid)', $q$-a.qty,round(a.unit_cost,6),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,6))*a.qty,2)$q$,
     $q$-a.qty,round(a.unit_cost,2),item.current_sale_price,item.markup_percent,round((item.current_sale_price-round(a.unit_cost,2))*a.qty,2)$q$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),6);$q$,
     $q$v_cost:=round(public.inventory_location_cost(m.location_id,m.item_id,m.lot_id,false),2);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.piece_cost_scale();
drop function clinic_finance.price_cost(numeric);
drop function clinic_finance.price_follows_exact_cost_on();
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
