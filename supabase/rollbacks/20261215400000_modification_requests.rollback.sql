-- Rollback of 20261215400000_modification_requests.sql («طلب تعديل» → إيميل Muse). DROPS every modification request and its status
-- history (export them first if needed). The screenshots stay in the private bucket 'modification-requests' (live refuses DELETE on
-- storage tables; remove them from the Storage API if wanted); only the bucket's policies are dropped, so nobody can read or add more.
begin;
drop policy if exists modification_requests_insert on storage.objects;
drop policy if exists modification_requests_select on storage.objects;
drop function if exists public.modification_request_file_allowed(text, boolean);
drop function if exists public.modification_request_submit(jsonb);
drop function if exists public.modification_request_mine();
drop function if exists public.modification_request_notify_allowed(uuid);
drop function if exists public.modification_request_list(text);
drop function if exists public.modification_request_set_status(uuid, text, text);
drop function if exists public.modification_request_requeue(uuid);
drop function if exists public.modification_request_mail_claim(uuid);
drop function if exists public.modification_request_mail_result(uuid, uuid, boolean, text);
drop schema if exists modreq cascade;
notify pgrst, 'reload schema';
commit;
