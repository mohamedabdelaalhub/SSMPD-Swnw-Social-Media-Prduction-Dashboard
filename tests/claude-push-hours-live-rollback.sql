-- LIVE dry-run of 20261227180000_claude_push_hours. ONE transaction ending in ROLLBACK, run as postgres AFTER 20261227120000 is applied and BEFORE this migration: nothing is kept and nothing is sent.
-- THROWAWAY accounts (@invalid.test) and invented texts only; no real question, account or phone is read out. Output: ONE table, FAILURES FIRST. Expect 26 rows, all PASS, at any hour.
-- While it runs (about a second) the server's sender gets an empty list, and its next round goes on as usual. Real phones are out of the test's sight (removed and put back by the ROLLBACK).
-- tests/claude-push-hours-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint push_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table dry(step text, ok boolean, actual text) on commit drop;
create temp table who(k text primary key, id uuid, u uuid) on commit drop;
create temp table defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'claude\_%');
create function pg_temp.g(p_k text) returns uuid language sql as $f$ select id from who where k = p_k $f$;
create function pg_temp.say(what text, good boolean, more text default null) returns void language sql as $f$ insert into dry values (what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.rpc(p_who text, p_sql text) returns text language plpgsql as $f$
declare v text; home text := current_user; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from who where k = p_who), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', coalesce((select u::text from who where k = p_who), ''), true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then v := 'E: ' || sqlstate || ' ' || sqlerrm; end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.save(p_who text, p_any boolean, p_from text, p_to text, p_own boolean default false, p_own_from text default '09:00', p_own_to text default '23:00') returns text language sql as $f$
  select pg_temp.rpc(p_who, format('select public.claude_push_hours_save(%L, %L, %L, %L, %L, %L)', p_any, p_from, p_to, p_own, p_own_from, p_own_to)) $f$;
-- the window at a time of day in Cairo, and a time of day some minutes from now
create function pg_temp.win(p_own boolean, p_t text) returns int language sql as $f$ select modreq.push_window(p_own, ('2026-12-27 ' || p_t)::timestamp at time zone 'Africa/Cairo') $f$;
create function pg_temp.hm(p_min int) returns text language sql as $f$ select to_char((now() + make_interval(mins => p_min)) at time zone 'Africa/Cairo', 'HH24:MI') $f$;
do $pre$ declare k text; v_u uuid; v_i uuid; begin
  perform pg_advisory_xact_lock(hashtextextended('modreq.push_due', 0));
  foreach k in array array['ana:reception', 'own:super_admin', 'adm:super_admin', 'sup:system_supervisor'] loop
    v_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (v_u, 'authenticated', 'authenticated', 'ph-' || left(v_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (v_u, 'ph-' || left(v_u::text, 8) || '@invalid.test', 'تجربة ' || split_part(k, ':', 1), split_part(k, ':', 2), true) returning id into v_i;
    insert into who values (split_part(k, ':', 1), v_i, v_u);
  end loop;
  perform modreq.set_decider(pg_temp.g('own'));   -- undone with the rest
  delete from modreq.push_devices;                -- undone with the rest
  if (select public_key from modreq.push_config) is null then perform modreq.push_set_key('B' || repeat('A', 86)); end if;
  perform modreq.push_allow(pg_temp.g('ana'), true); perform modreq.push_allow(pg_temp.g('own'), true);
  insert into modreq.push_devices(admin_id, address, p256dh, auth, at) select pg_temp.g(x), 'https://fcm.googleapis.com/fcm/send/dry-run-' || x, 'B' || repeat('A', 86), repeat('A', 22), now() - interval '30 days' from unnest(array['ana', 'own']) x;
end $pre$;
-- what the applied file answers now, every minute of a day, for the team and for the owner
create temp table old_window on commit drop as select o, m, modreq.push_window(o, timestamp '2026-12-27 00:00' at time zone 'Africa/Cairo' + make_interval(mins => m)) w from generate_series(0, 1439) m, unnest(array[true, false]) o;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.push_devices') is null or to_regprocedure('modreq.push_window(boolean, timestamptz)') is null then raise exception 'طبّق 20261227120000 الأول'; end if;
  if to_regclass('modreq.push_hours') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- the setting (one row) and who changed it, both closed ----------
create table modreq.push_hours(
  one boolean primary key default true check (one),
  any_time boolean not null default false,          -- the team
  from_at time not null default '10:00',
  to_at time not null default '23:00',
  own_limited boolean not null default false,       -- the owner's own notifications: false = any time
  own_from time not null default '09:00',
  own_to time not null default '23:00',
  at timestamptz not null default now(),
  check (from_at <> to_at and own_from <> own_to),
  check (greatest(from_at, to_at, own_from, own_to) < time '24:00'));
insert into modreq.push_hours default values;
create table modreq.push_hours_log(
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  admin_id uuid references public.admins(id) on delete set null,
  was jsonb not null,
  became jsonb not null);
alter table modreq.push_hours enable row level security;
alter table modreq.push_hours_log enable row level security;
revoke all on modreq.push_hours, modreq.push_hours_log from public, anon, authenticated, service_role;

-- ---------- the one place that knows the hours ----------
-- how many seconds from p_at a notification may still arrive; 0 = not now (push_due skips him, so the question waits and goes when the hours open).
-- The start is inside, the end is outside. A start after the end passes midnight: 14:00 to 02:00 = from 14:00 until 02:00 of the next day.
create or replace function modreq.push_window(p_own boolean, p_at timestamptz) returns int language sql stable set search_path = pg_catalog as $$
  select case when h.free then 43200
      when case when h.a < h.b then t::time >= h.a and t::time < h.b else t::time >= h.a or t::time < h.b end
        then greatest(60, floor(extract(epoch from (t::date + case when h.a > h.b and t::time >= h.a then 1 else 0 end + h.b) at time zone 'Africa/Cairo' - p_at)))::int
      else 0 end
    from (select p_at at time zone 'Africa/Cairo' t) x,
      (select case when p_own then not s.own_limited else s.any_time end free, case when p_own then s.own_from else s.from_at end a, case when p_own then s.own_to else s.to_at end b from modreq.push_hours s) h $$;

-- ---------- the card in «لوحة التحكم»: the owner's account only (modreq.is_decider(), as in «الأسئلة والقرارات») ----------
create function modreq.push_hours_now() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('any', s.any_time, 'from', to_char(s.from_at, 'HH24:MI'), 'to', to_char(s.to_at, 'HH24:MI'), 'own', s.own_limited, 'own_from', to_char(s.own_from, 'HH24:MI'), 'own_to', to_char(s.own_to, 'HH24:MI')) from modreq.push_hours s $$;
-- null for everybody else: the page then shows nothing
create function public.claude_push_hours() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when modreq.is_decider() then modreq.push_hours_now() end $$;
create function public.claude_push_hours_save(p_any boolean, p_from text, p_to text, p_own boolean, p_own_from text, p_own_to text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare was jsonb; became jsonb; x text;
begin
  if modreq.is_decider() is not true then raise exception 'مواعيد الإشعارات بتتغيّر من حساب المالك بس' using errcode = '42501'; end if;
  if p_any is null or p_own is null then raise exception 'الاختيار ناقص. اقفل النافذة وافتحها تاني.' using errcode = '22023'; end if;
  foreach x in array array[p_from, p_to, p_own_from, p_own_to] loop
    if coalesce(x, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'اكتب الوقت «من» و«إلى»' using errcode = '22023'; end if;
  end loop;
  if p_from = p_to or p_own_from = p_own_to then raise exception 'وقت البداية والنهاية زي بعض. غيّر واحد منهم، أو اختار «في أي وقت».' using errcode = '22023'; end if;
  perform 1 from modreq.push_hours for update;   -- two saves at once: one after the other, each with its own line
  was := modreq.push_hours_now();
  update modreq.push_hours set any_time = p_any, from_at = p_from::time, to_at = p_to::time, own_limited = p_own, own_from = p_own_from::time, own_to = p_own_to::time, at = now();
  became := modreq.push_hours_now();
  if became is distinct from was then insert into modreq.push_hours_log(admin_id, was, became) values (public.my_admin_id(), was, became); end if;
  return became;
end $$;

-- the two lists below cover every function of this file:
-- grant-decision: modreq.push_window
-- grant-decision: modreq.push_hours_now
-- grant-decision: public.claude_push_hours
-- grant-decision: public.claude_push_hours_save
revoke all on function modreq.push_window(boolean, timestamptz), modreq.push_hours_now() from public, anon, authenticated, service_role;
revoke all on function public.claude_push_hours(), public.claude_push_hours_save(boolean, text, text, boolean, text, text) from public, anon, service_role;
grant execute on function public.claude_push_hours(), public.claude_push_hours_save(boolean, text, text, boolean, text, text) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare t text; l text; j jsonb; n int; i1 uuid; q1 bigint; begin
-- ---------- closed; the same as today until he changes it ----------
  select string_agg(c.relname, ', ') into t from pg_class c join pg_namespace s on s.oid = c.relnamespace where s.nspname = 'modreq' and c.relname in ('push_hours', 'push_hours_log')
    and (not c.relrowsecurity or has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') or has_table_privilege('anon', c.oid, 'select,insert,update,delete') or has_table_privilege('service_role', c.oid, 'select,insert,update,delete'));
  perform pg_temp.say('the two tables are closed to every client role', t is null, t);
  perform pg_temp.say('the two functions of the card: signed-in accounts only', (select count(*) from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname in ('claude_push_hours', 'claude_push_hours_save')
    and has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('service_role', p.oid, 'execute')) = 2);
  perform pg_temp.say('the inner functions: no client role runs them', not has_function_privilege('authenticated', 'modreq.push_window(boolean, timestamptz)', 'execute') and not has_function_privilege('authenticated', 'modreq.push_hours_now()', 'execute')
    and not has_function_privilege('anon', 'modreq.push_hours_now()', 'execute') and not has_function_privilege('service_role', 'modreq.push_hours_now()', 'execute'));
  perform pg_temp.say('the read-only wall is on both tables', to_regprocedure('public.ro_wall_attach()') is null or (select count(*) from pg_trigger g where g.tgname = '_ro_wall' and g.tgrelid in ('modreq.push_hours'::regclass, 'modreq.push_hours_log'::regclass)) = 2);
  select string_agg(b.sig, ', ') into t from defs b left join pg_proc p on p.oid = to_regprocedure(b.sig) where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.d;
  perform pg_temp.say('only push_window changed', t = 'modreq.push_window(boolean,timestamp with time zone)', t);
  select count(*) into n from old_window x where x.w is distinct from modreq.push_window(x.o, timestamp '2026-12-27 00:00' at time zone 'Africa/Cairo' + make_interval(mins => x.m));
  perform pg_temp.say('nothing edited yet: the same answer as today, every minute of the day', n = 0 and (select count(*) from old_window) = 2880, n::text);
-- ---------- who ----------
  l := pg_temp.rpc('own', 'select public.claude_push_hours()');
  perform pg_temp.say('the owner reads the hours', l::jsonb = '{"any":false,"from":"10:00","to":"23:00","own":false,"own_from":"09:00","own_to":"23:00"}', l);
  select string_agg(x || '=' || coalesce(pg_temp.rpc(x, 'select public.claude_push_hours()'), 'null'), ' ') into l from unnest(array['ana', 'adm', 'sup']) x;
  perform pg_temp.say('staff, another super admin and the supervisor get nothing', l = 'ana=null adm=null sup=null', l);
  foreach t in array array['ana', 'adm', 'sup', 'nobody'] loop
    l := pg_temp.save(t, true, '10:00', '23:00'); perform pg_temp.say('can not change them: ' || t, l like 'E: 42501%', l);
  end loop;
-- ---------- what is refused ----------
  l := pg_temp.save('own', false, '10:00', '10:00'); perform pg_temp.say('the start equal to the end is refused', l like 'E: 22023 وقت البداية%', l);
  l := pg_temp.save('own', false, '10:00', '23:00', true, '08:00', '08:00'); perform pg_temp.say('and for his own hours', l like 'E: 22023 وقت البداية%', l);
  select string_agg(x, ' | ') into t from unnest(array['', '24:00', '9:00', '10:60', '10:00:30', 'abc', E'10:00\n']) x where pg_temp.save('own', false, x, '23:00') not like 'E: 22023 اكتب الوقت%';
  perform pg_temp.say('a time that is not a time is refused', t is null and pg_temp.save('own', false, null, '23:00') like 'E: 22023 اكتب الوقت%' and pg_temp.save('own', null, '10:00', '23:00') like 'E: 22023 الاختيار%', t);
  perform pg_temp.say('nothing refused was written', (select count(*) from modreq.push_hours_log) = 0 and modreq.push_hours_now() ->> 'from' = '10:00');
-- ---------- the hours ----------
  l := pg_temp.save('own', false, '12:30', '18:15');
  perform pg_temp.say('changed hours: from inside, to outside', pg_temp.win(false, '12:29:59') = 0 and pg_temp.win(false, '12:30') = 20700 and pg_temp.win(false, '18:14:59') = 60 and pg_temp.win(false, '18:15') = 0 and pg_temp.win(true, '03:00') = 43200, l);
  l := pg_temp.save('own', false, '14:00', '02:00');
  perform pg_temp.say('past midnight: 14:00 to 02:00 of the next day', pg_temp.win(false, '13:59:59') = 0 and pg_temp.win(false, '14:00') = 43200 and pg_temp.win(false, '23:00') = 10800 and pg_temp.win(false, '00:00') = 7200 and pg_temp.win(false, '01:59:59') = 60 and pg_temp.win(false, '02:00') = 0, l);
  l := pg_temp.save('own', false, '16:00', '00:00');
  perform pg_temp.say('until midnight itself', pg_temp.win(false, '23:00') = 3600 and pg_temp.win(false, '00:00') = 0 and pg_temp.win(false, '15:59') = 0, l);
  l := pg_temp.save('own', true, '16:00', '00:00');
  perform pg_temp.say('«في أي وقت»: every hour, and the times are kept', pg_temp.win(false, '03:00') = 43200 and l::jsonb ->> 'from' = '16:00', l);
  l := pg_temp.save('own', true, '16:00', '00:00', true, '09:00', '22:00');
  perform pg_temp.say('his own switch: only his own hours', pg_temp.win(true, '08:59') = 0 and pg_temp.win(true, '21:00') = 3600 and pg_temp.win(true, '22:00') = 0 and pg_temp.win(false, '03:00') = 43200, l);
-- ---------- who changed what, and when ----------
  l := pg_temp.save('own', true, '16:00', '00:00', true, '09:00', '22:00');
  select count(*) into n from modreq.push_hours_log;
  perform pg_temp.say('one line for each change, none for a save that changes nothing', n = 5 and not exists (select 1 from modreq.push_hours_log where admin_id is distinct from pg_temp.g('own') or at is null), n::text);
  perform pg_temp.say('the line has before and after', (select x.was ->> 'from' = '10:00' and x.became ->> 'from' = '12:30' and x.became ->> 'to' = '18:15' from modreq.push_hours_log x order by x.id limit 1));
-- ---------- a question outside the hours waits, and goes when they open ----------
  perform pg_temp.save('own', false, pg_temp.hm(120), pg_temp.hm(240));
  q1 := modreq.ask(pg_temp.g('ana'), 'سؤال تجربة سري'); update modreq.questions set created_at = now() - interval '5 minutes' where number = q1 returning id into i1;
  l := modreq.push_due()::text; perform pg_temp.say('outside the hours: nothing is sent and nothing is written as told', not l like '%dry-run-ana%' and not exists (select 1 from modreq.push_told where admin_id = pg_temp.g('ana')), l);
  perform pg_temp.save('own', false, pg_temp.hm(-60), pg_temp.hm(60));
  select x into j from jsonb_array_elements(modreq.push_due()) x where x ->> 'address' like '%dry-run-ana';
  perform pg_temp.say('the hours open: the same question goes, once', j ->> 'q' = i1::text and (j ->> 'life')::int between 60 and 3600 and not modreq.push_due()::text like '%dry-run-ana%', j ->> 'life');
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.push_hours') is null then raise exception 'الملف ده مش مطبق'; end if; end $$;
create or replace function modreq.push_window(p_own boolean, p_at timestamptz) returns int language sql stable set search_path = pg_catalog as $$
  select case when p_own then 43200 when t::time < time '10:00' or t::time >= time '23:00' then 0 else greatest(60, floor(extract(epoch from t::date + time '23:00' - t)))::int end
    from (select p_at at time zone 'Africa/Cairo' t) x $$;
drop function public.claude_push_hours_save(boolean, text, text, boolean, text, text), public.claude_push_hours(), modreq.push_hours_now();
drop table modreq.push_hours_log, modreq.push_hours;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry select 'after the rollback file: the same functions with the same rights, and no table left', not exists (select 1 from defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'claude\_%')) c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a)
  and to_regclass('modreq.push_hours') is null and to_regclass('modreq.push_hours_log') is null, null;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok, step;
rollback;
