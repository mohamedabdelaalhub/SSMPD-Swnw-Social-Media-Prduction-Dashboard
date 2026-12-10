CREATE OR REPLACE FUNCTION public.can_see_branch(p_branch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select p_branch = any(public.my_branch_ids()) $function$
