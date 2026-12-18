-- Live dry-run of 20261218430000_comments_replier_role.sql («الرد على التعليقات والرسائل فقط», role key comments_replier). ONE transaction ending in ROLLBACK, run as postgres;
-- nothing is kept and NO customer data is read or printed: the key is granted to a plain reception account INSIDE this transaction only. Output: ONE table, FAILURES FIRST,
-- result PASS / FAIL first, 'actual' cut at 150 characters. Calls run AS the real role (set local role authenticated + jwt sub).
--   C1 both role checks accept the key and keep every old role   C2 a plain reception account WITHOUT the key fails the gate   C3 the same account WITH the key (extra role) passes the gate
--   C4 key-holder reaches the reply RPCs (approve / ignore on a non-existent id answer «غير متاح», not «غير مسموح»)   C5 key-holder cannot add to the approved-replies library
--   C6 key-holder cannot edit / switch a library entry   C7 key-holder cannot read or change who replies (social_agent_owns)   C8 key-holder cannot grant itself any role
--   C9 the four original roles keep the gate and the library gate (super admin)
begin;
savepoint cr_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_admin uuid; rec_uid uuid; su_uid uuid; err text; v boolean; n_old int; d1 text; d2 text;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','page_manager','approver','comments_replier'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  select xs_a.user_id into su_uid from public.admins xs_a where xs_a.active and xs_a.role = 'super_admin' and xs_a.user_id is not null order by xs_a.created_at, xs_a.id limit 1;
  if rec_admin is null or su_uid is null then raise exception 'dry-run: no plain reception / super admin account'; end if;
  -- C1 role checks
  select pg_get_constraintdef(oid) into d1 from pg_constraint where conname = 'admins_role_check' and conrelid = 'public.admins'::regclass;
  select pg_get_constraintdef(oid) into d2 from pg_constraint where conname = 'admin_extra_roles_role_check' and conrelid = 'public.admin_extra_roles'::regclass;
  insert into dry values ('C1 role checks accept the key + keep the old roles', 'both contain comments_replier, super_admin, reception, page_manager',
    (position('comments_replier' in d1) > 0)::text || '/' || (position('comments_replier' in d2) > 0)::text,
    position('comments_replier' in d1) > 0 and position('comments_replier' in d2) > 0 and position('super_admin' in d1) > 0 and position('reception' in d2) > 0 and position('page_manager' in d1) > 0);
  -- C2 without the key
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated'; v := public.social_comments_access(); execute 'reset role';
  insert into dry values ('C2 plain reception WITHOUT the key: gate closed', 'false', v::text, v = false);
  -- C3 with the key (extra role, inside this transaction only)
  insert into public.admin_extra_roles(admin_id, role) values (rec_admin, 'comments_replier');
  execute 'set local role authenticated'; v := public.social_comments_access(); execute 'reset role';
  insert into dry values ('C3 same account WITH the key: gate open', 'true', v::text, v = true);
  -- C4 reply RPCs reach their own «not available» answer (gate passed) on a non-existent id
  begin execute 'set local role authenticated'; perform public.social_comment_ignore('dry-run-no-such-id'); execute 'reset role'; err := 'ACCEPTED'; exception when others then execute 'reset role'; err := sqlerrm; end;
  d1 := err;
  begin execute 'set local role authenticated'; perform public.social_comment_approve('dry-run-no-such-id', 'x'); execute 'reset role'; err := 'ACCEPTED'; exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('C4 key-holder passes the reply gate', 'both answer «غير متاح», not «غير مسموح»', left(d1 || ' / ' || err, 150),
    position('غير مسموح' in d1) = 0 and position('غير مسموح' in err) = 0 and d1 <> 'ACCEPTED' and err <> 'ACCEPTED');
  -- C5 library add / C6 library set
  begin execute 'set local role authenticated'; perform public.social_reply_template_add('dry-run-no-such-id'); execute 'reset role'; err := 'ACCEPTED'; exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('C5 key-holder cannot add to the approved-replies library', 'غير مسموح', err, position('غير مسموح' in err) > 0);
  begin execute 'set local role authenticated'; perform public.social_reply_template_set(gen_random_uuid(), false, null); execute 'reset role'; err := 'ACCEPTED'; exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('C6 key-holder cannot edit / switch a library entry', 'غير مسموح', err, position('غير مسموح' in err) > 0);
  -- C7 who-replies switch
  begin execute 'set local role authenticated'; perform public.social_agent_owns('get', '{}'::jsonb); execute 'reset role'; err := 'ACCEPTED'; exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('C7 key-holder cannot touch who-replies', 'refused (general manager / super admin only)', err, err <> 'ACCEPTED' and position('للمدير العام' in err) > 0);
  -- C8 cannot grant itself a role
  begin execute 'set local role authenticated'; insert into public.admin_extra_roles(admin_id, role) values (rec_admin, 'super_admin'); execute 'reset role'; err := 'ACCEPTED'; exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into dry values ('C8 key-holder cannot grant itself a role', 'refused', err, err <> 'ACCEPTED');
  -- C9 the original roles
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', su_uid::text, true);
  execute 'set local role authenticated'; v := public.social_comments_access() and public.social_comments_staff(); execute 'reset role';
  insert into dry values ('C9 super admin keeps the gate + the library gate', 'true', v::text, v = true);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected from dry order by ok, step;
rollback;
