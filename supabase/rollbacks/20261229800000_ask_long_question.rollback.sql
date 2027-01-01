-- Rollback of 20261229800000_ask_long_question: a new question is held to 500 letters again. It refuses while a longer question is saved, because that question could then not be answered.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_body_check' and pg_get_constraintdef(oid) like '%20000%') then raise exception 'الملف مش مطبق'; end if;
end $$;
do $$ declare n int; begin
  select count(*) into n from modreq.questions where source = 'ask' and length(btrim(body)) > 500;
  -- an open long question could not be answered under the old check (every change of a row is checked): stop instead of locking it
  if n > 0 then raise exception 'فيه % سؤال أطول من 500 حرف: الرجوع يقفل الرد عليهم', n; end if;
end $$;
alter table modreq.questions drop constraint questions_body_check;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) >= 3 and (length(btrim(body)) <= 500 or source <> 'ask'));
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
