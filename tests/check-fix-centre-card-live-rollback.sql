-- LIVE dry-run of 20270104214000_centre_card_not_partner_debt: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 11 rows, all ok.
-- rows recorded from a message on the centres own card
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
create function pg_temp.row_(n int, k text, a numeric, c boolean) returns void language sql as $f$
  insert into clinic_finance.ec_source_rows(source, tab, row_key, payload, payload_hash) select 'message', 'tx', 'cf-trial-' || n, jsonb_build_object('date', to_char(now(), 'YYYY-MM-DD'), 'month', to_char(now(), 'YYYY-MM'), 'kind', k, 'amount', a,
    'vendor', 'Facebook', 'op_code', 'CF' || n, 'card_last4', case when c then s.center_card_last4 else '0000' end), 'cf' || n from clinic_finance.ec_settings s where s.id $f$;
create function pg_temp.bal() returns numeric language sql as $f$ select file + extra from clinic_finance.ec_partner_file_balance() $f$;
create function pg_temp.run_() returns numeric language plpgsql as $f$ declare r numeric; begin perform pg_temp.act('fm'); select (x->>'balance')::numeric into r from jsonb_array_elements(public.clinic_finance_expenses_claims('overview', '{}')->'statement') x order by x->>'month' desc limit 1; return r; end $f$;
select pg_temp.put('f', file::text) from clinic_finance.ec_partner_file_balance();
select pg_temp.row_(1, 'charge', 1000, false); select pg_temp.put('b', pg_temp.bal()::text); select pg_temp.put('r', pg_temp.run_()::text);
select pg_temp.row_(2, 'charge', 300, true);
select pg_temp.say(1, 'before: 300 on the centre''s card raises what is owed to the partner by 300', pg_temp.bal() = pg_temp.val('b')::numeric + 300, null);
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: a refund on the centre's card counts as a payment to the partner
create function clinic_finance.centre_card_refund_apart_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.centre_card_refund_apart_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.ec_movements()', array['42b17719a840510fee9453c65a8a86e6'], array['0fc0856cd9af691dd107adbbfa0a421c']),
    ('clinic_finance.ec_partner_file_balance()', array['e45b88c955fd0ee0820cb63c53f10847'], array['6483da4c600cbf2a045905470acb55ef']),
    ('public.clinic_finance_expenses_claims(text,jsonb)', array['851cc70259cf787ebc01307e86cbb00c'], array['7a37ec7b1389a00c1ecba4f6a8c8f311'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.ec_movements()', $q$        when r.k = 'payment' then 'payment'
$q$,
     $q$        when r.k = 'payment' and r.card = st.center_card_last4 and r.source <> 'sheet' and clinic_finance.centre_card_refund_apart_on() then 'center_refund'
        when r.k = 'payment' then 'payment'
$q$),
    ('clinic_finance.ec_partner_file_balance()', $q$where m.source <> 'sheet' and m.duplicate_of is null$q$,
     $q$where m.source <> 'sheet' and m.class not in ('center_card', 'center_refund') and m.duplicate_of is null$q$),
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$class <> 'center_offset' and class <> 'center_card' group by month$q$,
     $q$class not in ('center_offset', 'center_card', 'center_refund') group by month$q$),
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$where duplicate_of is null and coalesce(day, (month || '-01')::date) < st.posting_from)$q$,
     $q$where duplicate_of is null and not (source <> 'sheet' and class in ('center_card', 'center_refund')) and coalesce(day, (month || '-01')::date) < st.posting_from)$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(2, 'after: it does not', pg_temp.bal() <= pg_temp.val('b')::numeric and pg_temp.bal() >= pg_temp.val('b')::numeric - (select coalesce(sum(abs(amount)), 0) from clinic_finance.ec_movements() where source <> 'sheet' and class in ('center_card', 'center_refund')), null);
select pg_temp.put('b', pg_temp.bal()::text), pg_temp.put('r', pg_temp.run_()::text);
select pg_temp.row_(3, 'payment', 50, true);
select pg_temp.say(7, 'the setting is off: the refund still counts as a payment to the partner, as today', pg_temp.bal() = pg_temp.val('b')::numeric - 50 and (select class = 'payment' from clinic_finance.ec_movements() where op_code = 'CF3' and source = 'message'), null);
create or replace function clinic_finance.centre_card_refund_apart_on() returns boolean language sql stable set search_path = pg_catalog as $$ select true $$;
select pg_temp.say(3, 'the setting on: the refund does not lower it, in the card or in the monthly table', pg_temp.bal() = pg_temp.val('b')::numeric and pg_temp.run_() = pg_temp.val('r')::numeric, null);
select pg_temp.row_(4, 'payment', 200, false), pg_temp.row_(5, 'charge', 10, false);
select pg_temp.say(4, 'a real payment (200) and a charge on the partner''s card (10) still count, in both', pg_temp.bal() = pg_temp.val('b')::numeric - 190 and pg_temp.run_() = pg_temp.val('r')::numeric - 190, null);
select pg_temp.say(5, 'the part that comes from the file is the same', file = pg_temp.val('f')::numeric, null) from clinic_finance.ec_partner_file_balance();
select pg_temp.say(6, 'both rows are still in the list, the refund under its own name', count(*) = 2 and count(*) filter (where class = 'center_refund') = 1, string_agg(class, ', ')) from clinic_finance.ec_movements() where op_code in ('CF2', 'CF3') and source = 'message';
create or replace function clinic_finance.centre_card_refund_apart_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.centre_card_refund_apart_on', 'clinic_finance.ec_movements', 'clinic_finance.ec_partner_file_balance', 'clinic_finance_expenses_claims']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_expenses_claims(text,jsonb)', array['7a37ec7b1389a00c1ecba4f6a8c8f311'], array['851cc70259cf787ebc01307e86cbb00c']),
    ('clinic_finance.ec_partner_file_balance()', array['6483da4c600cbf2a045905470acb55ef'], array['e45b88c955fd0ee0820cb63c53f10847']),
    ('clinic_finance.ec_movements()', array['0fc0856cd9af691dd107adbbfa0a421c'], array['42b17719a840510fee9453c65a8a86e6'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$where duplicate_of is null and not (source <> 'sheet' and class in ('center_card', 'center_refund')) and coalesce(day, (month || '-01')::date) < st.posting_from)$q$,
     $q$where duplicate_of is null and coalesce(day, (month || '-01')::date) < st.posting_from)$q$),
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$class not in ('center_offset', 'center_card', 'center_refund') group by month$q$,
     $q$class <> 'center_offset' and class <> 'center_card' group by month$q$),
    ('clinic_finance.ec_partner_file_balance()', $q$where m.source <> 'sheet' and m.class not in ('center_card', 'center_refund') and m.duplicate_of is null$q$,
     $q$where m.source <> 'sheet' and m.duplicate_of is null$q$),
    ('clinic_finance.ec_movements()', $q$        when r.k = 'payment' and r.card = st.center_card_last4 and r.source <> 'sheet' and clinic_finance.centre_card_refund_apart_on() then 'center_refund'
        when r.k = 'payment' then 'payment'
$q$,
     $q$        when r.k = 'payment' then 'payment'
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.centre_card_refund_apart_on();
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
