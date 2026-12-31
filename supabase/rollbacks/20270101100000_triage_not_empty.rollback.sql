-- Rollback of 20270101100000_triage_not_empty.sql: the one line goes out, the helper is dropped. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $m$ declare g regprocedure := 'clinic_reception.nursing_before_vitals(uuid,text,jsonb)'; d text := pg_get_functiondef(g);
  a constant text := E'\n    if st = \'recorded\' then perform clinic_reception.triage_must_say(p); end if;';
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(d, a, '');
end $m$;
drop function clinic_reception.triage_must_say(jsonb);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
