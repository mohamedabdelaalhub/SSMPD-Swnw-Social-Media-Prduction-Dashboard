-- «كلود بيسألك»: an answer / comment may be up to 20,000 letters (was 1,000). Owner 2026-12-26: a person could not write their whole answer.
--   20,000 is only a guard against a runaway paste. Changes the two calls that check it and the check on modreq.questions.answer_text; nothing else cuts.
-- After 20261226070000.  Rollback: supabase/rollbacks/20261226100000_claude_asks_long_answers.rollback.sql · Live dry-run: tests/claude-asks-long-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('public.claude_question_done(uuid)') is null then raise exception 'طبّق 20261226070000 الأول'; end if;
  if exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_answer_text_check' and pg_get_constraintdef(oid) like '%20000%') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table modreq.questions drop constraint questions_answer_text_check;
alter table modreq.questions add constraint questions_answer_text_check check (length(answer_text) <= 20000);

do $p$ declare f text; d text; a text := 'length(t) > 1000'; b text := 'length(t) > 20000'; am text := 'الرد طويل (1000 حرف بالكتير)'; bm text := 'الرد طويل (20000 حرف بالكتير)'; begin
  foreach f in array array['public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if f like '%comment%' then am := replace(am, 'الرد طويل', 'التعليق طويل'); bm := replace(bm, 'الرد طويل', 'التعليق طويل'); end if;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or position(am in d) = 0 then raise exception 'الدالة % مش زي المتوقع', f; end if;
    execute replace(replace(d, a, b), am, bm);
  end loop;
end $p$;

notify pgrst, 'reload schema';
-- <<< body <<<
commit;
