-- Rollback of 20261224290000_claude_asks: the bell's function goes back as it was, the new functions and rules go. It stops while there are questions, so nobody's
-- answer is lost by mistake: set swnw.claude_asks_drop = 'yes' first to drop them too. Photos already uploaded stay in the private bucket (nobody but the server can open them).
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.questions') is null then raise exception 'الملف مش مطبق'; end if;
  if position('ask_inbox_merge' in pg_get_functiondef('public.personal_home_inbox()'::regprocedure)) = 0 then raise exception 'فيه ملف أحدث فوق الجرس — ارجع عنه الأول'; end if;
  if exists (select 1 from modreq.questions) and coalesce(current_setting('swnw.claude_asks_drop', true), '') <> 'yes' then raise exception 'فيه أسئلة وردود متسجلة هتضيع — خد نسخة منها الأول'; end if;
end $$;
drop function public.personal_home_inbox();
alter function modreq.home_inbox_before_claude_asks() rename to personal_home_inbox;
alter function modreq.personal_home_inbox() set schema public;
revoke all on function public.personal_home_inbox() from public, anon;
grant execute on function public.personal_home_inbox() to authenticated, service_role;
drop policy claude_question_photo_insert on storage.objects;
drop policy claude_question_photo_select on storage.objects;
drop function public.claude_questions_all();
drop function public.claude_question_answer(uuid, text, text, text);
drop function public.claude_questions_seen();
drop function public.claude_questions();
drop function public.claude_question_file_allowed(text, boolean);
drop function modreq.ask_inbox_merge(jsonb);
drop function modreq.ask_json(modreq.questions);
drop function modreq.ask_reminders(modreq.questions);
drop function modreq.ask_owner();
drop function modreq.ask_close(bigint);
drop function modreq.ask(uuid, text, text, text[], boolean);
drop table modreq.question_answers;
drop table modreq.questions;
drop function modreq.ask_remind_at(timestamptz);
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
