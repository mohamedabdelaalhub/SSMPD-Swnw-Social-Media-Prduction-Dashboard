-- Rollback of 20270103610000_hospital_finance_parts: the function that reads and the switch's table go. Nothing else was written.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.hospital_finance_home();
drop table case_file.finance_parts;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
