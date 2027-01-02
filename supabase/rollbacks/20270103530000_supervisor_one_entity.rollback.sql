-- Rollback of 20270103530000_supervisor_one_entity: every function gets its previous text back, exactly. Refused while an account holds the role.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare f record; m text; begin
  if to_regprocedure('public.system_supervisor_set(uuid,uuid)') is null then raise exception 'الملف غير مطبَّق'; end if;
  if exists (select 1 from public.admins where role = 'system_supervisor') then raise exception 'يوجد حساب بدور «مشرف النظام». غيّر دوره أولًا'; end if;
  for f in select * from ro_inner.one_entity_saved_defs loop
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m is distinct from f.after_md5 then raise exception 'الدالة % تغيرت بعد هذا الملف. لم يُرجَع شيء', f.sig; end if;
    execute f.def;
  end loop;
end $$;
drop trigger ro_supervisor_branch_guard on public.admin_branches;
drop function public.ro_supervisor_branch_guard(), public.system_supervisor_set(uuid, uuid), public.ro_sup_branch(uuid);
drop function ro_inner.clinic_reception_workspaces();
drop table ro_inner.one_entity_saved_defs;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
