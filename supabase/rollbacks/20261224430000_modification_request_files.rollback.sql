-- Rollback of 20261224430000_modification_request_files: the calls with files, the list of files and the storage rules go. Requests, answers and pictures stay.
-- It stops when a file is attached: set swnw.modreq_files_drop = 'yes' first to lose the list (names and which request). The bucket and the files in it stay,
-- private, and nobody but the server can open them then (storage does not allow deleting them by SQL). Undo this file before 20261224370000.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.files') is null then raise exception 'الملف مش مطبق'; end if;
  if exists (select 1 from modreq.files) and coalesce(current_setting('swnw.modreq_files_drop', true), '') <> 'yes' then raise exception 'فيه ملفات مربوطة بطلبات، والربط ده هيضيع — خد نسخة الأول'; end if;
end $$;
drop policy modification_request_files_insert on storage.objects;
drop policy modification_request_files_select on storage.objects;
drop function public.modification_request_files(boolean), public.claude_question_answer_files(uuid, text, text, text, jsonb), public.modification_request_still_files(uuid, text, timestamptz, jsonb),
  public.modification_request_submit_files(jsonb, jsonb), modreq.files_attach(jsonb, uuid, bigint, uuid), public.modification_request_attachment_allowed(text, boolean), modreq.file_mime(text);
drop table modreq.files;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
