-- «كارت مفتاح فيزيتا» (owner 2026-12-06 «اعمل كارت مفتاح فيزيتا»): the owner gets the phone key of «رسايل فيزيتا» from the dashboard
-- itself, never through a chat. The key stays ONLY in the edge runtime env (VEZEETA_SMS_SECRET, vezeeta-sms.env on the server); the
-- edge function vezeeta-sms-key reads it and shows it for 60 seconds to an active SUPER ADMIN (base role). This file keeps the audit:
-- 1. public.secret_reveals: one row per reveal (who, which key, when, user agent, ip hash). RLS: super admins read; nobody writes
--    directly (only the function below, through the service role).
-- 2. public.secret_reveal_log(admin, key, ua, ip_hash): service role only. Re-checks the admin is ACTIVE with base role super_admin,
--    allows 3 reveals per admin and key in 24 hours ({ok:false, error:'limit'} after that), writes the row and a 🔔 notice to EVERY
--    active super admin («اتعرض مفتاح موبايل فيزيتا — <الاسم> <الوقت>») through public.task_notifications (kind 'status').
-- No key is ever stored in the database. Rollback: supabase/rollbacks/20261206240000_secret_reveals.rollback.sql
-- Live dry-run (rolled back): tests/secret-reveals-live-rollback.sql
begin;

do $$ begin
  if to_regclass('public.secret_reveals') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.task_notifications') is null then raise exception 'جدول الإشعارات مش موجود'; end if;
end $$;

create table public.secret_reveals (
  id uuid primary key default gen_random_uuid(),
  admin_id uuid not null references public.admins(id),
  key_name text not null check (key_name ~ '^[A-Z0-9_]{3,60}$'),
  revealed_at timestamptz not null default now(),
  user_agent text check (user_agent is null or length(user_agent) <= 300),
  ip_hash text check (ip_hash is null or ip_hash ~ '^[0-9a-f]{64}$')
);
create index secret_reveals_admin_key on public.secret_reveals (admin_id, key_name, revealed_at desc);
alter table public.secret_reveals enable row level security;
revoke all on public.secret_reveals from public, anon, authenticated;
grant select on public.secret_reveals to authenticated;
create policy secret_reveals_super_read on public.secret_reveals for select to authenticated using (public.has_role('super_admin'));

create function public.secret_reveal_log(p_admin uuid, p_key text, p_user_agent text default null, p_ip_hash text default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare a record; n integer; v_id uuid; label text;
begin
  select ad.id, ad.name, ad.role, ad.active into a from public.admins ad where ad.id = p_admin;
  if a.id is null or not a.active or a.role is distinct from 'super_admin' then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  if p_key is null or p_key !~ '^[A-Z0-9_]{3,60}$' then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  perform pg_advisory_xact_lock(hashtextextended('secret-reveal:' || p_admin::text || ':' || p_key, 0));
  select count(*) into n from public.secret_reveals where admin_id = p_admin and key_name = p_key and revealed_at > now() - interval '24 hours';
  if n >= 3 then return jsonb_build_object('ok', false, 'error', 'limit', 'used', n); end if;
  insert into public.secret_reveals (admin_id, key_name, user_agent, ip_hash)
    values (p_admin, p_key, left(nullif(btrim(coalesce(p_user_agent, '')), ''), 300),
            case when p_ip_hash ~ '^[0-9a-f]{64}$' then p_ip_hash end)
    returning secret_reveals.id into v_id;
  label := case p_key when 'VEZEETA_SMS_SECRET' then 'مفتاح موبايل فيزيتا' else p_key end;
  insert into public.task_notifications (recipient_id, task_id, kind, message)
    select s.id, null, 'status',
           'اتعرض ' || label || ' — ' || coalesce(nullif(a.name, ''), 'سوبر أدمن') || ' — ' ||
           to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI')
      from public.admins s where s.active and s.role = 'super_admin';
  return jsonb_build_object('ok', true, 'id', v_id, 'used', n + 1, 'left', 2 - n);
end $$;
revoke all on function public.secret_reveal_log(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.secret_reveal_log(uuid, text, text, text) to service_role;

commit;
