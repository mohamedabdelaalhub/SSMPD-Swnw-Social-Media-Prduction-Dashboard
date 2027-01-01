-- Support questions: the text of a question is no longer held to 500 letters (owner 2026-12-29). The only bound left is technical: 20,000 letters.
--   The 500 came with the first version (20261224290000), chosen by us to keep questions short; answers and comments have had no limit since 20261226100000.
--   One check of one table changes. No function, right, text or saved question is touched.
-- Rollback: supabase/rollbacks/20261229800000_ask_long_question.rollback.sql · Live dry-run: tests/ask-long-question-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_body_check';
  if d like '%20000%' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if d is null or d not like '%500%' then raise exception 'حد نص السؤال مش زي المتوقع'; end if;
end $$;
alter table modreq.questions drop constraint questions_body_check;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) between 3 and 20000);
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
