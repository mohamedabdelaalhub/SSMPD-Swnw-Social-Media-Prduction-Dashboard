-- LIVE dry-run of 20270104211000_interbranch_list: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 8 rows, all ok.
-- the account between branches opens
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
create function pg_temp.ls(p_who text) returns text language sql as $f$ select pg_temp.try(p_who, 'select public.clinic_finance_interbranch(''list'', ''{}'', null)') $f$;
select pg_temp.say(1, 'before: always an error', x like 'no: aggregate function calls cannot be nested%', x) from pg_temp.ls('fm') x;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', array['71b6559322accf97d5e782917bdd4624'], array['63cc2ebf58fc79b38b954bab79ede950'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', $q$(select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'balance', sum(l.debit - l.credit)))
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id)$q$,
     $q$(select jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'balance', b.balance)) from (select l.branch_id, sum(l.debit - l.credit) balance
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id) b)$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(2, 'after: it opens for the financial manager, the general manager and the owner', bool_and(x like '{"moves"%"balances"%' or x like '{"balances"%"moves"%'), string_agg(left(x, 40), ' / ')) from unnest(array['fm', 'gm', 'owner']) w, lateral (select pg_temp.ls(w) x) z;
do $m$ declare b uuid; x text; c text; a uuid := public.default_branch_id(); begin
  insert into public.inventory_branches(name) values ('فرع تجربة cf') returning id into b; insert into public.branch_settings(branch_id, doc_prefix) values (b, 'QZC') on conflict (branch_id) do nothing;
  select a.code into c from clinic_finance.accounts a join clinic_finance.account_config g on g.code = a.code where a.kind = 'expense' and g.is_postable and g.active and not g.archived order by a.code limit 1;
  x := pg_temp.try('fm', format('select (public.clinic_finance_interbranch(''request'', jsonb_build_object(''from_branch'', %L, ''to_branch'', %L, ''amount'', 120.5, ''from_account'', %L, ''to_account'', %L, ''reason'', ''تجربة'', ''evidence'', ''CF-1''), gen_random_uuid()))->>''id''', a, b, c, c));
  perform pg_temp.put('m', x), pg_temp.put('b', b::text);
  perform pg_temp.put('ok', pg_temp.try('owner', format('select (public.clinic_finance_interbranch(''approve'', jsonb_build_object(''id'', %L), null))->>''status''', x)));
end $m$;
select pg_temp.say(3, 'a move of 120.50 is in the list, and the balance of the receiving branch is -120.50', pg_temp.val('ok') = 'approved' and x->'moves' @> jsonb_build_array(jsonb_build_object('id', pg_temp.val('m')))
  and x->'balances' @> jsonb_build_array(jsonb_build_object('branch_id', pg_temp.val('b'), 'balance', -120.5)), pg_temp.val('ok') || ' ' || pg_temp.val('m')) from (select pg_temp.ls('owner')::jsonb x) q;
select pg_temp.say(4, 'reception is still refused', x like 'no:%', x) from pg_temp.ls('desk') x;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance_interbranch']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', array['63cc2ebf58fc79b38b954bab79ede950'], array['71b6559322accf97d5e782917bdd4624'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', $q$(select jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'balance', b.balance)) from (select l.branch_id, sum(l.debit - l.credit) balance
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id) b)$q$,
     $q$(select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'balance', sum(l.debit - l.credit)))
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id)$q$)) t(f, was, now_) loop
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
