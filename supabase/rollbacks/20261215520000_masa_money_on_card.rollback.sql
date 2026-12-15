-- Exact rollback of 20261215520000_masa_money_on_card (display only — nothing else to undo).
begin;
drop function if exists public.clinic_reception_masa_money(uuid, date, date);
notify pgrst, 'reload schema';
commit;
