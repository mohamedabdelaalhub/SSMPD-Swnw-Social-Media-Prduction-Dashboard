-- Rollback of 20261206660000_source_required_caller_check.sql: the function that carries the «مصدر الحجز إجباري» check goes back to
-- its saved definition (frame count ≤ 1).
begin;
do $$ declare d text; begin
  select def into d from clinic_reception.auto_time_saved_defs where name = 'source_required_before_caller_check';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
  delete from clinic_reception.auto_time_saved_defs where name = 'source_required_before_caller_check';
end $$;
commit;
