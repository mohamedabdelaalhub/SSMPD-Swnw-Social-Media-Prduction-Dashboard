-- Rollback for 20261229400000_reports_branch_lock.sql: every function gets its previous text back, exactly. No data was changed.
begin;
set local lock_timeout = '5s';
do $$
declare f record; m text;
begin
  if to_regclass('public.reports_branch_lock_saved_defs') is null then raise exception 'الملف غير مطبَّق'; end if;
  for f in select * from public.reports_branch_lock_saved_defs loop
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m is distinct from f.after_md5 then raise exception 'الدالة % تغيرت بعد هذا الملف. لم يُرجَع شيء', f.sig; end if;
    execute f.def;
  end loop;
end $$;
drop function public.report_branch_for(uuid), public.report_locations_for(uuid), public.report_branch_locked();
drop table public.reports_branch_lock_saved_defs;
notify pgrst, 'reload schema';
commit;
