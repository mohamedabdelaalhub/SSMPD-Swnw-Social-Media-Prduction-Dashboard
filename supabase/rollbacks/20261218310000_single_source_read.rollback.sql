-- Exact rollback of 20261218310000_single_source_read.sql: drops the three read functions (nothing calls them in step 1).
begin;
set local lock_timeout = '5s';
drop function clinic_finance.shift_difference(uuid);
drop function clinic_finance.drawer_cash(uuid);
drop function clinic_reception.visit_owed_view(uuid);
commit;
