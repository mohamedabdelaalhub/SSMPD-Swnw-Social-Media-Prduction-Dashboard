-- Rollback of 20261201210000_staff_targets_amount_percent: restores staff_targets_my as it was before (amounts returned again).
begin;
do $$ declare d text; begin
  select def into d from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)';
  if d is null then raise exception 'الملف ده مش متطبّق'; end if;
  execute d;
  delete from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)';
end $$;
commit;
