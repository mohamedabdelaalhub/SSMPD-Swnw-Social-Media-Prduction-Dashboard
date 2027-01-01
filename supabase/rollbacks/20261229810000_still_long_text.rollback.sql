-- Rollback of 20261229810000_still_long_text: a new text is held to 500 letters again. Longer texts already saved stay (the column check then keeps 20,000; the function refuses first).
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $p$ declare d text := pg_get_functiondef('public.modification_request_followup_answer(uuid,text,text,timestamptz)'::regprocedure);
  b text := 'if length(txt) > 500 then raise exception ''الكلام طويل (500 حرف بالكتير)''; end if;'; a text := 'if length(txt) > 20000 then raise exception ''النص طويل. الحد الأقصى 20,000 حرف''; end if;';
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'الملف مش مطبق'; end if;
  execute replace(d, a, b);
  if not exists (select 1 from modreq.followups where length(body) > 500) then
    alter table modreq.followups drop constraint followups_body_check;
    alter table modreq.followups add constraint followups_body_check check (length(body) <= 500);
  end if;
end $p$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
