begin;
set local lock_timeout = '3s';
-- >>> rollback >>>
drop index clinic_finance.fin_entries_shift;
drop index clinic_reception.allocations_invoice;
-- <<< rollback <<<
commit;
