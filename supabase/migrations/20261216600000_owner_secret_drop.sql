-- 20261216600000 «إدخال مفتاح سري» — the owner drops a new API key into the server's Vault from the dashboard, without sending it in any
-- chat or repo (owner 2026-12-16 «احطه فين؟», new Anthropic key; main chat 9). The old key «swnw-batch-credits» expires 2026-12-22.
--   public.owner_secret_drop(p_name, p_value) — super admin only (public.is_super()):
--     * names allowed: ANTHROPIC_API_KEY (only; a new name needs a new migration);
--     * format: starts with «sk-ant-», 80–200 characters, no whitespace;
--     * stores the value in Vault as 'drop:<name>' (created or replaced); main chat 9 then moves it into the server's own places through the
--       ops-bridge, restarts, verifies and deletes the drop secret;
--     * writes public.owner_secret_drops: name, 8-character SHA-256 fingerprint, who, when — NEVER the value;
--     * returns {ok, name, fp, stored_at} only. No function, view or table readable by a client returns the value.
-- Error messages never contain the value; the body runs no dynamic SQL; the screen calls it through PostgREST rpc (bound parameters, which
-- the server log never prints: log_statement = ddl, log_parameter_max_length_on_error = 0 on live). Grants: revoked from public / anon, execute for authenticated (the function checks the role).
-- Nothing removed. Rollback: supabase/rollbacks/20261216600000_owner_secret_drop.rollback.sql
-- Live dry-run (rolled back): tests/owner-secret-drop-live-rollback.sql   PGlite: tests/owner-secret-drop-sql.cjs   Screen: assets/js/owner-secret-drop.js
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.is_super()') is null or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'is_super() / my_admin_id() missing — check the order'; end if;
  -- by name, not by signature: supabase_vault 0.3.x has create_secret(text, text, text, uuid) and update_secret(uuid, text, text, text, uuid)
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'vault' and p.proname = 'create_secret')
     or not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'vault' and p.proname = 'update_secret') then
    raise exception 'Supabase Vault (vault.create_secret / vault.update_secret) missing'; end if;
  if to_regprocedure('public.owner_secret_drop(text,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.owner_secret_drops(
  id bigint generated always as identity primary key,
  name text not null check (name in ('ANTHROPIC_API_KEY')),
  fp text not null check (fp ~ '^[0-9a-f]{8}$'),
  dropped_by uuid references public.admins(id),
  dropped_at timestamptz not null default now());
alter table public.owner_secret_drops enable row level security;
revoke all on public.owner_secret_drops from public, anon, authenticated;
revoke all on sequence public.owner_secret_drops_id_seq from public, anon, authenticated;

create function public.owner_secret_drop(p_name text, p_value text) returns jsonb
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
  if v_name not in ('ANTHROPIC_API_KEY') then raise exception 'اسم المفتاح ده مش في القايمة المسموحة'; end if;
  if left(v_val, 7) <> 'sk-ant-' or length(v_val) not between 80 and 200 or v_val ~ '\s' then
    raise exception 'شكل المفتاح مش مظبوط: لازم يبدأ بـ sk-ant- وطوله من 80 لـ 200 حرف ومن غير مسافات'; end if;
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
