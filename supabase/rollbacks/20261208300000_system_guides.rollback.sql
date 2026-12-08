-- Rollback of 20261208300000_system_guides.sql («دليل النظام»). The bucket's files are left in Storage (delete them by hand if wanted).
begin;
drop policy if exists system_guides_files_select on storage.objects;
drop function if exists public.upsert_system_guide(jsonb, boolean);
drop function if exists public.guide_reads_matrix(text, text, int, int);
drop function if exists public.guide_page_urls(uuid, int, int);
drop function if exists public.mark_guide_read(uuid, int);
drop function if exists public.system_guide_file_allowed(text);
drop table if exists public.guide_reads;
drop table if exists public.system_guides;
drop function if exists public.system_guide_visible(text[], boolean);
delete from storage.buckets where id = 'system-guides' and not exists (select 1 from storage.objects o where o.bucket_id = 'system-guides');
commit;
