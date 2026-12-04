-- «مصروفات ومطالبات» — «إعداد ربط جوجل»: the Google OAuth Client ID / secret are pasted by the owner (super admin) in the dashboard and
-- go STRAIGHT into the server vault (main chat 7, 2026-12-04: the owner must not paste them in any chat and has no terminal).
-- * public.ec_google_client('status'): super admin → only «مضبوط ✓ / مش مضبوط» for each + last change (who / when). Never a value.
-- * public.ec_google_client('set', {client_id?, client_secret?}): super admin, write-only → vault secrets 'swnw_ec_google_client_id' /
--   'swnw_ec_google_client_secret' (create or update); the first time both are required; checks the shape (….apps.googleusercontent.com,
--   a secret without spaces); an audit row 'ec_google_client_set' with who / when / which one changed (no value).
-- * public.ec_google_client_get(): SERVICE ROLE ONLY (edge functions ec-gmail / ec-sync) → {client_id, client_secret}; the functions fall
--   back to the env vars GOOGLE_OAUTH_CLIENT_ID / _SECRET when the vault has none. Not callable by any signed-in user.
-- Needs 20261201170000 (Gmail) only for context; standalone otherwise. Rollback: supabase/rollbacks/20261205260000_ec_google_client.rollback.sql
-- (drops the functions and both vault secrets).
begin;
do $$ begin
  if to_regclass('clinic_finance.audit') is null or to_regnamespace('vault') is null then raise exception 'clinic_finance.audit / vault مش موجودين'; end if;
  if to_regprocedure('public.ec_google_client(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.ec_google_client(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare me uuid := public.my_admin_id(); cid text; sec text; sid uuid; last record; changed text[] := '{}';
begin
  if me is null or not public.has_role('super_admin') then raise exception 'إعداد ربط جوجل للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'set' then
    cid := nullif(btrim(coalesce(p->>'client_id', '')), ''); sec := nullif(btrim(coalesce(p->>'client_secret', '')), '');
    if cid is null and sec is null then raise exception 'الصق الـ Client ID أو الـ Client secret'; end if;
    if cid is not null and (cid !~ '^[0-9A-Za-z._-]+\.apps\.googleusercontent\.com$' or length(cid) > 200) then
      raise exception 'الـ Client ID لازم يخلص بـ .apps.googleusercontent.com — انسخه كامل من جوجل'; end if;
    if sec is not null and (sec ~ '\s' or length(sec) not between 10 and 200) then raise exception 'الـ Client secret شكله مش صح — انسخه كامل من غير مسافات'; end if;
    if (cid is null and not exists (select 1 from vault.secrets where name = 'swnw_ec_google_client_id'))
       or (sec is null and not exists (select 1 from vault.secrets where name = 'swnw_ec_google_client_secret')) then
      raise exception 'أول مرة لازم الاتنين: الـ Client ID والـ Client secret'; end if;
    if cid is not null then
      select id into sid from vault.secrets where name = 'swnw_ec_google_client_id';
      if sid is null then perform vault.create_secret(cid, 'swnw_ec_google_client_id', 'مصروفات ومطالبات — Google OAuth Client ID (Gmail قراية بس)');
      else perform vault.update_secret(sid, cid); end if;
      changed := array_append(changed, 'client_id');
    end if;
    if sec is not null then
      select id into sid from vault.secrets where name = 'swnw_ec_google_client_secret';
      if sid is null then perform vault.create_secret(sec, 'swnw_ec_google_client_secret', 'مصروفات ومطالبات — Google OAuth Client secret (Gmail قراية بس)');
      else perform vault.update_secret(sid, sec); end if;
      changed := array_append(changed, 'client_secret');
    end if;
    insert into clinic_finance.audit(actor, action, detail) values (me, 'ec_google_client_set', jsonb_build_object('changed', to_jsonb(changed)));
  elsif p_action <> 'status' then raise exception 'إجراء غير معروف';
  end if;
  select a.created_at, coalesce((select pp.full_name from clinic_people.people pp where pp.admin_id = a.actor limit 1), '') who into last
    from clinic_finance.audit a where a.action = 'ec_google_client_set' order by a.created_at desc limit 1;
  return jsonb_build_object('client_id_set', exists (select 1 from vault.secrets where name = 'swnw_ec_google_client_id'),
    'client_secret_set', exists (select 1 from vault.secrets where name = 'swnw_ec_google_client_secret'),
    'updated_at', last.created_at, 'updated_by', last.who);
end $$;
revoke all on function public.ec_google_client(text, jsonb) from public, anon;
grant execute on function public.ec_google_client(text, jsonb) to authenticated;

create function public.ec_google_client_get() returns jsonb language sql stable security definer set search_path = pg_catalog, vault as $$
  select jsonb_build_object('client_id', (select decrypted_secret from vault.decrypted_secrets where name = 'swnw_ec_google_client_id' limit 1),
                            'client_secret', (select decrypted_secret from vault.decrypted_secrets where name = 'swnw_ec_google_client_secret' limit 1))
$$;
revoke all on function public.ec_google_client_get() from public, anon, authenticated;
grant execute on function public.ec_google_client_get() to service_role;
commit;
