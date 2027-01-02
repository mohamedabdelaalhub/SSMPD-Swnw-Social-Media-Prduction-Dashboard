-- Rollback of 20270104416000_role_shares_save: the function as it was. No data is touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.performance_set_role_allocations(uuid,jsonb)') is null or md5(pg_get_functiondef('public.performance_set_role_allocations(uuid,jsonb)'::regprocedure)) <> 'd23fe34f2810ca47e748aec76ca449ae' then raise exception 'نص الدالة public.performance_set_role_allocations على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.performance_set_role_allocations
CREATE OR REPLACE FUNCTION public.performance_set_role_allocations(p_admin uuid, p_allocations jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare x jsonb;total numeric:=0;r text;pct numeric;
begin
  if public.my_admin_id() is null or not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'غير مصرح' using errcode='42501';end if;
  if not exists(select 1 from public.admins where id=p_admin and active) then raise exception 'الموظف غير متاح';end if;
  if coalesce(jsonb_typeof(p_allocations),'null')<>'array' then raise exception 'التوزيع غير صالح';end if;
  if jsonb_array_length(p_allocations)=0 then delete from public.performance_role_allocations where admin_id=p_admin;return;end if;
  for x in select * from jsonb_array_elements(p_allocations) loop
    r:=trim(x->>'role');pct:=(x->>'allocation_pct')::numeric;
    if pct<=0 or pct>100 or not exists(select 1 from public.admins a where a.id=p_admin and a.role=r union all select 1 from public.admin_extra_roles e where e.admin_id=p_admin and e.role=r) then raise exception 'الدور أو النسبة غير صالحين';end if;
    total:=total+pct;
  end loop;
  if abs(total-100)>0.01 then raise exception 'مجموع نسب الأدوار لازم يساوي 100%%';end if;
  delete from public.performance_role_allocations where admin_id=p_admin;
  insert into public.performance_role_allocations(admin_id,role,allocation_pct,set_by)
  select p_admin,x->>'role',(x->>'allocation_pct')::numeric,public.my_admin_id() from jsonb_array_elements(p_allocations) x;
end $function$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
