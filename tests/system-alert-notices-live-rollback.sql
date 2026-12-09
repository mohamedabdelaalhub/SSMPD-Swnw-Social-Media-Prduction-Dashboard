-- Live dry-run of 20261209200000_system_alert_notices.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept
-- (no table, no notice, no function, no bell change). Output: ONE table (step, expected, actual, ok). Accounts shown as codes only.
--   S0 a recipient's bell keeps exactly the notices it had before the migration (chain intact)
--   S1 recipients = active admins with super_admin / financial_manager / accountant as main or extra role (extra list empty)
--   S2 the extra list ships empty
--   S3 service_role (whatsapp-alert) → system_alert_notify('bridge_down') → one notice per recipient
--   S4 the same kind again within 10 minutes → 0
--   S5 a plain reception account (authenticated) → system_alert_notify refused; anon → refused
--   S6 the plain reception account's bell (personal_home_inbox) → runs, no sys_alert
--   S7 a recipient's bell → the sys_alert notice, unread
--   S8 the recipient opens it (system_alert_notice) → read in the bell; the reception account opening it → 42501
begin;
set local lock_timeout = '5s';
-- S0: a recipient's bell BEFORE the migration (the chain must return the same notices after it, plus the new alert only)
create temp table sa_before(keys text[]);
do $$ declare u uuid; r jsonb; begin
  select a.user_id into u from public.admins a
   where a.active and a.user_id is not null and (a.role in ('super_admin','financial_manager','accountant')
         or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','financial_manager','accountant')))
   order by a.created_at, a.id limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true);
  execute 'set local role authenticated'; r := public.personal_home_inbox(); execute 'reset role';
  insert into sa_before select coalesce(array(select x.value->>'key' from jsonb_array_elements(r->'notices') x order by 1), '{}');
end $$;
-- >>> BEGIN migration body (its own begin / commit removed: the whole dry-run is one transaction) <<<
-- «تنبيه النظام» — the Masa bridge is down (owner 2026-12-09 via main chat 8: «اعمل التنبيه لو الربط وقع» + «خلّي التنبيه يوصلني أنا
-- وشروق» + «والسوبر ادمن ومدير الحسابات» + «المدير المالي والمحاسب الاتنين»). The WhatsApp agent watches the Masa bridge /health; when it
-- is down >= 10 min (and on reminders / recovery) it POSTs to the whatsapp-alert edge function with system_kind, which calls
-- public.system_alert_notify() (service_role only) → one notice per recipient in the 🔔 bell.
-- 1. public.system_alert_notices(recipient, kind bridge_down / bridge_up / bridge_reminder, message <= 300, created_at, read_at):
--    read by its recipient only (RLS); no insert / update grants (written only by the fan-out); in supabase_realtime when it exists.
-- 2. ops_private.system_alert_extra(admin_id): named extra recipients (the owner + Shrouk). Ships EMPTY — the main chat inserts them
--    after release.
-- 3. ops_private.system_alert_recipients(): active admins whose main role or extra role is super_admin / financial_manager / accountant,
--    plus the active admins in system_alert_extra — deduplicated, resolved at send time.
-- 4. ops_private.system_alert_fanout(kind, message): one row per recipient; the same kind within 10 minutes is skipped (returns 0).
--    public.system_alert_notify(kind, message) = the same, for the edge function (service_role only).
-- 5. The bell: ops_private.system_alert_inbox_merge() wraps the inbox chain like 20261205430000 (key «sys:<id>», type 'sys_alert');
--    read state is the bell's own public.personal_notice_reads. public.system_alert_notice(p_id) opens one notice (own only, marks it read).
-- No money, no permission change, no existing behaviour changes. Rollback: supabase/rollbacks/20261209200000_system_alert_notices.rollback.sql
-- Live dry-run (rolled back): tests/system-alert-notices-live-rollback.sql


do $$ begin
  if to_regclass('public.system_alert_notices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.admins') is null or to_regclass('public.admin_extra_roles') is null then raise exception 'جداول admins مش موجودة'; end if;
end $$;

create schema if not exists ops_private;

create table public.system_alert_notices (
  id uuid primary key default gen_random_uuid(),
  recipient_admin_id uuid not null references public.admins(id) on delete cascade,
  kind text not null check (kind in ('bridge_down', 'bridge_up', 'bridge_reminder')),
  message text not null check (length(message) between 1 and 300),
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index system_alert_notices_recipient on public.system_alert_notices (recipient_admin_id, created_at desc);
create index system_alert_notices_kind on public.system_alert_notices (kind, created_at desc);
alter table public.system_alert_notices enable row level security;
revoke all on public.system_alert_notices from public, anon, authenticated;
grant select on public.system_alert_notices to authenticated;
create policy system_alert_notices_own on public.system_alert_notices for select to authenticated
  using (recipient_admin_id = public.my_admin_id());

create table ops_private.system_alert_extra (
  admin_id uuid primary key references public.admins(id) on delete cascade,
  note text,
  created_at timestamptz not null default now()
);
revoke all on ops_private.system_alert_extra from public, anon, authenticated;

create function ops_private.system_alert_recipients() returns setof uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id from public.admins a
   where a.active and (a.role in ('super_admin', 'financial_manager', 'accountant')
         or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('super_admin', 'financial_manager', 'accountant')))
  union
  select a.id from ops_private.system_alert_extra x join public.admins a on a.id = x.admin_id where a.active
$$;
revoke all on function ops_private.system_alert_recipients() from public, anon, authenticated;

create function ops_private.system_alert_fanout(p_kind text, p_message text) returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare msg text; n integer;
begin
  if p_kind is null or p_kind not in ('bridge_down', 'bridge_up', 'bridge_reminder') then raise exception 'نوع تنبيه غير معروف'; end if;
  msg := left(nullif(btrim(coalesce(p_message, '')), ''), 300);
  msg := coalesce(msg, case p_kind
    when 'bridge_down' then 'الربط مع ماسا واقع — الحجوزات الجديدة مش بتوصل للداشبورد'
    when 'bridge_reminder' then 'الربط مع ماسا لسه واقع'
    else 'الربط مع ماسا رجع يشتغل' end);
  -- one fan-out per kind per 10 minutes (the agent retries / reminders must not flood the bell)
  perform pg_advisory_xact_lock(hashtext('system_alert_fanout:' || p_kind));
  if exists (select 1 from public.system_alert_notices where kind = p_kind and created_at > now() - interval '10 minutes') then return 0; end if;
  insert into public.system_alert_notices(recipient_admin_id, kind, message)
  select r, p_kind, msg from (select distinct r from ops_private.system_alert_recipients() r) x;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function ops_private.system_alert_fanout(text, text) from public, anon, authenticated;

-- the edge function's door (PostgREST only exposes public): service_role only
create function public.system_alert_notify(p_kind text, p_message text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  return jsonb_build_object('ok', true, 'sent', ops_private.system_alert_fanout(p_kind, p_message));
end $$;
revoke all on function public.system_alert_notify(text, text) from public, anon, authenticated;
grant execute on function public.system_alert_notify(text, text) to service_role;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table public.system_alert_notices';
  end if;
end $$;

-- the bell
create function ops_private.system_alert_notices_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); out_rows jsonb; reads boolean := to_regclass('public.personal_notice_reads') is not null; rd text[] := '{}';
begin
  if me is null then return '[]'::jsonb; end if;
  if reads then execute 'select coalesce(array_agg(notice_key), ''{}'') from public.personal_notice_reads where admin_id = $1 and notice_key like ''sys:%''' into rd using me; end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', 'sys:' || n.id, 'type', 'sys_alert', 'id', n.id::text, 'at', n.created_at,
           'native_read', false, 'message', '⚠️ تنبيه النظام: ' || n.message,
           'read', n.read_at is not null or ('sys:' || n.id) = any(rd)) order by n.created_at desc), '[]'::jsonb)
    into out_rows
    from (select * from public.system_alert_notices where recipient_admin_id = me
            and created_at > now() - interval '14 days' order by created_at desc limit 50) n;
  return out_rows;
end $$;
create function ops_private.system_alert_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := ops_private.system_alert_notices_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function ops_private.system_alert_notices_feed(), ops_private.system_alert_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no system-alert notices in the bell'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_system_alerts;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select ops_private.system_alert_inbox_merge(clinic_finance.home_inbox_before_system_alerts())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_system_alerts() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    alter function public.personal_home_inbox() rename to home_inbox_before_system_alerts;
    alter function public.home_inbox_before_system_alerts() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select ops_private.system_alert_inbox_merge(clinic_finance.home_inbox_before_system_alerts())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_system_alerts() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no system-alert notices in the bell'; end if;
end $$;

-- open one notice (own only) — marks it read
create function public.system_alert_notice(p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n public.system_alert_notices;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  update public.system_alert_notices set read_at = coalesce(read_at, now()) where id = p_id and recipient_admin_id = me returning * into n;
  if not found then raise exception 'الإشعار ده مش ليك أو مش موجود' using errcode = '42501'; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'insert into public.personal_notice_reads(admin_id, notice_key) values ($1, $2) on conflict do nothing' using me, 'sys:' || n.id;
  end if;
  return jsonb_build_object('id', n.id, 'kind', n.kind, 'message', n.message, 'at', n.created_at,
    'down_since', (select min(s.created_at) from public.system_alert_notices s
                    where s.recipient_admin_id = me and s.kind = 'bridge_down' and s.created_at <= n.created_at
                      and not exists (select 1 from public.system_alert_notices u where u.recipient_admin_id = me and u.kind = 'bridge_up'
                                        and u.created_at > s.created_at and u.created_at <= n.created_at)));
end $$;
revoke all on function public.system_alert_notice(uuid) from public, anon;
grant execute on function public.system_alert_notice(uuid) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_uid uuid; rec_id uuid; sa_uid uuid; sa_id uuid; want int; r jsonb; err text; n int; box jsonb; nid uuid;
begin
  select count(distinct a.id) into want from public.admins a
   where a.active and (a.role in ('super_admin','financial_manager','accountant')
         or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','financial_manager','accountant')));
  select count(*) into n from ops_private.system_alert_recipients();
  insert into dry values ('S1 recipients', want::text, n::text, n = want and n > 0);
  select count(*) into n from ops_private.system_alert_extra;
  insert into dry values ('S2 extra list', '0', n::text, n = 0);

  set local role service_role;
  begin r := public.system_alert_notify('bridge_down', 'dry-run: الربط مع ماسا واقع'); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  select count(*) into n from public.system_alert_notices;
  insert into dry values ('S3 service_role notify bridge_down', 'sent ' || want, coalesce(r::text, err) || ' rows=' || n, (r->>'sent')::int = want and n = want);
  set local role service_role;
  begin r := public.system_alert_notify('bridge_down', 'again'); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('S4 same kind within 10 min', 'sent 0', coalesce(r::text, err), (r->>'sent')::int = 0);

  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(rec_uid::text, ''), true);
  set local role authenticated;
  begin r := public.system_alert_notify('bridge_up', 'x'); err := 'allowed';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('S5 plain reception notify (account ' || left(coalesce(rec_id::text, 'none'), 8) || ')', 'permission denied', err, err ilike '%permission denied%');
  set local role anon;
  begin r := public.system_alert_notify('bridge_up', 'x'); err := 'allowed';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('S5b anon notify', 'permission denied', err, err ilike '%permission denied%');
  set local role authenticated;
  begin box := public.personal_home_inbox(); err := null;
  exception when others then box := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('S6 plain reception bell', 'runs, 0 sys_alert',
    coalesce('notices=' || jsonb_array_length(box->'notices') || ' sys=' || (select count(*) from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert'), err),
    box is not null and not exists (select 1 from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert'));

  select a.user_id, a.id into sa_uid, sa_id from public.admins a
   where a.active and a.user_id is not null and a.id in (select ops_private.system_alert_recipients()) order by a.created_at, a.id limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(sa_uid::text, ''), true);
  set local role authenticated;
  begin box := public.personal_home_inbox(); err := null;
  exception when others then box := null; err := sqlerrm; end;
  reset role;
  select (x.value->>'id')::uuid into nid from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert' limit 1;
  insert into dry values ('S0 recipient bell chain intact', 'same keys as before + 1 sys:',
    coalesce((select array_length(keys, 1) from sa_before), 0)::text || ' before / ' || jsonb_array_length(box->'notices') || ' after',
    (select keys from sa_before) = coalesce(array(select x.value->>'key' from jsonb_array_elements(box->'notices') x where x.value->>'type' <> 'sys_alert' order by 1), '{}')
    or jsonb_array_length(box->'notices') = 80);
  insert into dry values ('S7 recipient bell (account ' || left(coalesce(sa_id::text, 'none'), 8) || ')', '1 sys_alert, unread',
    coalesce('sys=' || (select count(*) from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert')
             || ' read=' || coalesce((select x.value->>'read' from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert' limit 1), '?'), err),
    nid is not null and (select count(*) from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert') = 1
    and not coalesce((select (x.value->>'read')::boolean from jsonb_array_elements(box->'notices') x where x.value->>'type' = 'sys_alert' limit 1), true));
  set local role authenticated;
  begin r := public.system_alert_notice(nid); box := public.personal_home_inbox(); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('S8 recipient opens it', 'kind bridge_down, then read in the bell',
    coalesce((r->>'kind') || ' read=' || coalesce((select x.value->>'read' from jsonb_array_elements(box->'notices') x where x.value->>'id' = nid::text), '?'), err),
    r->>'kind' = 'bridge_down' and coalesce((select (x.value->>'read')::boolean from jsonb_array_elements(box->'notices') x where x.value->>'id' = nid::text), false));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(rec_uid::text, ''), true);
  set local role authenticated;
  begin r := public.system_alert_notice(nid); err := 'allowed';
  exception when others then err := sqlstate || ' ' || sqlerrm; end;
  reset role;
  insert into dry values ('S8b reception opens the recipient''s notice', '42501', err, err like '42501%');
end $t$;
select * from dry;
rollback;
