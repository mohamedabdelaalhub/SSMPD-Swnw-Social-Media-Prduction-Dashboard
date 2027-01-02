-- Swnw and every branch: the role «رئيس التمريض» no longer opens the content of psychology, speech therapy and behaviour modification (owner 2026-12-29: «موافق»).
--   Before (20261227160000 / 170000): reception, customer service and nursing were closed, head nursing was open together with an archive flag.
--   After : head nursing is closed like nursing. A super admin or general manager who is also head nursing keeps it through that other role.
--   Unchanged: the rest of the medical file, the skills forms, the stores, the nursing screens, and every other role. Three functions, one anchored change each; rights stay.
-- Rollback: supabase/rollbacks/20261229120000_head_nurse_closed_files.rollback.sql · Test: tests/head-nurse-closed-files-sql.cjs · Live dry-run: tests/head-nurse-closed-files-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $patch$
declare r record; f regprocedure; d text;
begin
  for r in select * from (values
    ('public.psychology_archive_ok()', '(public.has_role(''head_nursing'') or not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'')))',
      'not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'') or public.has_role(''head_nursing''))'),
    ('psychcare.psychology_own()', 'not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing''))',
      'not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'') or public.has_role(''head_nursing''))'),
    ('public.medical_file_history(uuid,bigint)', '(public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'')) and not public.can_manage_all_content() and not public.has_role(''head_nursing'')',
      '(public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'') or public.has_role(''head_nursing'')) and not public.can_manage_all_content()')
  ) v(sig, a, b) loop
    f := to_regprocedure(r.sig); if f is null then raise exception 'الدالة % غير موجودة', r.sig; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 'نص % مختلف عن المتوقع', r.sig; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $patch$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
