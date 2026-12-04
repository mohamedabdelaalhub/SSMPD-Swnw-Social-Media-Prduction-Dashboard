-- Rollback of 20261205010000_movement_payer_name.sql (read-only change): restores the previous body of clinic_finance.movement_people.
begin;
do $$ begin
  execute (select def from clinic_finance.movement_people_saved_defs where name = 'movement_people_before_payer');
  delete from clinic_finance.movement_people_saved_defs where name = 'movement_people_before_payer';
end $$;
revoke all on function clinic_finance.movement_people(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
commit;
