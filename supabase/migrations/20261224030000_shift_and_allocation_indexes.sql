-- Two missing indexes (report DB-03, 2026-12-23). No function, figure, right or screen changes.
--   clinic_finance.entries(shift_id): clinic_finance.shift_cash(shift) had no way to a shift's entries except reading the whole table, and the
--     reception mirror asks it for every shift that ever existed, on each opening and command. The cost grew with shifts × entries.
--   clinic_reception.allocations(invoice_id): «how much of this invoice is paid» read every allocation.
-- Not here, on purpose: comparing only shifts that are not reviewed yet. A settlement of a cash case is posted on its own shift after that
-- shift was reviewed, so its cash still changes and skipping it would leave the reception's copy wrong (tests/shift-indexes-sql.cjs shows it).
-- A plain create index: writers of the two tables wait while it is built, a moment at today's size; lock_timeout gives up rather than queue.
-- Rollback: supabase/rollbacks/20261224030000_shift_and_allocation_indexes.rollback.sql — live dry-run: tests/shift-indexes-live-rollback.sql
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.fin_entries_shift') is not null or to_regclass('clinic_reception.allocations_invoice') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create index fin_entries_shift on clinic_finance.entries(shift_id) where shift_id is not null;
create index allocations_invoice on clinic_reception.allocations(invoice_id);
-- <<< body <<<
commit;
