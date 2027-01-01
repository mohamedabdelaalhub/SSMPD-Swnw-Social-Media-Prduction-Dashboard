-- Rollback of 20261226080000_claude_ask_docs: the new table, three functions and the storage rule go. Questions, answers and the files in the bucket stay (nobody but the server opens them).
-- With question files present set swnw.claude_ask_docs_drop = 'yes' first.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.question_docs') is null then raise exception 'الملف مش مطبق'; end if;
  if exists (select 1 from modreq.question_docs) and coalesce(current_setting('swnw.claude_ask_docs_drop', true), '') <> 'yes' then raise exception 'فيه أسئلة معاها ملفات، والربط ده هيضيع. خد نسخة الأول'; end if;
end $$;
drop policy claude_question_doc_select on storage.objects;
drop function public.claude_question_doc_allowed(text), public.claude_question_docs(boolean), modreq.ask_files(uuid, text, jsonb, text, text[], boolean, text[], bigint);
drop table modreq.question_docs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
