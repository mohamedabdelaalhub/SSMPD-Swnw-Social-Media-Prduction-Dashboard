-- Live dry-run of 20261229120000_head_nurse_closed_files.sql and its rollback. Everything is undone at the end; counts only, never a name.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table _a(phase text, id uuid, w boolean, o boolean) on commit drop;
create function pg_temp.take(p text) returns void language plpgsql as $$ declare r record; begin
  for r in select id, user_id from public.admins where active and user_id is not null loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', r.user_id::text, true);
    insert into _a values (p, r.id, public.psychology_archive_ok(), psychcare.psychology_own());
  end loop; perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true); end $$;
create temp table _f on commit drop as select oid::regprocedure::text f, md5(pg_get_functiondef(oid)) m, proacl::text a from pg_proc where prokind = 'f' and pronamespace in ('public'::regnamespace, 'psychcare'::regnamespace);
select pg_temp.take('before');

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


select pg_temp.take('after');
select case when count(*) = 3 then 'PASS' else 'FAIL' end, 'functions changed', count(*) from _f join pg_proc p on p.oid = _f.f::regprocedure where md5(pg_get_functiondef(p.oid)) <> _f.m;
select case when count(*) = 0 then 'PASS' else 'FAIL' end, 'function rights changed', count(*) from _f join pg_proc p on p.oid = _f.f::regprocedure where p.proacl::text is distinct from _f.a;
create temp table _h on commit drop as select a.id from public.admins a where a.role = 'head_nursing' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'head_nursing');
select 'INFO', 'accounts whose answer changed', count(*), 'of', (select count(*) from _a where phase = 'before') from _a b join _a n on n.id = b.id and n.phase = 'after' where b.phase = 'before' and (b.w, b.o) is distinct from (n.w, n.o);
select case when count(*) = 0 then 'PASS' else 'FAIL' end, 'changed without the head nurse role', count(*) from _a b join _a n on n.id = b.id and n.phase = 'after' where b.phase = 'before' and (b.w, b.o) is distinct from (n.w, n.o) and b.id not in (select id from _h);
select case when count(*) = 0 then 'PASS' else 'FAIL' end, 'someone gained', count(*) from _a b join _a n on n.id = b.id and n.phase = 'after' where b.phase = 'before' and ((n.w and not b.w) or (n.o and not b.o));
select 'INFO', 'head nurses still open through a manager role', count(*) from _a where phase = 'after' and w and id in (select id from _h);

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


select case when count(*) = 0 then 'PASS' else 'FAIL' end, 'the rollback is exact', count(*) from _f join pg_proc p on p.oid = _f.f::regprocedure where md5(pg_get_functiondef(p.oid)) <> _f.m or p.proacl::text is distinct from _f.a;
rollback;
