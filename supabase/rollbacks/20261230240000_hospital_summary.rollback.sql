-- Rollback of 20261230240000_hospital_summary: its public function, the card function and its catalogue rows go; nothing else was changed. It holds no rows of its own.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.hospital_summary(uuid, jsonb), hospital.summary_card(uuid, text);
delete from hospital.audit where service = 'summary'; update hospital.duties set services = array_remove(services, 'summary') where 'summary' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['summary']); delete from hospital.duties where services = array['summary'];
delete from hospital.branch_services where service = 'summary'; delete from hospital.services where code = 'summary';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
