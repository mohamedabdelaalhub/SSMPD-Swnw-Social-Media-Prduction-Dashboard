-- Dry run for 20261224010000: ONE file, it contains the migration. Everything ROLLS BACK. Run as postgres.
begin;
set local lock_timeout = '3s';
-- ===== the migration =====
do $$
declare f text; d text; i int; n int; sig text;
  p text[][] := array[
    ['public.ai_clip_overview_before_money_scope(uuid)',
     $a$if public.my_role() not in ('super_admin','general_manager','designer','page_manager') then$a$,
     $b$if coalesce(public.my_role(), '') not in ('super_admin','general_manager','designer','page_manager') then$b$],
    ['public.select_video_cover(uuid,uuid)',
     $a$if me is null or public.my_role() not in ('page_manager','general_manager','super_admin') then$a$,
     $b$if me is null or coalesce(public.my_role(), '') not in ('page_manager','general_manager','super_admin') then$b$],
    ['public.clinic_reception_source_fix(uuid,text,jsonb)',
     $a$if p_action = 'approve' and exists (select 1 from clinic_reception.source_fixes x$a$,
     $b$if public.my_admin_id() is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if p_action = 'approve' and exists (select 1 from clinic_reception.source_fixes x$b$],
    ['public.clinic_finance_employee_debt(text,jsonb)',
     $a$p := coalesce(p, '{}'::jsonb);$a$,
     $b$if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);$b$],
    ['public.list_active_sono_doctors()',
     $a$where a.has_archive_view_only and a.active$a$,
     $b$where public.my_admin_id() is not null and a.has_archive_view_only and a.active$b$]];
begin
  foreach f in array array[
    'public.inventory_allocate(uuid,numeric)', 'public.inventory_allocate_at(uuid,uuid,numeric,boolean,uuid)',
    'public.inventory_available(uuid)', 'public.inventory_lot_remaining(uuid)',
    'public.inventory_location_balance(uuid,uuid,uuid,boolean)', 'public.inventory_location_cost(uuid,uuid,uuid,boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  for i in 1 .. array_length(p, 1) loop
    -- 20261218610000 may have moved the body to ro_inner (public keeps a supervisor wrapper): patch the body
    sig := p[i][1];
    if to_regprocedure(replace(sig, 'public.', 'ro_inner.')) is not null then sig := replace(sig, 'public.', 'ro_inner.'); end if;
    d := pg_get_functiondef(sig::regprocedure);
    if position(p[i][3] in d) > 0 then raise exception '% is already patched', p[i][1]; end if;
    n := (length(d) - length(replace(d, p[i][2], ''))) / length(p[i][2]);
    if n <> 1 then raise exception 'anchor in % found % times: review before applying', p[i][1], n; end if;
    execute replace(d, p[i][2], p[i][3]);
  end loop;
end $$;
-- ===== the checks =====
create temp table _r(check_name text, ok boolean) on commit drop;
insert into _r select 'closed to clients: ' || f, not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute')
  from unnest(array['public.inventory_allocate(uuid,numeric)', 'public.inventory_allocate_at(uuid,uuid,numeric,boolean,uuid)',
    'public.inventory_available(uuid)', 'public.inventory_lot_remaining(uuid)',
    'public.inventory_location_balance(uuid,uuid,uuid,boolean)', 'public.inventory_location_cost(uuid,uuid,uuid,boolean)']) f;
do $$ declare t text[]; ok boolean;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  foreach t slice 1 in array array[
    ['ai clip overview', $q$select public.ai_clip_overview(null)$q$],
    ['video cover', $q$select public.select_video_cover(gen_random_uuid(), gen_random_uuid())$q$],
    ['source fix', $q$select public.clinic_reception_source_fix(null, 'approve', '{}')$q$],
    ['employee debt', $q$select public.clinic_finance_employee_debt('review', '{}')$q$]] loop
    ok := false;
    begin
      execute 'set local role authenticated';
      execute t[2];
    exception when others then ok := sqlstate in ('42501', 'P0001');
    end;
    reset role;
    insert into _r values ('refuses a no-staff account: ' || t[1], ok);
  end loop;
end $$;
do $$ declare n int;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.list_active_sono_doctors();
  reset role;
  insert into _r values ('no rows for a no-staff account: doctors list', n = 0);
end $$;
select * from _r order by 1;
rollback;
