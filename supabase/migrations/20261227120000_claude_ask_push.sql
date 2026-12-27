-- «إشعار على الموبايل» for «كلود بيسألك» (owner approved the sample and its 9 points, 2026-12-26): the phone of the person asked shows a web-push notification.
--   * OFF for everyone until our side names an account: modreq.push_allow(admin, true); modreq.push_everyone(true) later. Without a public key nothing is on.
--   * Asking and answering are not touched: no trigger, and no existing function is changed. A small script on the server (server/ask-push) asks modreq.push_due()
--     what to send now, sends it, and tells modreq.push_result(). A script that is stopped or fails can not stop or delay a question.
--   * What travels: a number, the question's id and a flag. Never its words, a name or an amount; the fixed text is written in the phone's service worker.
--   * The reminder is the bell's own: push_reminders() reads modreq.ask_inbox_merge() as that person and takes what it says is due (team: 4 working hours · owner: 9:00).
--   * Never twice: a line of push_told is written BEFORE anything is handed to the script.
--   * One row per device, written and removed only by its own person. Its address must be a known push service (https, no port, no user), because the server calls it.
--     The private key is not here: it lives in a file on the server only.
-- Rollback: supabase/rollbacks/20261227120000_claude_ask_push.rollback.sql · Live dry-run: tests/claude-ask-push-live-rollback.sql
begin;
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
commit;
