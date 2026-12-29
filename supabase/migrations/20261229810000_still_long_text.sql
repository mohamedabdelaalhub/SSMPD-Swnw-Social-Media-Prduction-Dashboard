-- «لسه فيه مشكلة» under a modification request: the employee's text is no longer held to 500 letters (owner 2026-12-29). The only bound left is technical: 20,000 letters.
--   One column check and one line of modification_request_followup_answer() (modification_request_still_files goes through it). Rights and saved texts are not touched.
-- Rollback: supabase/rollbacks/20261229810000_still_long_text.rollback.sql · Live dry-run: tests/still-long-text-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';
do $p$ declare f regprocedure := 'public.modification_request_followup_answer(uuid,text,text,timestamptz)'; d text := pg_get_functiondef('public.modification_request_followup_answer(uuid,text,text,timestamptz)'::regprocedure);
  a text := 'if length(txt) > 500 then raise exception ''الكلام طويل (500 حرف بالكتير)''; end if;'; b text := 'if length(txt) > 20000 then raise exception ''النص طويل. الحد الأقصى 20,000 حرف''; end if;';
begin
  if position(b in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'الدالة % مش زي المتوقع', f; end if;
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.followups'::regclass and conname = 'followups_body_check' and pg_get_constraintdef(oid) like '%500%') then raise exception 'حد النص مش زي المتوقع'; end if;
  execute replace(d, a, b);
end $p$;
alter table modreq.followups drop constraint followups_body_check;
alter table modreq.followups add constraint followups_body_check check (length(body) <= 20000);
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
