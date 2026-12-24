-- The branch check is faster, the answers are the same. The four functions were SQL with a fixed search_path and SECURITY DEFINER, so they
-- are never inlined and each call plans its body again; they also called each other several times for the same value, so one
-- branch_read_ids() ran dozens of functions. Now plpgsql (plans kept per connection) and each value is worked out once.
-- create or replace keeps owner and grants.
-- grant-decision: public.my_branch_ids
-- grant-decision: public.active_branch_id
-- grant-decision: public.branch_read_ids
-- grant-decision: public.patient_branch_ids
begin;
do $$
declare p text[];
begin
  foreach p slice 1 in array array[['my_branch_ids','7c8f0b4fee6b3b10414a36f489ba7674'], ['active_branch_id','f34c4faf3568f5588d4108e107c9af45'], ['branch_read_ids','89a942ac0222835ac2fa655f9ecae661'], ['patient_branch_ids','7f6d509a241a316209987904e6619f83']] loop
    if (select md5(btrim(regexp_replace(prosrc, '\s+', ' ', 'g'))) from pg_proc where oid = to_regprocedure('public.' || p[1] || '()')) is distinct from p[2] then
      raise exception 'public.%() is not the expected body: review before applying', p[1]; end if;
  end loop;
end $$;
create or replace function public.my_branch_ids() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare me uuid := public.my_admin_id();
begin
  if me is null then return '{}'::uuid[]; end if;
  if public.sees_all_branches() then return (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active); end if;
  return coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active
                    where ab.admin_id = me), array[public.default_branch_id()]);
end$fn$;
create or replace function public.active_branch_id() returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare me uuid := public.my_admin_id(); mine uuid[] := public.my_branch_ids(); picked uuid;
begin
  select a.branch_id into picked from public.admin_active_branch a where a.admin_id = me and a.branch_id = any(mine);
  return coalesce(picked, case when cardinality(mine) = 1 then mine[1] end);
end$fn$;
create or replace function public.branch_read_ids() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare one uuid;
begin
  if public.my_admin_id() is null then return null; end if;
  one := public.active_branch_id();
  if public.sees_all_branches() then return case when one is null then null else array[one] end; end if;
  return (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where one is null or x = one);
end$fn$;
create or replace function public.patient_branch_ids() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
declare one uuid;
begin
  if public.my_admin_id() is null then return null; end if;
  if public.has_role('super_admin') then one := public.active_branch_id(); return case when one is null then null else array[one] end; end if;
  if public.has_role('financial_manager') then return '{}'::uuid[]; end if;
  one := public.active_branch_id();
  return (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where one is null or x = one);
end$fn$;
notify pgrst, 'reload schema';
commit;
