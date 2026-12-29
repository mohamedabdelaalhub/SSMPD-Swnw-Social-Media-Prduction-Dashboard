-- LIVE dry-run of 20261229820000_request_limits_open: ONE transaction ending in ROLLBACK. Two THROWAWAY people (@invalid.test) and invented requests; no real request is read or printed. Expect 10 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table rl_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table rl_ctx(k text primary key, id uuid, u uuid) on commit drop;
create function pg_temp.sigs() returns table(sig text, d text, a text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'modification\_%' or p.proname like 'claude\_%') $f$;
create temp table rl_defs on commit drop as select * from pg_temp.sigs();
create temp table rl_was on commit drop as select md5(coalesce(string_agg(q::text, '|' order by q.id), '')) h from modreq.requests q;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into rl_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
do $pre$ declare k text; u uuid; i uuid; begin
  foreach k in array array['open', 'other'] loop u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'rl-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'rl-' || left(u::text, 8) || '@invalid.test', 'تجربة', 'reception', true) returning id into i;
    insert into rl_ctx values (k, i, u);
  end loop;
end $pre$;
create function pg_temp.me(p text) returns void language sql as $f$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u::text, true) from rl_ctx where k = p $f$;
create function pg_temp.send(p text, p_len int, p_times int default 1) returns text language plpgsql as $f$ declare j jsonb; begin
  perform pg_temp.me(p);
  begin for i in 1..p_times loop j := public.modification_request_submit(jsonb_build_object('body', repeat('س', p_len), 'screen', 'x', 'screen_label', 'x')); end loop;
    return 'ok ' || length(j ->> 'body') || ' limit ' || coalesce(j ->> 'daily_limit', 'none');
  exception when others then return 'no ' || sqlerrm; end;
end $f$;
select pg_temp.say(1, 'before: 2,001 letters are refused', a like 'no%2000%', a) from (select pg_temp.send('open', 2001) a) x;
-- >>> body >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.open_limits') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.requests'::regclass and conname = 'requests_body_check' and pg_get_constraintdef(oid) like '%2000%') then raise exception 'حد نص الطلب مش زي المتوقع'; end if;
end $$;
create table modreq.open_limits(admin_id uuid primary key references public.admins(id) on delete cascade, at timestamptz not null default now());
alter table modreq.open_limits enable row level security;
revoke all on modreq.open_limits from public, anon, authenticated, service_role;
create function modreq.limits_open(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$ select exists (select 1 from modreq.open_limits x where x.admin_id = p_admin) $$;
create function modreq.limits_set(p_admin uuid, p_open boolean) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_open is not true then delete from modreq.open_limits where admin_id = p_admin; return 'as everybody'; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active) then raise exception 'الحساب ده مش موجود أو موقوف'; end if;
  insert into modreq.open_limits(admin_id) values (p_admin) on conflict do nothing; return 'open';
end $$;
revoke all on function modreq.limits_open(uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.limits_set(uuid, boolean) from public, anon, authenticated, service_role;
alter table modreq.requests drop constraint requests_body_check;
alter table modreq.requests add constraint requests_body_check check (length(btrim(body)) between 10 and 100000);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.modification_request_submit(jsonb)', 'if modreq.used_today(me) >= modreq.daily_limit() then', 'if not modreq.limits_open(me) and modreq.used_today(me) >= modreq.daily_limit() then'),
    ('public.modification_request_submit(jsonb)', 'if length(txt) > 2000 then', 'if length(txt) > 100000 or length(txt) > 2000 and not modreq.limits_open(me) then'),
    ('public.modification_request_submit(jsonb)', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end'),
    ('public.modification_request_mine()', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end')) v(f, a, b) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.a, ''))) / length(x.a) <> 1 then raise exception 'الدالة % مش زي المتوقع', x.f; end if;
    execute replace(d, x.a, x.b);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.say(2, 'nobody is opened by the file', (select count(*) from modreq.open_limits) = 0);
select pg_temp.say(3, 'not opened: 2,000 pass, 2,001 are refused', a like 'ok 2000 limit 20' and b like 'no%2000%', a || ' / ' || b) from (select pg_temp.send('other', 2000) a, pg_temp.send('other', 2001) b) x;
select pg_temp.say(4, 'not opened: the 21st of the day is refused', a like 'ok%' and b like 'no%20%', a || ' / ' || b) from (select pg_temp.send('other', 20, 19) a, pg_temp.send('other', 20) b) x;
select pg_temp.say(5, 'opened by our side', modreq.limits_set((select id from rl_ctx where k = 'open'), true) = 'open');
select pg_temp.say(6, 'opened: 60,000 letters pass whole; 100,001 are refused', a = 'ok 60000 limit none' and b like 'no%', a || ' / ' || b) from (select pg_temp.send('open', 60000) a, pg_temp.send('open', 100001) b) x;
select pg_temp.say(7, 'opened: 45 in one day pass', a like 'ok%', a) from (select pg_temp.send('open', 20, 45) a) x;
do $t$ declare a jsonb; b jsonb; begin
  perform pg_temp.me('open'); a := public.modification_request_mine(); perform pg_temp.me('other'); b := public.modification_request_mine();
  perform pg_temp.say(8, 'the page is told: no limit for the one, 20 and 2,000 for the other', a -> 'daily_limit' = 'null' and (a ->> 'max_chars')::int = 100000 and (b ->> 'daily_limit')::int = 20 and (b ->> 'max_chars')::int = 2000, (a - 'items')::text || (b - 'items')::text);
end $t$;
select pg_temp.say(9, 'saved requests are the same', (select h from rl_was) = (select md5(coalesce(string_agg(q::text, '|' order by q.id), '')) from modreq.requests q where q.created_by not in (select id from rl_ctx)));
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.open_limits') is null then raise exception 'الملف مش مطبق'; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.modification_request_submit(jsonb)', 'if modreq.used_today(me) >= modreq.daily_limit() then', 'if not modreq.limits_open(me) and modreq.used_today(me) >= modreq.daily_limit() then'),
    ('public.modification_request_submit(jsonb)', 'if length(txt) > 2000 then', 'if length(txt) > 100000 or length(txt) > 2000 and not modreq.limits_open(me) then'),
    ('public.modification_request_submit(jsonb)', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end'),
    ('public.modification_request_mine()', '''daily_limit'', modreq.daily_limit()', '''daily_limit'', case when modreq.limits_open(me) then null else modreq.daily_limit() end, ''max_chars'', case when modreq.limits_open(me) then 100000 else 2000 end')) v(f, a, b) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.b, ''))) / length(x.b) <> 1 then raise exception 'الدالة % مش زي المتوقع', x.f; end if;
    execute replace(d, x.b, x.a);
  end loop;
  if not exists (select 1 from modreq.requests where length(btrim(body)) > 2000) then
    alter table modreq.requests drop constraint requests_body_check;
    alter table modreq.requests add constraint requests_body_check check (length(btrim(body)) between 10 and 2000);
  end if;
end $p$;
drop function modreq.limits_set(uuid, boolean);
drop function modreq.limits_open(uuid);
drop table modreq.open_limits;
notify pgrst, 'reload schema';
-- <<< rollback <<<
select pg_temp.say(10, 'the way back: every function as it was, 2,001 letters refused', not exists (select 1 from rl_defs x full join pg_temp.sigs() y using (sig) where (x.d, x.a) is distinct from (y.d, y.a)) and a like 'no%', a) from (select pg_temp.send('open', 2001) a) x;
select n, chk, ok, detail from rl_out order by n;
rollback;
