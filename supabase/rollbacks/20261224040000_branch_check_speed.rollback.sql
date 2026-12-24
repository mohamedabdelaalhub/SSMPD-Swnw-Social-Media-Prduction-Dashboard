-- Rollback of 20261224040000_branch_check_speed: the previous bodies.
-- grant-decision: public.my_branch_ids
-- grant-decision: public.active_branch_id
-- grant-decision: public.branch_read_ids
-- grant-decision: public.patient_branch_ids
begin;
do $$
declare p text[];
begin
  foreach p slice 1 in array array[['my_branch_ids','800bd3136293e425d004f58c0472c382'], ['active_branch_id','c0f8b0a2d2918f7244b80b141eab112f'], ['branch_read_ids','dcbfb19e9321239bba19c47806349106'], ['patient_branch_ids','6cad7f7792f9fae947c4584229750d42']] loop
    if (select md5(btrim(regexp_replace(prosrc, '\s+', ' ', 'g'))) from pg_proc where oid = to_regprocedure('public.' || p[1] || '()')) is distinct from p[2] then
      raise exception 'public.%() is not the expected body: review before applying', p[1]; end if;
  end loop;
end $$;
create or replace function public.my_branch_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $fn$
  select case when public.my_admin_id() is null then '{}'::uuid[]
    when public.sees_all_branches() then (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active)
    else coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active
                   where ab.admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $fn$;
create or replace function public.active_branch_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $fn$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $fn$;
create or replace function public.branch_read_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $fn$
  select case
    when public.my_admin_id() is null then null
    when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
    else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id())
  end $fn$;
create or replace function public.patient_branch_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $fn$
  select case
    when public.my_admin_id() is null then null
    when public.has_role('super_admin') then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
    when public.has_role('financial_manager') then '{}'::uuid[]
    else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id())
  end $fn$;
notify pgrst, 'reload schema';
commit;
