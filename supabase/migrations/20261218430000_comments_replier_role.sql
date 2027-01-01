-- 20261218430000 «الرد على التعليقات والرسائل فقط» — new role key comments_replier (owner 2026-12-18 «عايز اوبشن ادي اكسيس لمستخدمين على الرد على
-- التعليقات والرسائل في الداشبورد فقط مش كل تاب المحتوى», mockup approved in the main chat; main chat 10).
--   * admins.role and admin_extra_roles.role accept 'comments_replier' (both checks rebuilt from their LIVE value lists + the new key, so no live role is dropped);
--   * public.social_comments_access() = the old four roles OR comments_replier. That ONE function already guards: RLS SELECT on social_comments / social_messages /
--     social_settings / social_reply_templates / messenger_flow_state / post_insights and the RPCs social_comment_approve, social_comment_ignore,
--     social_reply_template_add / _set, social_alert_resolve, social_conversation_lead / _create. Nothing else in the database tests the new key, so a user with it
--     (alone, or on top of any base role) still gets «غير مسموح» from production / review / design / publish / Meta Ads / media buyer / admin paths and from
--     social_agent_owns (autopilot / who-replies switches = general manager + super admin only, unchanged).
--   * the edge function meta-comments gets the same key for the staff REPLY actions (separate deploy script).
-- Nothing removed. Rollback: supabase/rollbacks/20261218430000_comments_replier_role.rollback.sql (also removes the key from any user that already has it).
-- Live dry-run (rolled back): tests/comments-replier-live-rollback.sql   PGlite: tests/comments-replier-sql.cjs
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.social_comments_access()') is null then raise exception 'social_comments_access() missing — check the order'; end if;
  if position('comments_replier' in pg_get_functiondef('public.social_comments_access()'::regprocedure)) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- 1. role checks (rebuilt from the live list + comments_replier)
do $$
declare t text; c text; d text; vals text[];
begin
  foreach t in array array['public.admins:admins_role_check', 'public.admin_extra_roles:admin_extra_roles_role_check'] loop
    c := split_part(t, ':', 2);
    select pg_get_constraintdef(oid) into d from pg_constraint where conname = c and conrelid = split_part(t, ':', 1)::regclass;
    if d is null then raise exception 'constraint % not found', c; end if;
    -- the live definition is either ARRAY['a'::text, …] (original) or '{a,b,…}'::text[] (rebuilt by a later migration): read both
    if d ~ '''\{[^}]*\}''' then vals := string_to_array(substring(d from '''\{([^}]*)\}'''), ',');
    else select array_agg(distinct m[1] order by m[1]) into vals from regexp_matches(d, '''([a-z_]+)''', 'g') m; end if;
    if not 'page_manager' = any(vals) then raise exception 'unexpected % definition', c; end if;
    vals := array(select distinct x from unnest(vals || array['comments_replier']) x order by 1);
    execute format('alter table %s drop constraint %I', split_part(t, ':', 1), c);
    execute format('alter table %s add constraint %I check (role = any (%L::text[]))', split_part(t, ':', 1), c, vals);
  end loop;
end $$;

-- 2. the one gate of the comments / messages screen
create or replace function public.social_comments_access() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('approver') or public.has_role('page_manager') or public.has_role('comments_replier');
$$;
revoke all on function public.social_comments_access() from public, anon;
grant execute on function public.social_comments_access() to authenticated;

-- 3. the approved-replies LIBRARY (templates that answer new comments automatically) stays with the four original roles: a comments_replier can read it but not add / edit / switch
--    entries (public.social_comments_staff() = the original gate; the two template RPCs are patched in place from their live definitions)
create function public.social_comments_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('approver') or public.has_role('page_manager');
$$;
revoke all on function public.social_comments_staff() from public, anon;
grant execute on function public.social_comments_staff() to authenticated;
do $$
declare r record; n int := 0;
begin
  for r in select p.oid from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname in ('social_reply_template_add', 'social_reply_template_set') and position('public.social_comments_access()' in p.prosrc) > 0 loop
    execute replace(pg_get_functiondef(r.oid), 'public.social_comments_access()', 'public.social_comments_staff()');
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'expected to patch exactly 2 template functions, patched %', n; end if;
end $$;

notify pgrst, 'reload schema';
commit;
