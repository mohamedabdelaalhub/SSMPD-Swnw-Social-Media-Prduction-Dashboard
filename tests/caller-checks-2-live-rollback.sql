-- Dry run for 20261224010000 (append after the migration inside one transaction, or run after applying). Changes nothing.
begin;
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
