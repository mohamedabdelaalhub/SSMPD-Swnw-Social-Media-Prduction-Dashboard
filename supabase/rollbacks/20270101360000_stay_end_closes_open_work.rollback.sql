-- Rollback of 20270101360000_stay_end_closes_open_work: what a patient asked for stays open after he leaves, as before. What was closed meanwhile stays closed.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

drop trigger stay_ended on inpatient.stays;
drop function hospital.stay_ended();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
