-- Rollback of 20261204100000_movement_people_department.sql (read-only change): restores the previous bodies of
-- public.clinic_finance_shift_movements and clinic_finance.statement_invoice_people, then drops the helper.
begin;
do $$ begin
  execute (select def from clinic_finance.movement_people_saved_defs where name = 'shift_movements');
  execute (select def from clinic_finance.movement_people_saved_defs where name = 'statement_invoice_people');
end $$;
revoke all on function clinic_finance.statement_invoice_people(uuid) from public, anon, authenticated;
drop function clinic_finance.movement_people(uuid);
drop table clinic_finance.movement_people_saved_defs;
notify pgrst, 'reload schema';
commit;
