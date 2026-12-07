-- Rollback of 20261205340000_lead_card_facts.sql (read-only function; no data was changed).
begin;
drop function if exists public.lead_card_facts(uuid[]);
notify pgrst, 'reload schema';
commit;
