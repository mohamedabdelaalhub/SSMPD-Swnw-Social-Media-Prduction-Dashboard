CREATE OR REPLACE FUNCTION public.my_branch_ids()
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select case when public.my_admin_id() is null then '{}'::uuid[]
    when public.sees_all_branches() then (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active)
    else coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active
                   where ab.admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $function$
