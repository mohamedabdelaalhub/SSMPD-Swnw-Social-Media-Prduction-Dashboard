-- LIVE dry-run of 20270104218000_annual_pulse_price: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 12 rows, all ok.
-- the yearly change rounds a laser pulse to the piastre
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
do $s$ declare l uuid; s uuid; x record; g uuid := (select id from t_who where k = 'gm'); begin
  insert into clinic_prices.lists(name, version, mode, fallback, valid_from, valid_to, created_by) values ('لائحة تجربة cf', 1, 'fixed', 'block', current_date, current_date + 365, g) returning id into l;
  perform pg_temp.put('l', l::text);
  for x in select * from (values ('pulse', 1.5), ('small', 0.75), ('visit', 333), ('none', null::numeric)) v(n, p) loop
    insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, booking_code, created_by) values ('خدمة تجربة cf ' || x.n, 'تجربة', 1, '[]', 0, true, false, 'ZZCF' || x.n, g) returning id into s;
    perform pg_temp.put(x.n, s::text);
    if x.p is not null then insert into clinic_prices.items(list_id, service_id, fixed_price) values (l, s, x.p); end if;
  end loop;
  insert into clinic_reception.laser_pulse_services(service_code) values ('ZZCFpulse');
end $s$;
create function pg_temp.back() returns void language sql as $f$ update clinic_prices.items set fixed_price = case service_id::text when pg_temp.val('pulse') then 1.5 when pg_temp.val('small') then 0.75 else 333 end where list_id = pg_temp.val('l')::uuid $f$;
create function pg_temp.year(p_unit numeric, p_pct numeric default 10) returns text language plpgsql as $f$ declare r text; begin
  r := pg_temp.try('gm', format('select public.price_import_command(''annual'', %L::jsonb)', jsonb_build_object('list_id', pg_temp.val('l'), 'list_revision', (select revision from clinic_prices.lists where id = pg_temp.val('l')::uuid), 'rounding', p_unit, 'rates', jsonb_build_array(jsonb_build_object('section_id', 'all', 'percent', p_pct)))));
  if r not like 'no:%' then select string_agg(i.fixed_price::text, ' ' order by i.fixed_price) into r from clinic_prices.items i where i.list_id = pg_temp.val('l')::uuid; end if; return r; end $f$;
select pg_temp.say(1, 'before: +10% to the pound makes 0.75 and 1.50 into 1 and 2', x = '1.00 2.00 366.00', x) from pg_temp.year(1) x; select pg_temp.back();
select pg_temp.say(2, 'before: +10% to 5 pounds is refused in English', x like 'no: %items_fixed_price_check%', x) from pg_temp.year(5) x;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.price_import_command(text,jsonb)', array['f22b77adf8d8d03c430d8f8a3b7251b7'], array['d4592ece3471b97dc6a3d5709b0ba2e1']),
    ('public.price_lists_workspace_before_money_scope()', array['ad169598e44a9c59a01352c71a6fd0f9'], array['125a90d5b7c264b4dc59e8be4344d50f'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.price_import_command(text,jsonb)', $q$fixed_price=round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric where list_id=lid$q$,
     $q$fixed_price=case when fixed_price<1 or clinic_prices.is_pulse(service_id) then round(fixed_price*(1+(r->>'percent')::numeric/100),2) else round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric end where list_id=lid$q$),
    ('public.price_lists_workspace_before_money_scope()', $q$jsonb_build_object('is_super',public.is_super(),$q$,
     $q$jsonb_build_object('pulse_services',(select coalesce(jsonb_agg(s.id),'[]') from public.pricing_services s where clinic_prices.is_pulse(s.id)),'is_super',public.is_super(),$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(3, 'after: 0.83, 1.65 and 366', x = '0.83 1.65 366.00', x) from pg_temp.year(1) x; select pg_temp.back();
select pg_temp.say(4, 'to 5 pounds: 0.83, 1.65 and 365', x = '0.83 1.65 365.00', x) from pg_temp.year(5) x; select pg_temp.back();
select pg_temp.say(5, 'to the piastre nothing differs from before', x = '0.83 1.65 366.30', x) from pg_temp.year(0.01) x; select pg_temp.back();
select pg_temp.say(6, 'minus 10% too', x = '0.68 1.35 300.00', x) from pg_temp.year(1, -10) x; select pg_temp.back();
select pg_temp.say(7, 'the window is told which services are pulses', x->'pulse_services' ? pg_temp.val('pulse') and not x->'pulse_services' ? pg_temp.val('small') and x ? 'lists', null) from (select pg_temp.try('gm', 'select public.price_lists_workspace()')::jsonb x) q;
select pg_temp.say(8, 'reception is still refused', x like 'no:%', x) from pg_temp.try('desk', format('select public.price_import_command(''annual'', %L::jsonb)', jsonb_build_object('list_id', pg_temp.val('l')))) x;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['price_import_command', 'price_lists_workspace_before_money_scope']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.price_lists_workspace_before_money_scope()', array['125a90d5b7c264b4dc59e8be4344d50f'], array['ad169598e44a9c59a01352c71a6fd0f9']),
    ('public.price_import_command(text,jsonb)', array['d4592ece3471b97dc6a3d5709b0ba2e1'], array['f22b77adf8d8d03c430d8f8a3b7251b7'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.price_lists_workspace_before_money_scope()', $q$jsonb_build_object('pulse_services',(select coalesce(jsonb_agg(s.id),'[]') from public.pricing_services s where clinic_prices.is_pulse(s.id)),'is_super',public.is_super(),$q$,
     $q$jsonb_build_object('is_super',public.is_super(),$q$),
    ('public.price_import_command(text,jsonb)', $q$fixed_price=case when fixed_price<1 or clinic_prices.is_pulse(service_id) then round(fixed_price*(1+(r->>'percent')::numeric/100),2) else round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric end where list_id=lid$q$,
     $q$fixed_price=round((fixed_price*(1+(r->>'percent')::numeric/100))/(p_payload->>'rounding')::numeric)*(p_payload->>'rounding')::numeric where list_id=lid$q$)) t(f, was, now_) loop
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
