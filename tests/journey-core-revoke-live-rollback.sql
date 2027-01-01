-- Live dry-run of 20261218450000_journey_core_revoke.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept, no patient data
-- is read or printed (every call uses a random workspace id, so no row can match). Output: ONE table, FAILURES FIRST.
-- Calls run AS a real plain nursing account (set local role authenticated + jwt sub; docs/LIVE-TESTS.md plain-admin pick).
--   J1 before: the core is executable by authenticated (the hole)       J2 after: authenticated has no EXECUTE on the core
--   J3 after: a direct core call by the nursing account is refused with «permission denied» (42501) before the body runs
--   J4 after: the public wrapper still runs its body for that account (refused by the role rules / workspace, not by a missing grant)
--   J5 after: anon still has no EXECUTE on either function
begin;
savepoint jc_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean);
insert into dry select 'J1 before: authenticated can execute the core', 'true',
  has_function_privilege('authenticated', 'public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)', 'execute')::text,
  has_function_privilege('authenticated', 'public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)', 'execute');
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
do $$ begin
  if to_regprocedure('public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)') is null then
    raise exception 'دوال رحلة المريض مش موجودة — راجع'; end if;
end $$;
revoke all on function public.clinic_reception_journey_command_core(uuid, text, jsonb, uuid) from public, anon, authenticated;
do $$ begin
  if has_function_privilege('authenticated', 'public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)', 'execute') then
    raise exception 'core still executable by authenticated'; end if;
  if not has_function_privilege('authenticated', 'public.clinic_reception_journey_command(uuid,text,jsonb,uuid)', 'execute') then
    raise exception 'the public wrapper lost its grant'; end if;
end $$;
-- >>> END migration body <<<
do $t$
declare nur_admin uuid; nur_uid uuid; err text; st text; v boolean;
begin
  v := has_function_privilege('authenticated', 'public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)', 'execute');
  insert into dry values ('J2 after: authenticated cannot execute the core', 'false', v::text, v = false);

  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'nursing', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into nur_admin, nur_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'nursing' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if nur_admin is null then raise exception 'no plain nursing account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', nur_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', nur_uid::text, true);

  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_journey_command_core(gen_random_uuid(), 'priority', '{}'::jsonb, gen_random_uuid());
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('J3 after: direct core call refused (no grant)', '42501 permission denied', st || ' ' || err,
    st = '42501' and err ilike 'permission denied for function%');

  begin
    execute 'set local role authenticated';
    perform public.clinic_reception_journey_command(gen_random_uuid(), 'priority', '{}'::jsonb, gen_random_uuid());
    execute 'reset role'; err := 'ACCEPTED'; st := '';
  exception when others then execute 'reset role'; err := sqlerrm; st := sqlstate; end;
  insert into dry values ('J4 after: wrapper still runs its body (refused inside, not by grant)', 'error that is not «permission denied for function»',
    st || ' ' || err, err <> 'ACCEPTED' and err not ilike 'permission denied for function%');

  v := has_function_privilege('anon', 'public.clinic_reception_journey_command_core(uuid,text,jsonb,uuid)', 'execute')
    or has_function_privilege('anon', 'public.clinic_reception_journey_command(uuid,text,jsonb,uuid)', 'execute');
  insert into dry values ('J5 anon has no EXECUTE on core or wrapper', 'false', v::text, v = false);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 150) actual, left(expected, 60) expected from dry order by ok, step;
rollback;
