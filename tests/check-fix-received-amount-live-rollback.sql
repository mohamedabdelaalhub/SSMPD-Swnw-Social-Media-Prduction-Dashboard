-- LIVE dry-run of 20261231580000_received_not_above_drawer: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 8 rows, all ok.
-- the received number cannot be more than the senders drawer holds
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
-- an invented branch with its own main safe and two drawers; the trial people work in it
do $s$ declare b uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid; code text; g uuid := (select id from t_who where k = 'owner'); x record; begin
  insert into public.inventory_branches(id, name) values (b, 'فرع تجربة cf'); insert into public.branch_settings(branch_id, doc_prefix) values (b, 'QZF') on conflict (branch_id) do update set doc_prefix = excluded.doc_prefix;
  delete from public.admin_branches where admin_id in (select id from t_who); insert into public.admin_branches(admin_id, branch_id) select id, b from t_who; update public.admin_active_branch set branch_id = b where admin_id in (select id from t_who);
  for x in select * from (values (0, null::text), (1, 'desk'), (2, 'desk2')) v(n, w) loop
    d := case when x.n = 0 then m else gen_random_uuid() end; code := 'CFT' || x.n || left(replace(d::text, '-', ''), 6);
    insert into clinic_finance.accounts(code, name, kind) values (code, 'تجربة cf', 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (d, 'خزنة تجربة cf ' || x.n, 0, g, case when x.n = 0 then 'main' else 'collection' end, code, (select id from t_who where t_who.k = x.w), case when x.n > 0 then m end, b);
    perform pg_temp.act(coalesce(x.w, 'fm'));
    insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id, is_main) values (gen_random_uuid(), d, (select id from t_who where t_who.k = coalesce(x.w, 'fm')), gen_random_uuid(), 0, b, x.n = 0);
    perform pg_temp.put('r' || x.n, d::text), pg_temp.put('s' || x.n, (select id::text from clinic_finance.shifts where register_id = d));
  end loop;
end $s$;
create function pg_temp.cash(n int, a numeric) returns void language plpgsql as $f$ begin perform pg_temp.act('owner'); perform clinic_finance.post('cf_trial', gen_random_uuid(), 'تجربة', (select id from clinic_finance.shifts where register_id = pg_temp.val('r' || n)::uuid and status = 'open'), '1111', '4110', a); end $f$;
create function pg_temp.book(n int) returns numeric language sql as $f$ select clinic_finance.treasury_balance(pg_temp.val('r' || n)::uuid) $f$;
create function pg_temp.den(a int) returns jsonb language sql immutable as $f$ select jsonb_build_object('200', a / 200, '10', (a % 200) / 10, '1', a % 10) $f$;
create function pg_temp.tc(p_who text, p_a text, p jsonb) returns text language sql as $f$ select pg_temp.try(p_who, format('select public.clinic_finance_treasury_command(%L, %L::jsonb, gen_random_uuid())', p_a, p)) $f$;

create function pg_temp.peer(p_who text, p_a text, p jsonb) returns text language sql as $f$ select pg_temp.try(p_who, format('select public.clinic_finance_peer_handover(%L, %L::jsonb, gen_random_uuid())', p_a, p)) $f$;
create function pg_temp.send(a int) returns text language sql as $f$ select pg_temp.peer('desk', 'request', jsonb_build_object('from_shift', pg_temp.val('s1'), 'to_shift', pg_temp.val('s2'), 'amount', a, 'note', ''))::jsonb->>'id' $f$;
create function pg_temp.main_(a int) returns text language sql as $f$ select pg_temp.tc('desk', 'transfer_request', jsonb_build_object('from_shift', pg_temp.val('s1'), 'to_register', pg_temp.val('r0'), 'amount', a, 'reference', 'CF-' || a, 'reason', 'تسليم'))::jsonb->>'id' $f$;
select pg_temp.cash(1, 500);
select pg_temp.put('h', pg_temp.send(20));
-- the wrong receipt is undone by the exception that carries its result
do $b$ begin begin perform pg_temp.peer('desk2', 'accept', jsonb_build_object('id', pg_temp.val('h'), 'counted', 2000)); if pg_temp.book(1) < 0 then raise exception 'below zero: %', trim_scale(pg_temp.book(1)); end if; exception when others then perform pg_temp.say(1, 'before: 2,000 typed for 20 leaves the sender''s drawer at -1,500', sqlerrm = 'below zero: -1500', sqlerrm); end; end $b$;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.peer_handover_before_switch(text,jsonb,uuid)', $q$using errcode = '42501', hint = 'not_yours'; end if;
$q$,
     $q$using errcode = '42501', hint = 'not_yours'; end if;
        if not h.end_of_shift and cnt > h.amount and cnt > clinic_finance.shift_available(h.from_shift) + h.amount then
          raise exception 'الرقم ده أكبر من كل الكاش اللي في درج زميلك — راجعه. لو العدّ صح، ارفض التسليم وخلّيه يعدّ ويبعت تاني' using hint = 'over_drawer'; end if;
$q$),
    ('clinic_finance.treasury_command_before_switch(text,jsonb,uuid)', $q$sh.end_counted = t.amount;
$q$,
     $q$sh.end_counted = t.amount;
      if delta > 0 and not ending and cnt > clinic_finance.shift_available(t.from_shift) + t.amount then
        raise exception 'الرقم ده أكبر من كل الكاش اللي في الدرج اللي باعت — راجعه. لو العدّ صح، ارفض التسليم وخلّيه يعدّ ويبعت تاني' using hint = 'over_drawer'; end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
select pg_temp.say(2, 'after: refused, nothing moved, the handover still waits', x like 'no: الرقم ده أكبر من كل الكاش%' and pg_temp.book(1) = 500 and pg_temp.book(2) = 0, x) from pg_temp.peer('desk2', 'accept', jsonb_build_object('id', pg_temp.val('h'), 'counted', 2000)) x;
select pg_temp.put('x', pg_temp.peer('desk2', 'accept', jsonb_build_object('id', pg_temp.val('h'), 'counted', 25)));
select pg_temp.say(3, 'a different count within the drawer is still accepted (25 for 20)', pg_temp.val('x') not like 'no:%' and pg_temp.book(1) = 475 and pg_temp.book(2) = 25, pg_temp.val('x'));
select pg_temp.put('m', pg_temp.main_(50));
select pg_temp.put('x', pg_temp.tc('fm', 'transfer_review', jsonb_build_object('id', pg_temp.val('m'), 'approve', true, 'counted', '5000', 'note', '')));
select pg_temp.say(4, 'the main safe: 5,000 typed for 50 is refused', pg_temp.val('x') like 'no: الرقم ده أكبر من كل الكاش%' and pg_temp.book(0) = 0, pg_temp.val('x'));
select pg_temp.put('x', pg_temp.tc('fm', 'transfer_review', jsonb_build_object('id', pg_temp.val('m'), 'approve', true, 'counted', '45', 'note', '')));
select pg_temp.say(5, 'and 45 for 50 is accepted', pg_temp.val('x') not like 'no:%' and pg_temp.book(0) = 45 and pg_temp.book(1) = 430, pg_temp.val('x'));
select pg_temp.put('e', pg_temp.peer('desk', 'request', jsonb_build_object('from_shift', pg_temp.val('s1'), 'to_shift', pg_temp.val('s2'), 'end_shift', true, 'counts', pg_temp.den(430), 'note', '')));
select pg_temp.put('x', pg_temp.peer('desk2', 'accept', jsonb_build_object('id', pg_temp.val('e')::jsonb->>'id', 'counted', 440)));
select pg_temp.say(6, 'the end of a shift is as before: a real surplus is received (440 for 430)', pg_temp.val('x') not like 'no:%' and pg_temp.book(2) = 465, pg_temp.val('x') || ' ' || pg_temp.book(2));
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.peer_handover_before_switch', 'clinic_finance.treasury_command_before_switch']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.treasury_command_before_switch(text,jsonb,uuid)', $q$sh.end_counted = t.amount;
      if delta > 0 and not ending and cnt > clinic_finance.shift_available(t.from_shift) + t.amount then
        raise exception 'الرقم ده أكبر من كل الكاش اللي في الدرج اللي باعت — راجعه. لو العدّ صح، ارفض التسليم وخلّيه يعدّ ويبعت تاني' using hint = 'over_drawer'; end if;
$q$,
     $q$sh.end_counted = t.amount;
$q$),
    ('clinic_finance.peer_handover_before_switch(text,jsonb,uuid)', $q$using errcode = '42501', hint = 'not_yours'; end if;
        if not h.end_of_shift and cnt > h.amount and cnt > clinic_finance.shift_available(h.from_shift) + h.amount then
          raise exception 'الرقم ده أكبر من كل الكاش اللي في درج زميلك — راجعه. لو العدّ صح، ارفض التسليم وخلّيه يعدّ ويبعت تاني' using hint = 'over_drawer'; end if;
$q$,
     $q$using errcode = '42501', hint = 'not_yours'; end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select n, chk, ok, detail from t_out order by n;
rollback;
