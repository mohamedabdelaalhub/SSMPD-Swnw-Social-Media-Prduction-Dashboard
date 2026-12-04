-- Live dry-run for 20261205260000_ec_google_client.sql («إعداد ربط جوجل»). ONE transaction ending in ROLLBACK, run as postgres. Nothing
-- is kept (no secret stays in the vault). Real accounts: the first active primary super admin (owner) and financial_manager Mahmoud.
-- Expected: FM refused (42501); SA status = not set; SA set with DRY-RUN values → status «set» with no value in the answer; an audit
-- row without the values; a signed-in SA cannot call ec_google_client_get; service_role gets both values; rollback body removes all.
begin;
select set_config('gc_live.in_txn', 'yes', true);
create temp table gc_res(n serial, step text, ok boolean, detail text);
grant select, insert on gc_res to authenticated, service_role; grant usage on sequence gc_res_n_seq to authenticated, service_role;
do $p$ begin
  if current_setting('gc_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  if exists (select 1 from vault.secrets where name in ('swnw_ec_google_client_id', 'swnw_ec_google_client_secret')) then raise exception 'الأسرار موجودة قبل كده — راجع قبل التجربة'; end if;
end $p$;

-- >>> body >>>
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
-- <<< body <<<

do $t$
declare sa uuid := (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1); fm uuid := (select a.user_id from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at limit 1); v jsonb; e text; ok boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', fm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm::text, true);
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.ec_google_client('status'); exception when others then ok := sqlstate = '42501'; e := sqlstate || ' ' || left(sqlerrm, 60); end;
  execute 'reset role';
  insert into gc_res(step, ok, detail) values ('financial manager refused', ok, coalesce(e, 'ALLOWED'));
  perform set_config('request.jwt.claims', json_build_object('sub', sa, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  v := public.ec_google_client('status');
  execute 'reset role';
  insert into gc_res(step, ok, detail) values ('owner status before = not set', not (v->>'client_id_set')::boolean and not (v->>'client_secret_set')::boolean, v::text);
  execute 'set local role authenticated'; e := null;
  begin v := public.ec_google_client('set', '{"client_id":"000000000000-dryrun.apps.googleusercontent.com","client_secret":"DRYRUN-secret-123"}');
  exception when others then e := left(sqlerrm, 120); end;
  execute 'reset role';
  insert into gc_res(step, ok, detail) values ('owner saves both', e is null and (v->>'client_id_set')::boolean and (v->>'client_secret_set')::boolean
    and position('DRYRUN' in v::text) = 0 and position('dryrun' in v::text) = 0, coalesce(e, v::text));
  insert into gc_res(step, ok, detail) select 'audit row without the values', count(*) = 1 and bool_and(position('DRYRUN' in detail::text) = 0), count(*) || ' row(s)'
    from clinic_finance.audit where action = 'ec_google_client_set' and created_at = now();
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.ec_google_client_get(); exception when others then ok := true; e := left(sqlerrm, 60); end;
  execute 'reset role';
  insert into gc_res(step, ok, detail) values ('signed-in owner cannot read the values', ok, coalesce(e, 'ALLOWED'));
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true); perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role service_role'; v := public.ec_google_client_get(); execute 'reset role';
  insert into gc_res(step, ok, detail) values ('edge functions (service role) read both', v->>'client_id' = '000000000000-dryrun.apps.googleusercontent.com' and v->>'client_secret' = 'DRYRUN-secret-123', 'ok');
  perform set_config('request.jwt.claims', '', true);
end $t$;

-- rollback body
drop function public.ec_google_client(text, jsonb);
drop function public.ec_google_client_get();
delete from vault.secrets where name in ('swnw_ec_google_client_id', 'swnw_ec_google_client_secret');

insert into gc_res(step, ok, detail) select 'rollback body removes functions and secrets',
  to_regprocedure('public.ec_google_client(text,jsonb)') is null and to_regprocedure('public.ec_google_client_get()') is null
  and not exists (select 1 from vault.secrets where name in ('swnw_ec_google_client_id', 'swnw_ec_google_client_secret')), 'gone';
select step, ok, detail from gc_res order by n;
select 'VERDICT' v, count(*) filter (where ok) || '/' || count(*) passed, bool_and(ok) all_ok from gc_res;
rollback;
