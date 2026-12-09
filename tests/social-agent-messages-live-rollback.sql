-- Live check for supabase/migrations/20261207870000_social_agent_messages.sql — SELF-CONTAINED (docs/LIVE-TESTS.md):
-- one begin, the migration body pasted verbatim (without its own begin/commit), real-role checks with PASS/FAIL notices, rollback.
-- Checks: the seed exists; if the row already existed its value is unchanged; autopilot is untouched; a plain page_manager reads it
-- through RLS; a signed-in user cannot write it.
begin;

create temp table _agent_before on commit drop as
  select (select value from public.social_settings where key = 'agent_messages') as agent_v,
         (select value from public.social_settings where key = 'autopilot') as auto_v;
grant select on _agent_before to authenticated;

do $$ begin
  if to_regclass('public.social_settings') is null then raise exception 'social_settings غير موجود'; end if;
end $$;

insert into public.social_settings(key, value)
values ('agent_messages', '{"sono":false,"dr_dina":false}'::jsonb)
on conflict (key) do nothing;

do $$
declare
  fails int := 0; v jsonb; b record; pm_admin uuid; pm_uid uuid; seen int; wrote boolean := false;
begin
  select * into b from _agent_before;
  select value into v from public.social_settings where key = 'agent_messages';
  if v is null then fails := fails + 1; raise notice 'FAIL agent_messages row missing';
  elsif b.agent_v is null and v = '{"sono":false,"dr_dina":false}'::jsonb then raise notice 'PASS seeded both pages false';
  elsif b.agent_v is not null and v = b.agent_v then raise notice 'PASS existing value kept: %', v;
  else fails := fails + 1; raise notice 'FAIL unexpected value %', v; end if;
  if (select value from public.social_settings where key = 'autopilot') is not distinct from b.auto_v then raise notice 'PASS autopilot untouched';
  else fails := fails + 1; raise notice 'FAIL autopilot changed'; end if;

  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'page_manager', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into pm_admin, pm_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'page_manager' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if pm_admin is null then raise exception 'no plain page_manager account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pm_uid::text, true);
  execute 'set local role authenticated';
  select count(*) into seen from public.social_settings where key = 'agent_messages';
  if seen = 1 then raise notice 'PASS page_manager reads agent_messages'; else fails := fails + 1; raise notice 'FAIL page_manager cannot read agent_messages'; end if;
  begin
    update public.social_settings set value = '{"sono":true,"dr_dina":true}'::jsonb where key = 'agent_messages';
    get diagnostics seen = row_count;
    wrote := seen > 0;
  exception when others then wrote := false;
  end;
  if wrote then fails := fails + 1; raise notice 'FAIL page_manager could change agent_messages'; else raise notice 'PASS page_manager cannot change agent_messages'; end if;
  execute 'reset role';

  if fails = 0 then raise notice 'PASS all agent_messages checks'; else raise notice 'FAIL % agent_messages check(s)', fails; end if;
end $$;

rollback;
