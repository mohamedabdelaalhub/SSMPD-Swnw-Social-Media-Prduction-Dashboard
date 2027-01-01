-- 20261218420000 «إدخال مفتاح سري» — second allowed name META_APP_SECRET (the Meta/Facebook app secret), so the owner can drop it from the
-- phone and the Messenger webhook can verify X-Hub-Signature-256 without the secret ever passing through a chat (owner 2026-12-18, instant
-- Messenger replies; main chat 10). Builds on 20261216600000_owner_secret_drop.sql; same guarantees: super admin only (public.is_super()),
-- stored in Vault as 'drop:META_APP_SECRET', log keeps name + 8-character SHA-256 fingerprint + who + when — NEVER the value, the answer is
-- {ok, name, fp, stored_at} only, error messages never contain the value, no dynamic SQL.
--   * ANTHROPIC_API_KEY: unchanged (sk-ant-, 80–200 characters, no whitespace);
--   * META_APP_SECRET: exactly 32 lowercase hexadecimal characters (what App settings → Basic → App secret shows), no whitespace.
-- Nothing removed: the function is replaced with the same signature/grants, the name check on the log table gets the second name.
-- Rollback: supabase/rollbacks/20261218420000_owner_secret_drop_meta_app_secret.rollback.sql
-- Live dry-run (rolled back): tests/owner-secret-drop-meta-live-rollback.sql   PGlite: tests/owner-secret-drop-meta-sql.cjs   Screen: assets/js/owner-secret-drop.js
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.owner_secret_drop(text,text)') is null or to_regclass('public.owner_secret_drops') is null then
    raise exception 'owner_secret_drop (20261216600000) missing — check the order'; end if;
  if position('META_APP_SECRET' in pg_get_functiondef('public.owner_secret_drop(text,text)'::regprocedure)) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.owner_secret_drops drop constraint if exists owner_secret_drops_name_check;
alter table public.owner_secret_drops add constraint owner_secret_drops_name_check check (name in ('ANTHROPIC_API_KEY', 'META_APP_SECRET'));

create or replace function public.owner_secret_drop(p_name text, p_value text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_val text := coalesce(p_value, '');
  v_vault text;
  v_sid uuid;
  v_fp text;
  v_at timestamptz := now();
begin
  if not public.is_super() then raise exception 'إدخال المفاتيح السرية للسوبر أدمن بس' using errcode = '42501'; end if;
  if v_name not in ('ANTHROPIC_API_KEY', 'META_APP_SECRET') then raise exception 'اسم المفتاح ده مش في القايمة المسموحة'; end if;
  if v_name = 'ANTHROPIC_API_KEY' then
    if left(v_val, 7) <> 'sk-ant-' or length(v_val) not between 80 and 200 or v_val ~ '\s' then
      raise exception 'شكل المفتاح مش مظبوط: لازم يبدأ بـ sk-ant- وطوله من 80 لـ 200 حرف ومن غير مسافات'; end if;
  else
    if v_val !~ '^[0-9a-f]{32}$' then
      raise exception 'شكل المفتاح مش مظبوط: لازم يكون 32 حرف وأرقام إنجليزي صغير (0-9 و a-f) ومن غير مسافات'; end if;
  end if;
  v_fp := left(encode(sha256(convert_to(v_val, 'UTF8')), 'hex'), 8);
  v_vault := 'drop:' || v_name;
  select s.id into v_sid from vault.secrets s where s.name = v_vault;
  if v_sid is null then
    perform vault.create_secret(v_val, v_vault, 'Owner key drop (dashboard). Main chat moves it to the server, then deletes it.');
  else
    perform vault.update_secret(v_sid, v_val);
  end if;
  insert into public.owner_secret_drops(name, fp, dropped_by, dropped_at) values (v_name, v_fp, public.my_admin_id(), v_at);
  return jsonb_build_object('ok', true, 'name', v_name, 'fp', v_fp, 'stored_at', v_at);
end $$;
revoke all on function public.owner_secret_drop(text, text) from public, anon;
grant execute on function public.owner_secret_drop(text, text) to authenticated;

notify pgrst, 'reload schema';
commit;
