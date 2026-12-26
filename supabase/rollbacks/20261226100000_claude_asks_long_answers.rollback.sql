-- Rollback of 20261226100000_claude_asks_long_answers: the 1,000-letter limit returns to the two calls. Saved texts stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if not position('-- no length limit (owner 2026-12-26)' in pg_get_functiondef('public.claude_question_answer(uuid,text,text,text)'::regprocedure)) > 0 then raise exception 'الملف مش مطبق'; end if;
end $$;
do $p$ declare f text; line text; d text; a text; b text; begin
  foreach f in array array['public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)'] loop
    line := case when f like '%comment%' then 'if length(t) > 1000 then raise exception ''التعليق طويل (1000 حرف بالكتير)''; end if;' else 'if length(t) > 1000 then raise exception ''الرد طويل (1000 حرف بالكتير)''; end if;' end;
    a := '-- no length limit (owner 2026-12-26)'; b := line;
    d := pg_get_functiondef(f::regprocedure);
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'الدالة % مش زي المتوقع', f; end if;
    execute replace(d, a, b);
  end loop;
end $p$;
-- saved long answers stay; the column check returns only if none is longer (else «خلصت» on that question would fail)
do $$ begin
  if not exists (select 1 from modreq.questions where length(answer_text) > 1000) then
    alter table modreq.questions add constraint questions_answer_text_check check (length(answer_text) <= 1000);
  end if;
end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
