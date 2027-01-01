-- «كلود بيسألك»: no length limit on an answer / comment (was 1,000). Owner 2026-12-26: «وخلي حد الرد مفتوح مش محدود بكلام».
--   Removes the check of the two calls (claude_question_answer_files goes through the first) and of modreq.questions.answer_text; nothing else cuts.
-- After 20261226070000.  Rollback: supabase/rollbacks/20261226100000_claude_asks_long_answers.rollback.sql · Live dry-run: tests/claude-asks-long-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('public.claude_question_done(uuid)') is null then raise exception 'طبّق 20261226070000 الأول'; end if;
  if position('-- no length limit (owner 2026-12-26)' in pg_get_functiondef('public.claude_question_answer(uuid,text,text,text)'::regprocedure)) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table modreq.questions drop constraint if exists questions_answer_text_check;

do $p$ declare f text; line text; d text; a text; b text; begin
  foreach f in array array['public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)'] loop
    line := case when f like '%comment%' then 'if length(t) > 1000 then raise exception ''التعليق طويل (1000 حرف بالكتير)''; end if;' else 'if length(t) > 1000 then raise exception ''الرد طويل (1000 حرف بالكتير)''; end if;' end;
    a := line; b := '-- no length limit (owner 2026-12-26)';
    d := pg_get_functiondef(f::regprocedure);
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'الدالة % مش زي المتوقع', f; end if;
    execute replace(d, a, b);
  end loop;
end $p$;

notify pgrst, 'reload schema';
-- <<< body <<<
commit;
