-- Rollback of 20270104400000_staff_rule_switches. Last: the files that read the switches are rolled back before it.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.staff_rules();
drop table public.staff_rule_switches;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
