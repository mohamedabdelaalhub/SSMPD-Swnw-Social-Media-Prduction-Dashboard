-- Live dry-run of 20261218420000_owner_secret_drop_meta_app_secret.sql (META_APP_SECRET in «إدخال مفتاح سري»). ONE transaction ending in ROLLBACK,
-- run as postgres; nothing is kept: the FAKE secret (32 hex characters, not a real app secret) written to Vault inside this transaction disappears
-- with the rollback. Output: ONE table, FAILURES FIRST, result PASS / FAIL first, 'actual' cut at 150 characters. Calls run AS the real role.
--   M1 plain reception refused   M2 super + FAKE 32-hex META_APP_SECRET → {ok, name, fp} fp = sha256 prefix, no value in the answer
--   M3 value in Vault as drop:META_APP_SECRET (compared, never printed)   M4 log row name + fp + who, no value column
--   M5 bad META_APP_SECRET refused (uppercase, 31 chars, 33 chars, space, sk-ant style)   M6 ANTHROPIC_API_KEY still works with its own format
--   M7 unlisted name still refused   M8 clients cannot read Vault / the log
begin;
savepoint sd_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_admin uuid; rec_uid uuid; su_admin uuid; su_uid uuid; r jsonb; err text; n int; bad text;
  fake text := repeat('ab12', 8);
  fakea text := 'sk-ant-test-' || repeat('x', 90);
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
  -- M1 plain reception refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin execute 'set local role authenticated'; r := public.owner_secret_drop('META_APP_SECRET', fake); execute 'reset role'; err := 'ACCEPTED';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('M1 plain reception refused', 'refused, value not in the message', err, err <> 'ACCEPTED' and position(fake in err) = 0);
  -- M2 super + FAKE
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su_uid::text, true);
  begin execute 'set local role authenticated'; r := public.owner_secret_drop('META_APP_SECRET', fake); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; r := null; end;
  insert into dry values ('M2 super stores, fingerprint back', 'ok, fp = sha256 prefix, no value in the answer',
    coalesce(err, 'keys=' || (select string_agg(k, ',' order by k) from jsonb_object_keys(r) k) || ' fp=' || (r->>'fp')),
    err is null and (r->>'ok')::boolean and r->>'name' = 'META_APP_SECRET' and r->>'fp' = left(encode(sha256(convert_to(fake, 'UTF8')), 'hex'), 8)
    and position(fake in r::text) = 0);
  -- M3 stored in Vault
  select count(*) into n from vault.decrypted_secrets s where s.name = 'drop:META_APP_SECRET' and s.decrypted_secret = fake;
  insert into dry values ('M3 value in Vault as drop:META_APP_SECRET', '1 matching secret', n::text, n = 1);
  -- M4 log row
  select count(*) into n from public.owner_secret_drops l where l.name = 'META_APP_SECRET' and l.fp = r->>'fp' and l.dropped_by = su_admin;
  insert into dry values ('M4 log has name + fp + who, no value', '1 row; columns id,name,fp,dropped_by,dropped_at',
    n || ' row; ' || (select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'owner_secret_drops'),
    n = 1 and (select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'owner_secret_drops') = 'id,name,fp,dropped_by,dropped_at');
  -- M5 bad values refused
  bad := null;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('META_APP_SECRET', upper(fake)); execute 'reset role'; bad := coalesce(bad || ',', '') || 'upper';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('META_APP_SECRET', left(fake, 31)); execute 'reset role'; bad := coalesce(bad || ',', '') || '31';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('META_APP_SECRET', fake || 'a'); execute 'reset role'; bad := coalesce(bad || ',', '') || '33';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('META_APP_SECRET', left(fake, 31) || ' '); execute 'reset role'; bad := coalesce(bad || ',', '') || 'space';
  exception when others then execute 'reset role'; end;
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('META_APP_SECRET', fakea); execute 'reset role'; bad := coalesce(bad || ',', '') || 'sk-ant';
  exception when others then execute 'reset role'; end;
  insert into dry values ('M5 bad META_APP_SECRET refused', 'uppercase, 31, 33, space, sk-ant style all refused', coalesce('accepted: ' || bad, 'all refused'), bad is null);
  -- M6 the Anthropic key still works
  begin execute 'set local role authenticated'; r := public.owner_secret_drop('ANTHROPIC_API_KEY', fakea); execute 'reset role'; err := null;
  exception when others then execute 'reset role'; err := sqlerrm; r := null; end;
  insert into dry values ('M6 ANTHROPIC_API_KEY unchanged', 'ok + own fingerprint', coalesce(err, 'fp=' || (r->>'fp')),
    err is null and r->>'name' = 'ANTHROPIC_API_KEY' and r->>'fp' = left(encode(sha256(convert_to(fakea, 'UTF8')), 'hex'), 8));
  -- M7 unlisted name
  begin execute 'set local role authenticated'; perform public.owner_secret_drop('OPENAI_API_KEY', fake); execute 'reset role'; err := 'ACCEPTED';
  exception when others then execute 'reset role'; err := 'refused'; end;
  insert into dry values ('M7 unlisted name refused', 'refused', err, err = 'refused');
  -- M8 clients cannot read Vault or the log
  select string_agg(x.r || ':' || x.t, ', ') into bad from (values ('anon', 'vault.decrypted_secrets'), ('authenticated', 'vault.decrypted_secrets'),
         ('anon', 'vault.secrets'), ('authenticated', 'vault.secrets'), ('anon', 'public.owner_secret_drops'), ('authenticated', 'public.owner_secret_drops')) x(r, t)
   where has_table_privilege(x.r, x.t, 'SELECT');
  insert into dry values ('M8 Vault + log closed to clients', 'no SELECT for anon / authenticated', coalesce(bad, 'all closed'), bad is null);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected from dry order by ok, step;
rollback;
