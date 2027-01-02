-- LIVE dry-run of 20270104210000_supplier_discount_per_receipt: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 8 rows, all ok.
-- one order received in two deliveries: the month-end discount base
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
do $s$ declare s uuid; it uuid; o uuid; j uuid; i int; begin
  perform pg_temp.act('owner');
  insert into public.inventory_suppliers(name, created_by) select 'مورد تجربة cf', id from t_who where k = 'owner' returning id into s;
  insert into public.inventory_items(name, category, base_unit, pack_unit, units_per_pack, created_by) select 'صنف تجربة cf', 'عام', 'قطعة', 'علبة', 1, id from t_who where k = 'owner' returning id into it;
  -- one order of 10, received 4 then 6 (two receipts, an hour apart), at 100
  insert into public.inventory_requests(request_type, status, supplier_name, note, requester_id) select 'purchase', 'completed', 'مورد تجربة cf', 'x', id from t_who where k = 'owner' returning id into o;
  for i in 1..2 loop
    insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, created_at, invoice_date)
      select s, o, 'CF-' || i || left(o::text, 6), '{}', id, gen_random_uuid(), now() - make_interval(hours => 3 - i), (now() at time zone 'Africa/Cairo')::date from t_who where k = 'owner';
    insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, created_at)
      select it, 'receipt', 2 + 2 * i, 100, 'purchase', o, id, now() - make_interval(hours => 3 - i) from t_who where k = 'owner';
  end loop;
  perform pg_temp.put('s', s::text);
end $s$;
create function pg_temp.pv() returns text language sql as $f$ select pg_temp.try('fm', format('select (r->>''basis'') || '' in '' || jsonb_array_length(r->''invoices'') || '': '' || (select string_agg(e->>''total'', ''+'' order by (e->>''total'')::numeric) from jsonb_array_elements(r->''invoices'') e) from public.clinic_finance_supplier_discount(''preview'', jsonb_build_object(''supplier_id'', %L)) r', pg_temp.val('s'))) $f$;
create temp table t_real on commit drop as select s.id, (select coalesce(sum((e->>'total')::numeric), 0) from jsonb_array_elements(clinic_finance.supplier_month_invoices(s.id, m::date)) e) t, m::date m
  from public.inventory_suppliers s cross join generate_series(date_trunc('month', now()) - interval '2 months', now(), interval '1 month') m where s.id::text <> pg_temp.val('s');
select pg_temp.say(1, 'before: 400 + 600 is counted as 2,000', x like '2000%', x) from pg_temp.pv() x;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', array['7643062b58a1da8209a21532f7aaa452'], array['1f417a27286593498c9c53eea179be90'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', $q$m.reference_id = r.order_id and m.movement_type = 'receipt'$q$,
     $q$m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(2, 'after: 1,000 in two invoices, 400 and 600', x like '1000%in 2: 400%+600%', x) from pg_temp.pv() x;
select pg_temp.say(3, 'a new 10% discount is 100', pg_temp.try('fm', format('select r->>''amount'' from public.clinic_finance_supplier_discount(''create'', jsonb_build_object(''supplier_id'', %L, ''percent'', 10, ''token'', gen_random_uuid())) r', pg_temp.val('s')))::numeric = 100, null);
select pg_temp.say(4, 'real suppliers, 3 months: no base is higher than before, and it equals what the invoices list shows',
  coalesce(bool_and(n.t <= r.t and abs(n.t - n.shown) < 0.1), true), count(*) filter (where n.t < r.t) || ' supplier-months were counted more than once') from t_real r cross join lateral (
  select (select coalesce(sum((e->>'total')::numeric), 0) from jsonb_array_elements(clinic_finance.supplier_month_invoices(r.id, r.m)) e) t,
         (select coalesce(sum(i.total), 0) from clinic_finance.supplier_invoice_rows() i where i.supplier_id = r.id and date_trunc('month', i.invoice_date)::date = r.m) shown) n;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.supplier_month_invoices']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', array['1f417a27286593498c9c53eea179be90'], array['7643062b58a1da8209a21532f7aaa452'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.supplier_month_invoices(uuid,date)', $q$m.reference_id = r.order_id and m.movement_type = 'receipt' and m.created_at = r.created_at$q$,
     $q$m.reference_id = r.order_id and m.movement_type = 'receipt'$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
