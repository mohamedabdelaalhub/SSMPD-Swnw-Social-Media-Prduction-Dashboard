-- «وضع التجربة» keeps its data until someone deletes it by hand (owner 2026-12-17: «عايز في وضع التجربة لما الموظف يعمل ريفرش ما
-- يمسحش كل الداتا، ومش عايز الداتا تتمسح اوتوماتيك … يبقى في زرار مسح الداتا وتنظيف السيرفر» + decisions «حط زرار للمدير ينضف النظام
-- كله، وسيب المساحات اللي شغالة دلوقتي بس ضيف فيها الزرار»; mockup docs/ui-references/mockups/practice-keep-data.html, PR #1545).
--   * NO automatic deletion any more: the pg_cron job 'ssmpd-training-nightly' is unscheduled BY NAME (cron.job is read by jobname only)
--     and clinic_reception.training_nightly() does nothing (previous body saved → the rollback restores it and schedules the job again).
--   * The current training spaces stay exactly as they are (nothing archived, nothing purged at apply).
--   * workspaces.training_owner: null = the branch's shared space (as today); an admin id = that employee's OWN training space.
--   * public.clinic_reception_training:
--       'open'  → the caller's own space when he has one, else the branch's shared space (as today), else a new shared one;
--       'wipe'  → «🗑️ مسح الداتا كلها», ANY active employee, HIS data only: his own space is archived + purged from the server and he
--                 gets a fresh own space; when he was still in the shared space (mixed with colleagues' practice) he gets a fresh own
--                 space and the shared one is left untouched for the others (only the manager clean below removes it);
--       'reset' → «🧹 تنظيف نظام التجربة كله», super admin / general manager only: EVERY training space of the branch (shared and own)
--                 is archived and purged, and a fresh shared space starts. Manual only. Audited.
--   * clinic_reception.training_reset gets one guard (anchors counted once, previous body saved): when it builds an OWN space it does not
--     archive / purge anything else.
-- Rollback: supabase/rollbacks/20261217700000_practice_keep_data.rollback.sql — live dry-run: tests/practice-keep-data-live-rollback.sql
begin;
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
commit;
