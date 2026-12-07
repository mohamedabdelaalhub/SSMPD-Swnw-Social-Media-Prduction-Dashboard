-- Rollback of 20261207600000_claude_design_upload: puts back the exact saved bodies of save_private_design_version() and
-- save_private_carousel(), then removes the Claude-only upload policy, its function and the saved-bodies table.
-- can_write_private_design(), «private design upload» and the reel-cover policy were never touched. Files and design versions
-- Claude already saved stay. No data is touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'claude design upload')
     or to_regclass('public.claude_design_upload_saved_defs') is null then
    raise exception '20261207600000 مش متطبّق'; end if;
  if (select count(*) from public.claude_design_upload_saved_defs) <> 2 then
    raise exception '20261207600000: the two saved function bodies are missing — restore them by hand'; end if;
end $$;
do $$
declare r record;
begin
  for r in select name, def from public.claude_design_upload_saved_defs order by name loop
    execute r.def;
  end loop;
end $$;
drop policy "claude design upload" on storage.objects;
drop function public.claude_can_upload_design(uuid);
drop table public.claude_design_upload_saved_defs;
commit;
