-- Live dry-run of 20261216600000_owner_secret_drop.sql («إدخال مفتاح سري»). ONE transaction ending in ROLLBACK, run as postgres; nothing is
-- kept: the FAKE key «sk-ant-test-…» written to Vault inside this transaction disappears with the rollback. Output: ONE table, FAILURES FIRST,
-- result PASS / FAIL first, 'actual' cut at 150 characters. Calls run AS the real role (set local role authenticated + jwt sub).
--   K1 a plain reception account is refused   K2 anon cannot execute the RPC   K3 super admin + FAKE key → {ok, name, fp}, fp = sha256 prefix
--   K4 the value is in Vault under 'drop:ANTHROPIC_API_KEY' (checked as postgres, never printed)   K5 the log row has name + fp, no value column
--   K6 a second drop replaces the same Vault secret (one row in Vault, two log rows)   K7 refused: wrong prefix, too short, whitespace, unlisted name
--   K8 anon + authenticated cannot read vault.decrypted_secrets / vault.secrets / the log table   K9 no client-callable function reads 'drop:' secrets
--   K10 the server does not log statements with their values (log_statement is none / ddl / mod; an RPC call is a SELECT)
begin;
savepoint sd_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_admin uuid; rec_uid uuid; su_admin uuid; su_uid uuid; r jsonb; err text; n int; bad text;
  fake text := 'sk-ant-test-' || repeat('x', 90);
  fake2 text := 'sk-ant-test-' || repeat('y', 90);
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  select xs_a.id, xs_a.user_id into su_admin, su_uid from public.admins xs_a
   where xs_a.active and xs_a.role = 'super_admin' and xs_a.user_id is not null order by xs_a.created_at, xs_a.id limit 1;
  if rec_admin is null or su_admin is null then raise exception 'dry-run: no plain reception / super admin account'; end if;
  -- K1 plain reception refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin execute 'set local role authenticated'; r := public.owner_secret_drop('ANTHROPIC_API_KEY', fake); execute 'reset role'; err := 'ACCEPTED';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('K1 plain reception refused', 'refused, value not in the message', err, err <> 'ACCEPTED' and position('sk-ant' in err) = 0);
  -- K2 anon cannot execute
  insert into dry values ('K2 anon cannot execute', 'anon ✗ · authenticated ✓',
    has_function_privilege('anon', 'public.owner_secret_drop(text,text)', 'EXECUTE')::text || '/' || has_function_privilege('authenticated', 'public.owner_secret_drop(text,text)', 'EXECUTE')::text,
    not has_function_privilege('anon', 'public.owner_secret_drop(text,text)', 'EXECUTE') and has_function_privilege('authenticated', 'public.owner_secret_drop(text,text)', 'EXECUTE'));
  -- K3 super admin + FAKE key
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su_uid::text, true);
  begin execute 'set local role authenticated'; r := public.owner_secret_drop('ANTHROPIC_API_KEY', fake); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; r := null; end;
  insert into dry values ('K3 super stores, fingerprint back', 'ok, fp = sha256 prefix, no value in the answer',
    coalesce(err, 'keys=' || (select string_agg(k, ',' order by k) from jsonb_object_keys(r) k) || ' fp=' || (r->>'fp')),
    err is null and (r->>'ok')::boolean and r->>'name' = 'ANTHROPIC_API_KEY' and r->>'fp' = left(encode(sha256(convert_to(fake, 'UTF8')), 'hex'), 8)
    and position('sk-ant' in r::text) = 0);
  -- K4 stored in Vault (compared, never printed)
  select count(*) into n from vault.decrypted_secrets s where s.name = 'drop:ANTHROPIC_API_KEY' and s.decrypted_secret = fake;
  insert into dry values ('K4 value in Vault as drop:ANTHROPIC_API_KEY', '1 matching secret', n::text, n = 1);
  -- K5 log row
  select count(*) into n from public.owner_secret_drops l where l.name = 'ANTHROPIC_API_KEY' and l.fp = r->>'fp' and l.dropped_by = su_admin;
  insert into dry values ('K5 log has name + fp + who, no value', '1 row; columns id,name,fp,dropped_by,dropped_at',
    n || ' row; ' || (select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'owner_secret_drops'),
    n = 1 and (select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'owner_secret_drops') = 'id,name,fp,dropped_by,dropped_at');
  -- K6 second drop replaces
  execute 'set local role authenticated'; r := public.owner_secret_drop('ANTHROPIC_API_KEY', fake2); execute 'reset role';
  insert into dry values ('K6 second drop replaces', '1 Vault secret = the new value; fingerprint changed',
    (select count(*) from vault.secrets where name = 'drop:ANTHROPIC_API_KEY') || ' secret, new value=' ||
    exists (select 1 from vault.decrypted_secrets s where s.name = 'drop:ANTHROPIC_API_KEY' and s.decrypted_secret = fake2)::text,
    (select count(*) from vault.secrets where name = 'drop:ANTHROPIC_API_KEY') = 1
    and exists (select 1 from vault.decrypted_secrets s where s.name = 'drop:ANTHROPIC_API_KEY' and s.decrypted_secret = fake2)
    and r->>'fp' = left(encode(sha256(convert_to(fake2, 'UTF8')), 'hex'), 8));
  -- K7 refusals
  bad := null;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('ANTHROPIC_API_KEY', 'sk-xyz-' || repeat('x', 90)); execute 'reset role'; bad := coalesce(bad || ',', '') || 'prefix';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('ANTHROPIC_API_KEY', 'sk-ant-short'); execute 'reset role'; bad := coalesce(bad || ',', '') || 'short';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('ANTHROPIC_API_KEY', 'sk-ant-test ' || repeat('x', 90)); execute 'reset role'; bad := coalesce(bad || ',', '') || 'space';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('OPENAI_API_KEY', fake); execute 'reset role'; bad := coalesce(bad || ',', '') || 'name';
  exception when others then execute 'reset role'; end;
  insert into dry values ('K7 bad input refused', 'prefix, short, whitespace, unlisted name all refused', coalesce('accepted: ' || bad, 'all refused'), bad is null);
  -- K8 clients cannot read Vault or the log
  select string_agg(x.r || ':' || x.t, ', ') into bad from (values ('anon', 'vault.decrypted_secrets'), ('authenticated', 'vault.decrypted_secrets'),
         ('anon', 'vault.secrets'), ('authenticated', 'vault.secrets'), ('anon', 'public.owner_secret_drops'), ('authenticated', 'public.owner_secret_drops')) x(r, t)
   where has_table_privilege(x.r, x.t, 'SELECT');
  insert into dry values ('K8 Vault + log closed to clients', 'no SELECT for anon / authenticated', coalesce(bad, 'all closed'), bad is null);
  -- K9 nothing a client can call reads the drop secret
  select string_agg(p.oid::regprocedure::text, ', ') into bad from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where p.prosrc like '%drop:%' and p.prosrc ~* 'decrypted_secret' and ns.nspname not in ('pg_catalog', 'vault')
     and (has_function_privilege('anon', p.oid, 'EXECUTE') or has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  insert into dry values ('K9 no client reader of drop secrets', 'none', coalesce(bad, 'none'), bad is null);
  -- K10 statement logging
  insert into dry values ('K10 values not in the server log', 'log_statement none / ddl / mod', current_setting('log_statement'), current_setting('log_statement') in ('none', 'ddl', 'mod'));
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected from dry order by ok, step;
rollback;
