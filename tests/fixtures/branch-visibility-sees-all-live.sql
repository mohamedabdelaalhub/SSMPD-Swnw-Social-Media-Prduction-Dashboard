CREATE OR REPLACE FUNCTION public.sees_all_branches()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager')) $function$
