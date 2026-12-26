-- Rollback of 20261226100000_claude_asks_long_answers: the limit of the two calls returns to 1,000. Saved texts stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_answer_text_check' and pg_get_constraintdef(oid) like '%20000%') then raise exception 'الملف مش مطبق'; end if;
end $$;
do $p$ declare f text; d text; a text := 'length(t) > 20000'; b text := 'length(t) > 1000'; am text := 'الرد طويل (20000 حرف بالكتير)'; bm text := 'الرد طويل (1000 حرف بالكتير)'; begin
  foreach f in array array['public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if f like '%comment%' then am := replace(am, 'الرد طويل', 'التعليق طويل'); bm := replace(bm, 'الرد طويل', 'التعليق طويل'); end if;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or position(am in d) = 0 then raise exception 'الدالة % مش زي المتوقع', f; end if;
    execute replace(replace(d, a, b), am, bm);
  end loop;
end $p$;
-- saved long answers stay; while one exists the column keeps its wider guard (else «خلصت» on that question would fail)
do $$ begin
  if not exists (select 1 from modreq.questions where length(answer_text) > 1000) then
    alter table modreq.questions drop constraint questions_answer_text_check;
    alter table modreq.questions add constraint questions_answer_text_check check (length(answer_text) <= 1000);
  end if;
end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
