-- Rollback of 20261129220000_payer_card_memory: drops the read-only RPC. No data was stored by it.
begin;
drop function if exists public.clinic_reception_payer_last_cards(uuid, uuid);
commit;
