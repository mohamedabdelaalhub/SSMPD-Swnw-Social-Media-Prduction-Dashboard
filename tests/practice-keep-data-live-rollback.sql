-- Live dry-run of 20261217700000_practice_keep_data — ONE transaction ending in ROLLBACK (nothing kept, nothing deleted for real).
-- As a plain RECEPTION account (docs/LIVE-TESTS.md snippet) and a super admin / GM: the current shared training space is untouched at
-- apply; the nightly job is gone (by name) and the function returns 0; 'open' twice = the same space; 'wipe' = an own fresh space with
-- the shared space's rows unchanged; a second 'wipe' purges the first own space; the manager 'reset' archives + purges every training
-- space of the branch and starts one fresh shared space; the LIVE workspace's rows never change. Output: one table + «999 all checks»;
-- a failure prints its sub-condition first (≤ 150 chars).
begin;
set local statement_timeout = '300s';
create temp table pk_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table pk_ctx(k text primary key, v text) on commit drop;
create function pg_temp.pk_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.pk(a text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_training(a);
  perform set_config('role', 'postgres', true); return coalesce(r, 'null'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
do $pre$
declare br uuid := public.default_branch_id(); cu uuid; mu uuid; sh uuid; live uuid;
begin
  select xr_a.user_id into cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  select a.user_id into mu from public.admins a where a.active and a.user_id is not null and a.role in ('super_admin','general_manager') order by a.created_at limit 1;
  sh := clinic_reception.training_current(br);
  select id into live from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from br order by created_at limit 1;
  insert into pk_ctx values ('cu', cu), ('mu', mu), ('sh', coalesce(sh::text, '')), ('live', live),
    ('sh_rows', (select count(*) from clinic_reception.patients where workspace_id = sh)::text),
    ('live_rows', ((select count(*) from clinic_reception.patients where workspace_id = live) + (select count(*) from clinic_reception.appointments where workspace_id = live))::text),
    ('cron_before', case when exists (select 1 from pg_namespace where nspname = 'cron') then 'cron' else 'no-cron' end);
  insert into pk_res(chk, ok, detail) values ('00 fixture (plain reception + manager accounts; current shared space)', cu is not null and mu is not null,
    'shared ' || left(coalesce(sh::text, 'none'), 8));
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$
declare d text;
  a constant text := E'  update clinic_reception.workspaces set training_archived_at = now() where training and training_archived_at is null and branch_id is not distinct from p_branch;\n';
  b constant text := E'      begin perform clinic_reception.training_purge(old_ws); exception when others then raise warning ''training purge skipped: %'', sqlerrm; end;\n    end loop;\n  end;\n';
begin
  if to_regclass('clinic_reception.practice_keep_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.training_reset(uuid,uuid)') is null or to_regprocedure('clinic_reception.training_purge(uuid)') is null
     or to_regprocedure('clinic_reception.training_nightly()') is null or to_regprocedure('public.clinic_reception_training(text)') is null then
    raise exception 'وضع التجربة (20261214290000 + 20261215530000) مش متطبق'; end if;
  d := pg_get_functiondef('clinic_reception.training_reset(uuid,uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then
    raise exception 'training_reset اتغيّرت (md5 %) — راجع', md5(d); end if;
end $$;

create table clinic_reception.practice_keep_saved_defs(name text primary key, def text not null);
alter table clinic_reception.practice_keep_saved_defs enable row level security;
revoke all on clinic_reception.practice_keep_saved_defs from public, anon, authenticated;
insert into clinic_reception.practice_keep_saved_defs values
  ('training_reset', pg_get_functiondef('clinic_reception.training_reset(uuid,uuid)'::regprocedure)),
  ('training_nightly', pg_get_functiondef('clinic_reception.training_nightly()'::regprocedure)),
  ('clinic_reception_training', pg_get_functiondef('public.clinic_reception_training(text)'::regprocedure));

alter table clinic_reception.workspaces add column training_owner uuid references public.admins(id);
create index workspaces_training_own on clinic_reception.workspaces(training_owner) where training and training_archived_at is null;

-- training_reset: building an OWN space (ssmpd.training_build = 'own') archives / purges nothing else
do $$
declare d text := pg_get_functiondef('clinic_reception.training_reset(uuid,uuid)'::regprocedure);
  a constant text := E'  update clinic_reception.workspaces set training_archived_at = now() where training and training_archived_at is null and branch_id is not distinct from p_branch;\n';
  b constant text := E'      begin perform clinic_reception.training_purge(old_ws); exception when others then raise warning ''training purge skipped: %'', sqlerrm; end;\n    end loop;\n  end;\n';
begin
  d := replace(d, a, E'  if coalesce(current_setting(''ssmpd.training_build'', true), '''') <> ''own'' then   -- practice_keep_data: an own space touches nothing else\n' || a);
  d := replace(d, b, b || E'  end if;\n');
  execute d;
end $$;

-- the branch's SHARED space only (an own space is never «current» for the branch)
create or replace function clinic_reception.training_current(p_branch uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select id from clinic_reception.workspaces where training and training_archived_at is null and mode = 'trial' and training_owner is null
     and branch_id is not distinct from p_branch order by created_at desc limit 1
$$;
revoke all on function clinic_reception.training_current(uuid) from public, anon, authenticated;

create function clinic_reception.training_own(p_admin uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select id from clinic_reception.workspaces where training and training_archived_at is null and mode = 'trial' and training_owner = p_admin
   order by created_at desc limit 1
$$;
revoke all on function clinic_reception.training_own(uuid) from public, anon, authenticated;

create function clinic_reception.training_build_own(p_branch uuid, p_admin uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare w uuid;
begin
  perform set_config('ssmpd.training_build', 'own', true);
  w := clinic_reception.training_reset(p_branch, p_admin);
  perform set_config('ssmpd.training_build', '', true);
  update clinic_reception.workspaces set training_owner = p_admin, name = 'مساحة التدريب بتاعتي' where id = w;
  return w;
end $$;
revoke all on function clinic_reception.training_build_own(uuid, uuid) from public, anon, authenticated;

create or replace function public.clinic_reception_training(p_action text default 'open') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); br uuid := public.default_branch_id(); w uuid; old uuid; x uuid; res jsonb; n int := 0;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if p_action = 'open' then
    perform pg_advisory_xact_lock(hashtext('ssmpd-training:' || coalesce(br::text, '-')));  -- two first openers → one space
    w := coalesce(clinic_reception.training_own(me), clinic_reception.training_current(br));
    if w is null then w := clinic_reception.training_reset(br, null); end if;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, me, array['view', 'book', 'execute', 'collect'])
      on conflict (workspace_id, admin_id) do nothing;
    return jsonb_build_object('workspace_id', w, 'training', true, 'own', exists (select 1 from clinic_reception.workspaces where id = w and training_owner = me),
      'created_at', (select created_at from clinic_reception.workspaces where id = w));
  elsif p_action = 'wipe' then   -- «🗑️ مسح الداتا كلها»: the caller's own practice data only
    perform pg_advisory_xact_lock(hashtext('ssmpd-training:' || coalesce(br::text, '-')));
    old := clinic_reception.training_own(me);
    if old is not null then
      update clinic_reception.workspaces set training_archived_at = now() where id = old;
      res := clinic_reception.training_purge(old);
    end if;
    w := clinic_reception.training_build_own(br, me);
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, me, array['view', 'book', 'execute', 'collect'])
      on conflict (workspace_id, admin_id) do nothing;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (w, me, 'training_wipe_own', w, jsonb_build_object('old', old, 'purged', res));
    return jsonb_build_object('workspace_id', w, 'wiped', true, 'purged', coalesce(res->'rows', '0'::jsonb));
  elsif p_action = 'reset' then   -- «🧹 تنظيف نظام التجربة كله»: managers, every training space of the branch, manual only
    if not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'تنظيف التجربة كله للمدير بس' using errcode = '42501'; end if;
    perform pg_advisory_xact_lock(hashtext('ssmpd-training:' || coalesce(br::text, '-')));
    update clinic_reception.workspaces set training_archived_at = now()
     where training and training_archived_at is null and mode = 'trial' and branch_id is not distinct from br;
    for x in select id from clinic_reception.workspaces where training and training_archived_at is not null and mode = 'trial' and branch_id is not distinct from br loop
      perform clinic_reception.training_purge(x); n := n + 1;
    end loop;
    w := clinic_reception.training_reset(br, me);   -- a fresh shared space (nothing left to archive)
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (w, me, 'training_clean_all', w, jsonb_build_object('purged_spaces', n));
    return jsonb_build_object('workspace_id', w, 'reset', true, 'purged_spaces', n);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_training(text) from public, anon;
grant execute on function public.clinic_reception_training(text) to authenticated;

-- no automatic deletion: the nightly job is gone and the function does nothing
create or replace function clinic_reception.training_nightly() returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  return 0;   -- practice_keep_data (owner 2026-12-17): training data is deleted only by «🗑️ مسح الداتا كلها» / «🧹 تنظيف نظام التجربة كله»
end $$;
revoke all on function clinic_reception.training_nightly() from public, anon, authenticated;
do $$ declare j boolean := false; begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then   -- by NAME only (cron.job.command is never read)
    execute 'select exists (select 1 from cron.job where jobname = ''ssmpd-training-nightly'')' into j;
    if j then execute 'select cron.unschedule(''ssmpd-training-nightly'')'; end if;
  end if;
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare cu uuid := (select v from pk_ctx where k = 'cu'); mu uuid := (select v from pk_ctx where k = 'mu');
  sh uuid := nullif((select v from pk_ctx where k = 'sh'), ''); live uuid := (select v from pk_ctx where k = 'live');
  r jsonb; r2 jsonb; w1 uuid; w2 uuid; j boolean := false; liveNow bigint;
begin
  if cu is null then return; end if;
  insert into pk_res(chk, ok, detail) values ('01 the current shared space is untouched at apply', sh is null or
    ((select training_archived_at from clinic_reception.workspaces where id = sh) is null
     and (select count(*) from clinic_reception.patients where workspace_id = sh)::text = (select v from pk_ctx where k = 'sh_rows')), left(coalesce(sh::text, 'none'), 8));
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    execute 'select exists (select 1 from cron.job where jobname = ''ssmpd-training-nightly'')' into j;
  end if;
  insert into pk_res(chk, ok, detail) values ('02 no automatic deletion: nightly job gone (by name), function returns 0',
    not j and clinic_reception.training_nightly() = 0, (select v from pk_ctx where k = 'cron_before') || ' job=' || j);
  perform pg_temp.pk_as(cu);
  r := pg_temp.pk('open'); r2 := pg_temp.pk('open');
  insert into pk_res(chk, ok, detail) values ('03 open twice = the same space (refresh / re-login)', r->>'error' is null and r->>'workspace_id' = r2->>'workspace_id',
    left(coalesce(r->>'error', r->>'workspace_id'), 150));
  r := pg_temp.pk('wipe'); w1 := (r->>'workspace_id')::uuid;
  insert into pk_res(chk, ok, detail) values ('04 wipe → an OWN fresh space (10 demo patients), shared rows unchanged', r->>'error' is null and w1 is not null and w1 is distinct from sh
    and (select count(*) from clinic_reception.patients where workspace_id = w1) = 10
    and (sh is null or (select count(*) from clinic_reception.patients where workspace_id = sh)::text = (select v from pk_ctx where k = 'sh_rows')), left(coalesce(r->>'error', r::text), 150));
  r := pg_temp.pk('open');
  insert into pk_res(chk, ok, detail) values ('05 open now returns his own space', r->>'workspace_id' = w1::text, left(coalesce(r->>'error', r::text), 150));
  r := pg_temp.pk('wipe'); w2 := (r->>'workspace_id')::uuid;
  insert into pk_res(chk, ok, detail) values ('06 second wipe purges the first own space from the server', r->>'error' is null and w2 <> w1
    and (select count(*) from clinic_reception.patients where workspace_id = w1) = 0, left(coalesce(r->>'error', r::text), 150));
  r := pg_temp.pk('reset');
  insert into pk_res(chk, ok, detail) values ('07 plain reception cannot clean the whole system', coalesce(r->>'error', '') like '%للمدير%', left(coalesce(r->>'error', r::text), 150));
  perform pg_temp.pk_as(mu);
  r := pg_temp.pk('reset');
  insert into pk_res(chk, ok, detail) values ('08 manager «تنظيف نظام التجربة كله»: every space purged, one fresh shared space', r->>'error' is null
    and (select count(*) from clinic_reception.workspaces where training and training_archived_at is null and branch_id is not distinct from public.default_branch_id()) = 1
    and (select count(*) from clinic_reception.patients where workspace_id = w2) = 0 and (sh is null or (select count(*) from clinic_reception.patients where workspace_id = sh) = 0),
    left(coalesce(r->>'error', r::text), 150));
  select (select count(*) from clinic_reception.patients where workspace_id = live) + (select count(*) from clinic_reception.appointments where workspace_id = live) into liveNow;
  insert into pk_res(chk, ok, detail) values ('09 the LIVE workspace rows never change', liveNow::text = (select v from pk_ctx where k = 'live_rows'), liveNow::text);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into pk_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 10, count(*) filter (where ok) || '/' || count(*) from pk_res;
select n, chk, ok, detail from pk_res order by n;
rollback;
