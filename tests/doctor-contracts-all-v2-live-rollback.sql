-- Live rollback dry-run for 20261130310000_doctor_contracts_all_v2.sql on the CURRENT live state (20261130300000 applied, «تجريبي» flag on
-- EMP-000059 active). ONE transaction ending with ROLLBACK; nothing kept. As a REAL finance reviewer (never «Admin Test»):
--   A) total = the table's visible count WITHOUT flagged doctors, rows = total, doctors = distinct visible doctors without flagged ones
--      (expected 540 / 48 on live), EMP-000059 not listed and in test_keys, no doctor missing; prints the new counts.
--   B) inside a SAVEPOINT the flag is removed → EMP-000059 is listed again and test_keys is empty; rolled back to the savepoint.
-- Notices print counts and doctor codes only.
begin;
do $$ begin
  if to_regprocedure('public.clinic_finance_doctor_contracts_all()') is null then raise exception 'طبّق 20261130300000_doctor_contracts_all الأول'; end if;
  if to_regclass('clinic_finance.test_flags') is null then raise exception 'طبّق «حذف سجل تجريبي» (20261109130000) الأول'; end if;
  if pg_get_functiondef('public.clinic_finance_doctor_contracts_all()'::regprocedure) like '%test_keys%' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create or replace function public.clinic_finance_doctor_contracts_all() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); reviewer boolean := clinic_finance.allowed('review');
  today date := (now() at time zone 'Africa/Cairo')::date; tk text[]; rows jsonb; r jsonb;
begin
  select coalesce(array_agg(distinct f.record_key), '{}') into tk from clinic_finance.test_flags f
   where f.record_type = 'doctor_key' and f.unflagged_at is null and f.deleted_at is null;
  with v as (select c.* from clinic_finance.doctor_contracts c
              where (reviewer or c.created_by = me or c.status = 'active') and not (c.doctor_key = any (tk)))
  select jsonb_build_object(
    'total', (select count(*) from v),
    'by_status', (select coalesce(jsonb_object_agg(status, k), '{}'::jsonb) from (select status, count(*) k from v group by status) s),
    'doctors', (select count(distinct doctor_key) from v),
    'doctors_active', (select count(distinct doctor_key) from v where status = 'active' and ended_at is null and valid_to >= today),
    'active_now', (select count(*) from v where status = 'active' and ended_at is null and valid_to >= today),
    'ending_30', (select count(*) from v where status = 'active' and ended_at is null and valid_to between today and today + 30),
    'today', today) into r;
  select coalesce(jsonb_agg(x order by x->>'doctor_name', x->>'created_at' desc), '[]'::jsonb) into rows
    from (select to_jsonb(c) x from clinic_finance.doctor_contracts c
           where (reviewer or c.created_by = me or c.status = 'active') and not (c.doctor_key = any (tk))
           order by c.created_at desc, c.id desc limit 20000) t;
  return r || jsonb_build_object('contracts', rows, 'truncated', (r->>'total')::bigint > 20000, 'test_keys', to_jsonb(tk));
end $$;
revoke all on function public.clinic_finance_doctor_contracts_all() from public, anon;
grant execute on function public.clinic_finance_doctor_contracts_all() to authenticated;

do $$
declare a record; who uuid; r jsonb; n_tab bigint; n_doc bigint; missing bigint; cn text;
begin
  for a in select ad.id, ad.user_id from public.admins ad where ad.active and ad.user_id is not null and coalesce(ad.name, '') <> 'Admin Test'
            order by (ad.role = 'super_admin'), ad.id loop
    perform set_config('request.jwt.claim.sub', a.user_id::text, true);
    if clinic_finance.allowed('view') and clinic_finance.allowed('review') then who := a.user_id; exit; end if;
  end loop;
  if who is null then raise exception 'no real finance reviewer login'; end if;
  perform set_config('request.jwt.claim.sub', who::text, true);
  select count(*), count(distinct doctor_key) into n_tab, n_doc from clinic_finance.doctor_contracts c
   where not exists (select 1 from clinic_finance.test_flags f where f.record_type = 'doctor_key' and f.record_key = c.doctor_key and f.unflagged_at is null and f.deleted_at is null);
  execute 'set local role authenticated';
  r := public.clinic_finance_doctor_contracts_all();
  execute 'reset role';
  select count(*) into missing from (select distinct doctor_key from clinic_finance.doctor_contracts c
    where not exists (select 1 from clinic_finance.test_flags f where f.record_type = 'doctor_key' and f.record_key = c.doctor_key and f.unflagged_at is null and f.deleted_at is null)
    except select x->>'doctor_key' from jsonb_array_elements(r->'contracts') x) m;
  raise notice 'A: total % (table without flagged %), rows %, doctors % (table %), missing %, by_status %, active_now %, ending_30 %, doctors_active %, test_keys %',
    r->>'total', n_tab, jsonb_array_length(r->'contracts'), r->>'doctors', n_doc, missing, r->'by_status', r->>'active_now', r->>'ending_30', r->>'doctors_active', r->'test_keys';
  if (r->>'total')::bigint <> n_tab or jsonb_array_length(r->'contracts') <> n_tab or (r->>'doctors')::bigint <> n_doc or missing <> 0 then raise exception 'A: the list is not complete'; end if;
  if not (r->'test_keys') ? 'EMP-000059' or exists (select 1 from jsonb_array_elements(r->'contracts') x where x->>'doctor_key' = 'EMP-000059') then raise exception 'A: EMP-000059 is not hidden'; end if;
  -- B) removing the flag shows the doctor again
  begin
    update clinic_finance.test_flags set unflagged_at = now() where record_type = 'doctor_key' and record_key = 'EMP-000059' and unflagged_at is null and deleted_at is null;
    execute 'set local role authenticated';
    r := public.clinic_finance_doctor_contracts_all();
    execute 'reset role';
    raise notice 'B: without the flag — total %, doctors %, EMP-000059 rows %, test_keys %', r->>'total', r->>'doctors',
      (select count(*) from jsonb_array_elements(r->'contracts') x where x->>'doctor_key' = 'EMP-000059'), r->'test_keys';
    if not exists (select 1 from jsonb_array_elements(r->'contracts') x where x->>'doctor_key' = 'EMP-000059') then raise exception 'B: EMP-000059 did not come back'; end if;
    raise exception 'SCENARIO_DONE';
  exception when others then if sqlerrm <> 'SCENARIO_DONE' then get stacked diagnostics cn = constraint_name; execute 'reset role'; raise exception 'B: % [%]', sqlerrm, cn; end if; end;
  if not exists (select 1 from clinic_finance.test_flags where record_type = 'doctor_key' and record_key = 'EMP-000059' and unflagged_at is null and deleted_at is null) then raise exception 'flag not restored after B'; end if;
  raise notice 'ALL SCENARIOS PASSED';
end $$;
rollback;
