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

begin;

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

commit;
