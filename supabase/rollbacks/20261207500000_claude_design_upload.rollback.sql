-- Rollback of 20261207500000_claude_design_upload: removes the Claude-only upload policy and its function.
-- Nothing else was changed by the migration (can_write_private_design, «private design upload» and the reel-cover policy
-- were never touched). Files Claude already uploaded stay where they are. No data is touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'claude design upload') then
    raise exception '20261207500000 مش متطبّق'; end if;
end $$;
drop policy "claude design upload" on storage.objects;
drop function public.claude_can_upload_design(uuid);
commit;
