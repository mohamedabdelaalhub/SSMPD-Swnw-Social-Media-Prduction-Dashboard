-- Rollback for 20261210120000_branch_visibility.sql: public.sees_all_branches and public.report_gl get back the EXACT bodies they had
-- (saved in public.branch_visibility_saved_defs) — the general manager sees every branch again, reports are no longer scoped by person.
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('public.branch_visibility_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from public.branch_visibility_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from public.branch_visibility_saved_defs order by name loop execute r.def; end loop;
end $$;
drop table public.branch_visibility_saved_defs;
notify pgrst, 'reload schema';
commit;
