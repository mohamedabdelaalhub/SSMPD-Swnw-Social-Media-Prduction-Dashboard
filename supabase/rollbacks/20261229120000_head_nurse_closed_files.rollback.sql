-- Rollback of 20261229120000_head_nurse_closed_files.sql: head nursing opens the three kinds again, as in 20261227160000 / 170000.
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $patch$
declare r record; f regprocedure; d text;
begin
  for r in select * from (values
    ('public.psychology_archive_ok()', 'not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'') or public.has_role(''head_nursing''))',
      '(public.has_role(''head_nursing'') or not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'')))'),
    ('psychcare.psychology_own()', 'not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'') or public.has_role(''head_nursing''))',
      'not (public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing''))'),
    ('public.medical_file_history(uuid,bigint)', '(public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'') or public.has_role(''head_nursing'')) and not public.can_manage_all_content()',
      '(public.has_role(''reception'') or public.has_role(''customer_service'') or public.has_role(''nursing'')) and not public.can_manage_all_content() and not public.has_role(''head_nursing'')')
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
