-- Rollback of 20261206710000_statement_made_approved (read-only function; the screen falls back to the poster in «عملها»).
begin;
drop function if exists public.clinic_finance_entry_people(uuid[]);
commit;
