-- Rollback of 20270101110000_shift_difference_by_movement.sql: the difference goes back to the time rule, the trigger and the column go. Cases already opened keep their amount.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $m$ declare g regprocedure := 'clinic_finance.shift_own_difference(uuid)'; d text := pg_get_functiondef(g);
  a constant text := 'and case when s.end_event_no is not null then e.event_no <= s.end_event_no else e.created_at < coalesce(s.ended_at, s.closed_at) end';
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(d, a, $a$and e.created_at < coalesce(s.ended_at, s.closed_at)$a$);
end $m$;
drop trigger shift_end_event on clinic_finance.shifts;
drop function clinic_finance.shift_end_event();
alter table clinic_finance.shifts drop column end_event_no;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
