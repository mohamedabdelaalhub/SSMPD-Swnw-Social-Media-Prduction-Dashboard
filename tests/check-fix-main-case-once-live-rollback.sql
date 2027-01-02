-- LIVE dry-run of 20270104215000_main_case_once: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 14 rows, all ok.
-- the same shortage of the main safe, counted again and again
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

create function pg_temp.count_(a int) returns text language plpgsql as $f$ declare r text; begin
  r := pg_temp.try('fm', format('select public.clinic_finance_main_count(%L::jsonb, ''جرد'', gen_random_uuid())->>''difference''', pg_temp.den(a)));
  update clinic_finance.shifts set opened_at = opened_at - interval '1 hour', closed_at = closed_at - interval '1 hour', ended_at = ended_at - interval '1 hour' where register_id = pg_temp.val('r0')::uuid and status <> 'open';
  return r; end $f$;
create function pg_temp.files() returns text language sql as $f$ select coalesce(string_agg(trim_scale(c.difference)::text, ' ' order by s.opened_at), '-') from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id where s.register_id = pg_temp.val('r0')::uuid $f$;
select pg_temp.cash(0, 1268);
update clinic_finance.entries set created_at = created_at - interval '2 days' where shift_id = pg_temp.val('s0')::uuid;   -- paid in before the counts below
select pg_temp.count_(1260); select pg_temp.count_(1260);
select pg_temp.say(1, 'before: two counts of 1,260 of 1,268 open two files of 8', pg_temp.files() = '-8 -8', pg_temp.files());
create temp table t_first on commit drop as select s.id from clinic_finance.shifts s where s.register_id = pg_temp.val('r0')::uuid and s.status <> 'open';
delete from clinic_finance.cash_cases c using clinic_finance.shifts s where s.id = c.shift_id and s.register_id = pg_temp.val('r0')::uuid and c.id <> (select c2.id from clinic_finance.cash_cases c2 join clinic_finance.shifts s2 on s2.id = c2.shift_id where s2.register_id = pg_temp.val('r0')::uuid order by s2.opened_at limit 1);
-- >>> body >>>
set local lock_timeout = '5s';
create table if not exists clinic_finance.cash_case_carried(   -- kept by the way back
  shift_id uuid primary key references clinic_finance.shifts(id),
  carried numeric(14,2) not null check (carried <> 0),
  noted_at timestamptz not null default now());
alter table clinic_finance.cash_case_carried enable row level security;
revoke all on clinic_finance.cash_case_carried from public, anon, authenticated;
-- the part of a main-safe difference that files still open already hold (0 = none), with its sign
create function clinic_finance.main_case_held(p_shift uuid, p_difference numeric) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select (select sign(p_difference) * least(abs(p_difference), coalesce(sum(z.amount_left), 0))
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'main'
    join clinic_finance.shifts x on x.register_id = s.register_id and x.id <> s.id
    join clinic_finance.cash_cases c on c.shift_id = x.id and sign(c.difference) = sign(p_difference)
    cross join lateral clinic_finance.case_state(c.id) z
   where s.id = p_shift and z.state <> 'done') $$;
revoke all on function clinic_finance.main_case_held(uuid, numeric) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.cash_case_new_difference()', array['31536f85b35795635dc655b668d3b866'], array['120e8270f77e4a930c32f32cba00f093']),
    ('clinic_finance.cash_check()', array['2c6981f7da1788496c2e369192f0f5b3'], array['9fe84b900be86ce77b695f78c4c7f8e7'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.cash_case_new_difference()', $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id);$q$,
     $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id); held numeric;$q$),
    ('clinic_finance.cash_case_new_difference()', $q$  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged$q$,
     $q$  if d is null then                                   -- not a collection drawer / no count
    held := clinic_finance.main_case_held(new.shift_id, new.difference);
    if held <> 0 then
      insert into clinic_finance.cash_case_carried(shift_id, carried) values (new.shift_id, held) on conflict (shift_id) do nothing;
      if held = new.difference then return null; end if;   -- the main safe: open files already hold all of it
      new.difference := new.difference - held;
    end if;
    return new;
  end if;$q$),
    ('clinic_finance.cash_check()', $q$select h.id, clinic_finance.shift_difference(h.id) diff,$q$,
     $q$select h.id, clinic_finance.shift_difference(h.id) - coalesce((select q.carried from clinic_finance.cash_case_carried q where q.shift_id = h.id), 0) diff,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.put('c', pg_temp.count_(1260));
select pg_temp.say(2, 'after: a third count shows the 8 and opens nothing', pg_temp.val('c')::numeric = -8 and pg_temp.files() = '-8', pg_temp.files());
select pg_temp.put('c', pg_temp.count_(1255));
select pg_temp.say(3, 'five more are missing: one file for the 5', pg_temp.val('c')::numeric = -13 and pg_temp.files() = '-8 -5', pg_temp.files());
select pg_temp.put('c', pg_temp.count_(1255)); select pg_temp.say(4, 'again: nothing new', pg_temp.files() = '-8 -5', pg_temp.files());
select pg_temp.put('c', pg_temp.count_(1263)); select pg_temp.say(8, 'less missing than the files hold: the count shows it and opens nothing', pg_temp.val('c')::numeric = -5 and pg_temp.files() = '-8 -5', pg_temp.files());
select pg_temp.put('c', pg_temp.count_(1270)); select pg_temp.say(5, 'a surplus of 2 after it has its own file', pg_temp.files() = '-8 -5 2', pg_temp.files());
select pg_temp.put('c', pg_temp.count_(1255)); select pg_temp.say(9, 'and the same shortage after the surplus is not filed a second time', pg_temp.val('c')::numeric = -13 and pg_temp.files() = '-8 -5 2', pg_temp.files());
select pg_temp.say(10, 'the nightly check reads the trial safe and finds nothing to report', not exists (select 1 from clinic_finance.cash_check() k where k.rule like '2 %' and k.id in (select s.id from clinic_finance.shifts s where s.register_id = pg_temp.val('r0')::uuid) and k.id not in (select id from t_first)),
  (select string_agg(k.rule || ' ' || coalesce(k.was::text, '-') || ' ' || coalesce(k.should_be::text, '-'), ', ') from clinic_finance.cash_check() k where k.rule like '2 %' and k.id in (select s.id from clinic_finance.shifts s where s.register_id = pg_temp.val('r0')::uuid) and k.id not in (select id from t_first)));
update clinic_finance.cash_cases c set status = 'decided', decision = 'correct_records', responsibility = 'center' from clinic_finance.shifts s where s.id = c.shift_id and s.register_id = pg_temp.val('r0')::uuid;
select pg_temp.put('c', pg_temp.count_(1270)); select pg_temp.say(6, 'its file was closed without a correction: the next count opens a new one', pg_temp.files() = '-8 -5 2 2', pg_temp.files());
select pg_temp.cash(1, 100); update clinic_finance.entries set created_at = created_at - interval '1 hour' where shift_id = pg_temp.val('s1')::uuid;
select pg_temp.put('e', pg_temp.tc('desk', 'end_shift', jsonb_build_object('shift_id', pg_temp.val('s1'), 'counts', pg_temp.den(90), 'note', 'x')));
select pg_temp.put('ok', pg_temp.tc('fm', 'transfer_review', jsonb_build_object('id', pg_temp.val('e')::jsonb->>'transfer_id', 'approve', true, 'note', 'استلمت')));
select pg_temp.say(7, 'a collection drawer is as before: 90 of 100 opens a file of 10', (select trim_scale(difference) = -10 from clinic_finance.cash_cases where shift_id = pg_temp.val('s1')::uuid), pg_temp.val('ok'));
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.cash_case_new_difference', 'clinic_finance.cash_check', 'clinic_finance.main_case_held']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.cash_check()', array['9fe84b900be86ce77b695f78c4c7f8e7'], array['2c6981f7da1788496c2e369192f0f5b3']),
    ('clinic_finance.cash_case_new_difference()', array['120e8270f77e4a930c32f32cba00f093'], array['31536f85b35795635dc655b668d3b866'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.cash_check()', $q$select h.id, clinic_finance.shift_difference(h.id) - coalesce((select q.carried from clinic_finance.cash_case_carried q where q.shift_id = h.id), 0) diff,$q$,
     $q$select h.id, clinic_finance.shift_difference(h.id) diff,$q$),
    ('clinic_finance.cash_case_new_difference()', $q$  if d is null then                                   -- not a collection drawer / no count
    held := clinic_finance.main_case_held(new.shift_id, new.difference);
    if held <> 0 then
      insert into clinic_finance.cash_case_carried(shift_id, carried) values (new.shift_id, held) on conflict (shift_id) do nothing;
      if held = new.difference then return null; end if;   -- the main safe: open files already hold all of it
      new.difference := new.difference - held;
    end if;
    return new;
  end if;$q$,
     $q$  if d is null then return new; end if;              -- not a collection drawer / no count: unchanged$q$),
    ('clinic_finance.cash_case_new_difference()', $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id); held numeric;$q$,
     $q$declare d numeric := clinic_finance.shift_own_difference(new.shift_id);$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.main_case_held(uuid, numeric);
-- clinic_finance.cash_case_carried stays, closed to everybody: it says why a count has no file
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
