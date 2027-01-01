-- Rollback of 20261229100000_zamzam_bed_board: the six public functions and the schema «inpatient» go; nothing else was changed.
-- Test rows (is_test) go with it. It refuses when a real booking or stay (is_test = false) was recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from inpatient.bookings where not is_test) or exists (select 1 from inpatient.stays where not is_test) then
    raise exception 'فيه حجوزات أو إقامات حقيقية: احفظها الأول'; end if;
end $$;
drop function public.inpatient_branches(), public.inpatient_setup(uuid), public.inpatient_board(uuid), public.inpatient_patients(uuid, text), public.inpatient_log(uuid), public.inpatient_act(uuid, text, jsonb);
drop schema inpatient cascade;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
