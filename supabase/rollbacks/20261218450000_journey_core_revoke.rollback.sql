-- Rollback of 20261218450000_journey_core_revoke.sql: restores the previous grant (authenticated only; anon never had it).
begin;
grant execute on function public.clinic_reception_journey_command_core(uuid, text, jsonb, uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
