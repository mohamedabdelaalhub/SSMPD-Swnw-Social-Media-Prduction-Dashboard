-- Live dry-run (rolled back) of 20261206240000_secret_reveals.sql: the migration body verbatim, then:
--   1. a REAL active super admin (base role): secret_reveal_log(...) as service role → ok, one row, a notice to every active super;
--      3 more → the 4th answers 'limit';
--   2. a PLAIN reception account → 'forbidden'; it reads no secret_reveals row (RLS) and cannot call the log function itself;
--   3. the super admin reads the rows (RLS).
-- No key is used or stored (the key lives only in the edge runtime env). Nothing stays: ROLLBACK at the end.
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

create temp table srv(step text, ok boolean, detail text) on commit drop;
grant all on srv to authenticated, service_role;
do $$
declare sup_admin uuid; sup_uid uuid; rec_admin uuid; rec_uid uuid; r jsonb; r4 jsonb; n int; supers int; seen int;
begin
  select xr_s.id, xr_s.user_id into sup_admin, sup_uid from public.admins xr_s
   where xr_s.active and xr_s.role = 'super_admin' and xr_s.user_id is not null order by xr_s.created_at, xr_s.id limit 1;
  if sup_admin is null then raise exception 'no active super admin to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select count(*) into supers from public.admins where active and role = 'super_admin';
  execute 'set local role service_role';
  r := public.secret_reveal_log(sup_admin, 'VEZEETA_SMS_SECRET', 'live-dry-run', null);
  perform public.secret_reveal_log(sup_admin, 'VEZEETA_SMS_SECRET', 'live-dry-run', null);
  perform public.secret_reveal_log(sup_admin, 'VEZEETA_SMS_SECRET', 'live-dry-run', null);
  r4 := public.secret_reveal_log(sup_admin, 'VEZEETA_SMS_SECRET', 'live-dry-run', null);
  execute 'reset role';
  select count(*) into n from public.task_notifications where message like 'اتعرض مفتاح موبايل فيزيتا — %' and created_at >= now() - interval '1 minute';
  insert into srv values ('1 super admin: logged, notices, 4th limited', (r->>'ok')::boolean and r4->>'error' = 'limit' and n = supers * 3,
    r::text || ' · 4th ' || r4::text || ' · notices ' || n || ' (supers ' || supers || ')');
  execute 'set local role service_role';
  r := public.secret_reveal_log(rec_admin, 'VEZEETA_SMS_SECRET', 'live-dry-run', null);
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  select count(*) into seen from public.secret_reveals;
  execute 'reset role';
  begin
    execute 'set local role authenticated';
    perform public.secret_reveal_log(rec_admin, 'VEZEETA_SMS_SECRET', null, null);
    execute 'reset role';
    insert into srv values ('2 reception refused', false, 'reception could call the log function');
  exception when others then
    execute 'reset role';
    insert into srv values ('2 reception refused', r->>'error' = 'forbidden' and seen = 0, 'log as reception → ' || r::text || ' · rows seen ' || seen || ' · direct call: ' || sqlerrm);
  end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sup_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sup_uid::text, true);
  execute 'set local role authenticated';
  select count(*) into seen from public.secret_reveals;
  execute 'reset role';
  insert into srv values ('3 super admin reads the log', seen = 3, 'rows ' || seen);
end $$;
select step, ok, detail from srv order by step;
do $$ begin if exists (select 1 from srv where not ok) then raise exception 'secret_reveals live check failed'; end if; end $$;
rollback;
