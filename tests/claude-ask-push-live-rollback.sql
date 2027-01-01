-- LIVE dry-run of 20261227120000_claude_ask_push. ONE transaction ending in ROLLBACK, run as postgres BEFORE the migration: nothing is kept and nothing is sent.
-- THROWAWAY accounts (@invalid.test) and invented texts only; no real question, account or device is read out. Output: ONE table, FAILURES FIRST. Expect 30 rows, all PASS.
-- tests/claude-ask-push-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint push_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table dry(step text, ok boolean, actual text) on commit drop;
create temp table who(k text primary key, id uuid, u uuid) on commit drop;
create temp table defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname = 'personal_home_inbox');
create function pg_temp.g(p_k text) returns uuid language sql as $f$ select id from who where k = p_k $f$;
create function pg_temp.say(what text, good boolean, more text default null) returns void language sql as $f$ insert into dry values (what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.rpc(p_who text, p_sql text) returns text language plpgsql as $f$
declare v text; home text := current_user; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from who where k = p_who), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (select u::text from who where k = p_who), true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then v := 'E: ' || sqlstate || ' ' || sqlerrm; end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.us(p_sql text) returns text language plpgsql as $f$ declare v text; begin execute p_sql into v; return v; exception when others then return 'E: ' || sqlerrm; end $f$;
create function pg_temp.addr(p text) returns text language sql as $f$ select 'https://fcm.googleapis.com/fcm/send/dry-run-' || p $f$;
create function pg_temp.save(p_who text, p_dev text) returns text language sql as $f$ select pg_temp.rpc(p_who, format('select public.claude_push_save(%L, %L, %L)', pg_temp.addr(p_dev), 'B' || repeat('A', 86), repeat('A', 22))) $f$;
do $pre$ declare k text; v_u uuid; v_i uuid; begin
  foreach k in array array['ana:reception', 'ben:accountant', 'own:super_admin', 'sup:system_supervisor'] loop
    v_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (v_u, 'authenticated', 'authenticated', 'pu-' || left(v_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (v_u, 'pu-' || left(v_u::text, 8) || '@invalid.test', 'تجربة ' || split_part(k, ':', 1), split_part(k, ':', 2), true) returning id into v_i;
    insert into who values (split_part(k, ':', 1), v_i, v_u);
  end loop;
  perform modreq.set_decider(pg_temp.g('own'));   -- undone with the rest
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.item_people') is null or to_regprocedure('modreq.ask_inbox_merge(jsonb)') is null or to_regprocedure('modreq.decider_id()') is null then raise exception 'طبّق 20261226130000 الأول'; end if;
  if to_regclass('modreq.push_devices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- tables, all closed ----------
create function modreq.push_address_ok(p text) returns boolean language sql immutable set search_path = pg_catalog as $$
  select coalesce(length(p) <= 1000 and p ~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]{1,40}\.notify\.windows\.com)/[A-Za-z0-9._~:/?=&%+,;-]{8,}$', false) $$;
create table modreq.push_config(
  one boolean primary key default true check (one),
  public_key text check (public_key ~ '^B[A-Za-z0-9_-]{86}$'),
  everyone boolean not null default false,
  at timestamptz not null default now());
insert into modreq.push_config default values;
create table modreq.push_accounts(admin_id uuid primary key references public.admins(id) on delete cascade, at timestamptz not null default now());
create table modreq.push_devices(
  id bigint generated always as identity primary key,
  admin_id uuid not null references public.admins(id) on delete cascade,
  address text not null unique check (modreq.push_address_ok(address)),
  p256dh text not null check (p256dh ~ '^B[A-Za-z0-9_-]{86}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{22}$'),
  at timestamptz not null default now());
create index push_devices_person on modreq.push_devices(admin_id);
-- when the dashboard was last open in front of him with a question waiting in it
create table modreq.push_open(admin_id uuid primary key references public.admins(id) on delete cascade, at timestamptz not null default now());
create table modreq.push_told(
  admin_id uuid not null references public.admins(id) on delete cascade,
  key text not null,
  how text not null check (how in ('phone', 'dashboard')),
  at timestamptz not null default now(),
  primary key (admin_id, key));
create table modreq.push_sends(
  id bigint generated always as identity primary key,
  admin_id uuid not null references public.admins(id) on delete cascade,
  device_id bigint not null,   -- no reference: the device may be gone
  at timestamptz not null default now(),
  code int,                    -- the push service's answer; 0 = no answer; null = the script never came back
  done_at timestamptz);
alter table modreq.push_config enable row level security;
alter table modreq.push_accounts enable row level security;
alter table modreq.push_devices enable row level security;
alter table modreq.push_open enable row level security;
alter table modreq.push_told enable row level security;
alter table modreq.push_sends enable row level security;
revoke all on modreq.push_config, modreq.push_accounts, modreq.push_devices, modreq.push_open, modreq.push_told, modreq.push_sends from public, anon, authenticated, service_role;

-- ---------- our side: the database owner only ----------
create function modreq.push_allow(p_admin uuid, p_on boolean) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_on is not true then delete from modreq.push_accounts where admin_id = p_admin; return 'off'; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and a.user_id is not null and a.role <> 'ai_assistant') then raise exception 'الحساب ده مش موجود أو موقوف'; end if;
  insert into modreq.push_accounts(admin_id) values (p_admin) on conflict do nothing; return 'on';
end $$;
create function modreq.push_everyone(p_on boolean) returns text language sql security definer set search_path = pg_catalog, public as $$
  update modreq.push_config set everyone = p_on is true, at = now() returning case when everyone then 'everyone' else 'named accounts only' end $$;
-- a new key makes every old subscription useless: they are removed, and each phone subscribes again when the dashboard is next opened on it
create function modreq.push_set_key(p_public text) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from modreq.push_config where public_key is not distinct from p_public) then return 'same'; end if;
  update modreq.push_config set public_key = p_public, at = now(); delete from modreq.push_devices; return 'ok';
end $$;
create function modreq.push_allowed(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a, modreq.push_config c where a.id = p_admin and a.active and a.user_id is not null and a.role <> 'ai_assistant' and c.public_key is not null
    and (c.everyone or exists (select 1 from modreq.push_accounts x where x.admin_id = a.id))) $$;

-- how many seconds from p_at a notification may still arrive; 0 = not now. The team: 10:00 to 23:00 Cairo, and a phone that was off does not ring after 23:00. The owner: any time.
create function modreq.push_window(p_own boolean, p_at timestamptz) returns int language sql stable set search_path = pg_catalog as $$
  select case when p_own then 43200 when t::time < time '10:00' or t::time >= time '23:00' then 0 else greatest(60, floor(extract(epoch from t::date + time '23:00' - t)))::int end
    from (select p_at at time zone 'Africa/Cairo' t) x $$;

-- the bell's own reminders of one person, worked out by the bell itself (no second copy of its rules). What he read in the bell is not repeated on the phone.
create function modreq.push_reminders(p_admin uuid) returns table(key text, at timestamptz, question uuid) language plpgsql security definer set search_path = pg_catalog, public as $$
declare u text; j jsonb; was_sub text := coalesce(current_setting('request.jwt.claim.sub', true), ''); was_all text := coalesce(current_setting('request.jwt.claims', true), '');
begin
  select a.user_id::text into u from public.admins a where a.id = p_admin and a.active; if u is null then return; end if;
  perform set_config('request.jwt.claim.sub', u, true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  if public.my_admin_id() = p_admin then j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); end if;
  perform set_config('request.jwt.claim.sub', was_sub, true); perform set_config('request.jwt.claims', was_all, true);
  return query select n ->> 'key', (n ->> 'at')::timestamptz, case when n ->> 'type' = 'claude_ask' then (n ->> 'id')::uuid end from jsonb_array_elements(j -> 'notices') n
    where (n ->> 'key' like 'claude\_ask:%' or n ->> 'key' like 'claude\_decisions:%') and not (n ->> 'read')::boolean;
end $$;

-- waiting for this person's first answer (or for a new one after «اسأل تاني»)
create function modreq.push_waits(q modreq.questions) returns boolean language sql immutable set search_path = pg_catalog as $$
  select q.status = 'new' and not q.search_only and (q.answered_at is null or q.answered_at < q.reasked_at) is true $$;

-- what to send now, one entry per device; written down as told before it is returned
create function modreq.push_due() returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p record; own boolean; life int; seen timestamptz; here text[]; due text[]; qs uuid[]; n int; dev record; s bigint; r jsonb := '[]'; mine jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('modreq.push_due', 0)) then return r; end if;
  delete from modreq.push_sends x where x.at < now() - interval '60 days';
  for p in select v.admin_id, min(v.at) since from modreq.push_devices v where modreq.push_allowed(v.admin_id) group by 1 order by 1 loop
    own := p.admin_id is not distinct from modreq.decider_id(); life := modreq.push_window(own, now()); continue when life = 0;
    begin
      mine := '[]'; seen := (select x.at from modreq.push_open x where x.admin_id = p.admin_id);
      select array_agg(x.key) filter (where x.here), array_agg(x.key) filter (where not x.here), array_agg(distinct x.question) filter (where not x.here and x.question is not null) into here, due, qs from (
          -- asked after this phone was switched on, and 40 seconds ago: an open dashboard has had the time to say that it showed it
          select 'asked:' || q.id || coalesce(':' || extract(epoch from q.reasked_at)::bigint, '') key, q.id question, q.seen_at is not null or coalesce(seen >= a.at, false) here
            from modreq.questions q cross join lateral (select coalesce(q.reasked_at, q.created_at) at) a
            where q.admin_id = p.admin_id and modreq.push_waits(q) and a.at >= p.since and a.at <= now() - interval '40 seconds'
          union all
          select 'reminder:' || m.key, m.question, coalesce(seen > now() - interval '90 seconds', false) from modreq.push_reminders(case when own or exists (select 1 from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q)) then p.admin_id end) m where m.at >= p.since) x
        where not exists (select 1 from modreq.push_told t where t.admin_id = p.admin_id and t.key = x.key);
      insert into modreq.push_told(admin_id, key, how) select p.admin_id, k, 'dashboard' from unnest(here) k union all select p.admin_id, k, 'phone' from unnest(due) k;
      if due is not null then
        -- the number: the questions waiting for him now; the owner's morning line alone also counts what waits for his approval, as the line itself does
        select count(*) into n from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q);
        if qs is null then select count(*) into n from modreq.questions q where q.finished_at is null and modreq.q_state(q) in ('me', 'ok'); end if;
        for dev in select * from modreq.push_devices v where v.admin_id = p.admin_id order by v.id loop
          insert into modreq.push_sends(admin_id, device_id) values (p.admin_id, dev.id) returning id into s;
          mine := mine || jsonb_build_object('id', s, 'address', dev.address, 'p256dh', dev.p256dh, 'auth', dev.auth, 'life', life,
            'n', greatest(n, 1), 'q', case when cardinality(qs) = 1 then qs[1] end, 'd', qs is null);
        end loop;
      end if;
      r := r || mine;
    exception when others then raise warning 'push_due: one person skipped (%)', sqlstate;   -- the others still get theirs; nothing of his was written
    end;
  end loop;
  return r;
end $$;
-- 404 / 410: the push service says this device is gone
create function modreq.push_result(p_id bigint, p_code int) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
declare dev bigint;
begin
  update modreq.push_sends set code = p_code, done_at = now() where id = p_id and done_at is null returning device_id into dev;
  if dev is null then return 'unknown'; end if;
  if p_code in (404, 410) then delete from modreq.push_devices where id = dev; return 'removed'; end if;
  return 'ok';
end $$;

-- ---------- the person, on his own phone ----------
create function public.claude_push_state(p_address text default null) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.my_admin_id() is null or public.ro_is_sup_user() or not modreq.push_allowed(public.my_admin_id()) then '{"allowed":false}'::jsonb
    else jsonb_build_object('allowed', true, 'key', (select c.public_key from modreq.push_config c), 'on', exists (select 1 from modreq.push_devices v where v.address = p_address and v.admin_id = public.my_admin_id()),
      'phones', (select count(*) from modreq.push_devices v where v.admin_id = public.my_admin_id())) end $$;
create function public.claude_push_save(p_address text, p_p256dh text, p_auth text) returns boolean language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); was modreq.push_devices%rowtype;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if public.ro_is_sup_user() or not modreq.push_allowed(me) then raise exception 'إشعارات الموبايل لسه مش مفتوحة لحسابك' using errcode = '42501'; end if;
  if not modreq.push_address_ok(p_address) or coalesce(p_p256dh, '') !~ '^B[A-Za-z0-9_-]{86}$' or coalesce(p_auth, '') !~ '^[A-Za-z0-9_-]{22}$' then raise exception 'المتصفح ده مش مدعوم. جرّب Chrome على الأندرويد أو Safari على الآيفون.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.push:' || me::text, 0));
  select * into was from modreq.push_devices where address = p_address for update;
  if found and was.admin_id = me then update modreq.push_devices set p256dh = p_p256dh, auth = p_auth where id = was.id; return true; end if;
  if found then   -- the same phone, another person before: only the phone itself knows both secrets
    if (was.p256dh, was.auth) is distinct from (p_p256dh, p_auth) then raise exception 'ما قدرناش نفعّل الإشعارات. جرّب تاني.' using errcode = '42501'; end if;
    delete from modreq.push_devices where id = was.id;
  end if;
  insert into modreq.push_devices(admin_id, address, p256dh, auth) values (me, p_address, p_p256dh, p_auth);
  delete from modreq.push_devices where id in (select v.id from modreq.push_devices v where v.admin_id = me order by v.id desc offset 6);   -- old phones
  return true;
end $$;
create function public.claude_push_remove(p_address text) returns boolean language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  delete from modreq.push_devices where address = p_address and admin_id = public.my_admin_id(); return found;
end $$;
-- the page, while he sees it and a question waits in it: no notification is needed. Nothing is written for a person without a phone here.
create function public.claude_push_here() returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into modreq.push_open as o (admin_id) select public.my_admin_id() where exists (select 1 from modreq.push_devices v where v.admin_id = public.my_admin_id()) and not public.ro_is_sup_user()
    on conflict (admin_id) do update set at = now() $$;

-- the two lists below cover every function of this file:
-- grant-decision: modreq.push_address_ok
-- grant-decision: modreq.push_allow
-- grant-decision: modreq.push_everyone
-- grant-decision: modreq.push_set_key
-- grant-decision: modreq.push_allowed
-- grant-decision: modreq.push_window
-- grant-decision: modreq.push_reminders
-- grant-decision: modreq.push_waits
-- grant-decision: modreq.push_due
-- grant-decision: modreq.push_result
-- grant-decision: public.claude_push_state
-- grant-decision: public.claude_push_save
-- grant-decision: public.claude_push_remove
-- grant-decision: public.claude_push_here
revoke all on function modreq.push_address_ok(text), modreq.push_allow(uuid, boolean), modreq.push_everyone(boolean), modreq.push_set_key(text), modreq.push_allowed(uuid), modreq.push_window(boolean, timestamptz),
  modreq.push_reminders(uuid), modreq.push_waits(modreq.questions), modreq.push_due(), modreq.push_result(bigint, int) from public, anon, authenticated, service_role;
revoke all on function public.claude_push_state(text), public.claude_push_save(text, text, text), public.claude_push_remove(text), public.claude_push_here() from public, anon, service_role;
grant execute on function public.claude_push_state(text), public.claude_push_save(text, text, text), public.claude_push_remove(text), public.claude_push_here() to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- ---------- closed, and off for everyone ----------
do $do$ declare t text; j jsonb; l text; q1 bigint; i1 uuid; begin
  select string_agg(c.relname, ', ') into t from pg_class c join pg_namespace s on s.oid = c.relnamespace where s.nspname = 'modreq' and c.relname like 'push\_%' and c.relkind = 'r'
    and (not c.relrowsecurity or has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') or has_table_privilege('anon', c.oid, 'select,insert,update,delete') or has_table_privilege('service_role', c.oid, 'select,insert,update,delete'));
  perform pg_temp.say('the six tables are closed to every client role', t is null and (select count(*) from pg_class c join pg_namespace s on s.oid = c.relnamespace where s.nspname = 'modreq' and c.relname like 'push\_%' and c.relkind = 'r') = 6, t);
  select string_agg(p.proname, ', ') into t from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' and p.proname like 'push\_%' and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('service_role', p.oid, 'execute'));
  perform pg_temp.say('our side''s functions: no client role runs them', t is null, t);
  select string_agg(p.proname, ', ') into t from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname like 'claude\_push\_%' and (not has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'));
  perform pg_temp.say('the person''s four functions: signed-in accounts only', t is null and (select count(*) from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and p.proname like 'claude\_push\_%') = 4, t);
  perform pg_temp.say('the read-only wall is on the new tables', to_regprocedure('public.ro_wall_attach()') is null or (select count(*) from pg_trigger g join pg_class c on c.oid = g.tgrelid join pg_namespace s on s.oid = c.relnamespace where s.nspname = 'modreq' and c.relname like 'push\_%' and g.tgname = '_ro_wall') = 6,
    (select count(*)::text from pg_trigger g join pg_class c on c.oid = g.tgrelid join pg_namespace s on s.oid = c.relnamespace where s.nspname = 'modreq' and c.relname like 'push\_%' and not g.tgisinternal));
  perform pg_temp.say('no existing function changed', not exists (select 1 from defs b left join pg_proc p on p.oid = to_regprocedure(b.sig) where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.d));
  perform modreq.push_allow(pg_temp.g('ana'), true);
  perform pg_temp.say('a named account without a key: still off', pg_temp.rpc('ana', 'select public.claude_push_state()')::jsonb = '{"allowed":false}');
  perform modreq.push_allow(pg_temp.g('ana'), false); perform modreq.push_set_key('B' || repeat('A', 86));   -- not a real key
  perform pg_temp.say('a key without a named account: off for everyone', pg_temp.rpc('ana', 'select public.claude_push_state()')::jsonb = '{"allowed":false}' and pg_temp.rpc('own', 'select public.claude_push_state()')::jsonb = '{"allowed":false}');
  l := pg_temp.save('ana', 'x'); perform pg_temp.say('an account that is not named can not subscribe', l like 'E: 42501%', l);
  perform modreq.push_allow(pg_temp.g('ana'), true); perform modreq.push_allow(pg_temp.g('own'), true);
  j := pg_temp.rpc('ana', 'select public.claude_push_state()'); perform pg_temp.say('named: allowed, with the public key', j ->> 'allowed' = 'true' and length(j ->> 'key') = 87 and j ->> 'on' = 'false');
  perform modreq.push_allow(pg_temp.g('sup'), true); l := pg_temp.save('sup', 's'); perform pg_temp.say('the read-only supervisor can not subscribe', l like 'E: 42501%', l);
-- ---------- the address ----------
  select string_agg(x, ' | ') into t from unnest(array['http://fcm.googleapis.com/fcm/send/12345678', 'https://127.0.0.1/fcm/send/12345678', 'https://localhost/12345678', 'https://fcm.googleapis.com:8443/fcm/send/12345678', 'https://fcm.googleapis.com@10.0.0.1/12345678',
    'https://fcm.googleapis.com.invalid.test/12345678', 'https://a.b.notify.windows.com/12345678', 'https://xfcm.googleapis.com/12345678', 'https://web.push.apple.com/../12345678 x', E'https://web.push.apple.com/12345678\nhttp://10.0.0.1/']) x where modreq.push_address_ok(x);
  perform pg_temp.say('an address that is not a push service is refused', t is null and not modreq.push_address_ok(null), t);
  select string_agg(x, ' | ') into t from unnest(array['https://fcm.googleapis.com/fcm/send/abc:DEF_123-x', 'https://updates.push.services.mozilla.com/wpush/v2/gAAAA_-', 'https://web.push.apple.com/QABCDEFGH', 'https://wns2-par02p.notify.windows.com/w/?token=BQYAAAB%2f']) x where not modreq.push_address_ok(x);
  perform pg_temp.say('the four known push services are accepted', t is null, t);
-- ---------- one device, its own person ----------
  l := pg_temp.save('ana', 'a1'); perform pg_temp.say('the phone is saved, once', l = 'true' and pg_temp.save('ana', 'a1') = 'true' and (select count(*) from modreq.push_devices where admin_id = pg_temp.g('ana')) = 1, l);
  perform modreq.push_allow(pg_temp.g('ben'), true);
  l := pg_temp.rpc('ben', format('select public.claude_push_remove(%L)', pg_temp.addr('a1'))); perform pg_temp.say('another person can not remove it', l = 'false' and exists (select 1 from modreq.push_devices where address = pg_temp.addr('a1')), l);
  l := pg_temp.rpc('ben', format('select public.claude_push_save(%L, %L, %L)', pg_temp.addr('a1'), 'B' || repeat('C', 86), repeat('A', 22))); perform pg_temp.say('nor take it with another key', l like 'E: 42501%', l);
  perform pg_temp.save('own', 'o1');
-- ---------- the times ----------
  perform pg_temp.say('the team: 10:00 to 23:00 Cairo', modreq.push_window(false, timestamp '2026-12-27 09:59:59' at time zone 'Africa/Cairo') = 0 and modreq.push_window(false, timestamp '2026-12-27 10:00' at time zone 'Africa/Cairo') = 46800
    and modreq.push_window(false, timestamp '2026-12-27 22:59:59' at time zone 'Africa/Cairo') = 60 and modreq.push_window(false, timestamp '2026-12-27 23:00' at time zone 'Africa/Cairo') = 0 and modreq.push_window(false, timestamp '2026-12-27 03:00' at time zone 'Africa/Cairo') = 0);
  perform pg_temp.say('the owner: any time', modreq.push_window(true, timestamp '2026-12-27 03:00' at time zone 'Africa/Cairo') > 0);
-- ---------- what is sent (for the owner, so that this file gives the same result at any hour) ----------
  update modreq.push_devices set at = now() - interval '30 days';
  -- the invented owner may have the bell's morning line for real answers waiting now: it is told first, so what follows is only the invented question
  perform modreq.push_due();
  q1 := modreq.ask(pg_temp.g('own'), 'سؤال تجربة سري'); select id into i1 from modreq.questions where number = q1;
  l := modreq.push_due()::text; perform pg_temp.say('asked just now: the open dashboard gets its 40 seconds', l = '[]', l);
  update modreq.questions set created_at = now() - interval '5 minutes' where id = i1;
  j := modreq.push_due(); perform pg_temp.say('one entry for his one phone, with the question to open', jsonb_array_length(j) = 1 and j -> 0 ->> 'q' = i1::text and j -> 0 ->> 'n' = '1' and j -> 0 ->> 'd' = 'false', left(j -> 0 ->> 'n', 20));
  perform pg_temp.say('nothing of the question or the person travels', j::text not like '%سؤال%' and j::text not like '%تجربة%' and (select string_agg(k, ',' order by k) from jsonb_object_keys(j -> 0) k) = 'address,auth,d,id,life,n,p256dh,q');
  l := modreq.push_due()::text; perform pg_temp.say('never twice', l = '[]', l);
  l := modreq.push_result((j -> 0 ->> 'id')::bigint, 500); perform pg_temp.say('a failed send is written down; the question stays as it was', l = 'ok' and (select status from modreq.questions where id = i1) = 'new' and modreq.push_due() = '[]', l);
  q1 := modreq.ask(pg_temp.g('own'), 'سؤال تجربة تاني'); update modreq.questions set created_at = now() - interval '5 minutes' where number = q1;
  j := modreq.push_due(); perform pg_temp.say('a second question: one notification with the number 2', jsonb_array_length(j) = 1 and j -> 0 ->> 'n' = '2', j -> 0 ->> 'n');
  q1 := modreq.ask(pg_temp.g('own'), 'سؤال تجربة تالت'); update modreq.questions set created_at = now() - interval '5 minutes' where number = q1; perform pg_temp.rpc('own', 'select public.claude_push_here()');
  l := modreq.push_due()::text; perform pg_temp.say('the dashboard is open in front of him: no notification', l = '[]' and exists (select 1 from modreq.push_told where admin_id = pg_temp.g('own') and how = 'dashboard'), l);
  -- the team's reminder = the bell's
  q1 := modreq.ask(pg_temp.g('ana'), 'سؤال تجربة للتذكير'); update modreq.questions set created_at = now() - interval '9 hours', remind_at = now() - interval '1 minute' where number = q1 returning id into i1;
  perform pg_temp.say('the reminder is the bell''s own line', (select count(*) from modreq.push_reminders(pg_temp.g('ana')) m where m.question = i1 and m.key = 'claude_ask:' || i1) = 1 and coalesce(current_setting('request.jwt.claim.sub', true), '') = '');
  insert into public.personal_notice_reads(admin_id, notice_key) values (pg_temp.g('ana'), 'claude_ask:' || i1);
  perform pg_temp.say('read in the bell: not repeated on the phone', not exists (select 1 from modreq.push_reminders(pg_temp.g('ana'))));
  j := modreq.push_due(); perform pg_temp.say('the team now: sent inside the window, waiting outside it', jsonb_array_length(j) = (modreq.push_window(false, now()) > 0)::int, jsonb_array_length(j)::text);
-- ---------- gone ----------
  insert into modreq.push_sends(admin_id, device_id) select admin_id, id from modreq.push_devices where address = pg_temp.addr('o1');
  l := modreq.push_result((select max(id) from modreq.push_sends), 410); perform pg_temp.say('410: the device is removed', l = 'removed' and not exists (select 1 from modreq.push_devices where address = pg_temp.addr('o1')), l);
  l := pg_temp.rpc('ana', format('select public.claude_push_remove(%L)', pg_temp.addr('a1'))); perform pg_temp.say('signing out removes his own device', l = 'true' and not exists (select 1 from modreq.push_devices), l);
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.push_devices') is null then raise exception 'الملف ده مش مطبق'; end if; end $$;
drop function public.claude_push_state(text), public.claude_push_save(text, text, text), public.claude_push_remove(text), public.claude_push_here(), modreq.push_result(bigint, int), modreq.push_due(),
  modreq.push_waits(modreq.questions), modreq.push_reminders(uuid), modreq.push_window(boolean, timestamptz), modreq.push_allowed(uuid), modreq.push_set_key(text), modreq.push_everyone(boolean), modreq.push_allow(uuid, boolean);
drop table modreq.push_sends, modreq.push_told, modreq.push_open, modreq.push_devices, modreq.push_accounts, modreq.push_config;
drop function modreq.push_address_ok(text);
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry select 'after the rollback file: the same functions with the same rights, and no table left', not exists (select 1 from defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname = 'personal_home_inbox')) c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a)
  and to_regclass('modreq.push_devices') is null and to_regclass('modreq.push_told') is null, null;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok, step;
rollback;
