-- Rollback of 20261224210000_shift_replies («مرضى محتاجين رد»). Only the new function goes; what people recorded with it stays recorded.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function if exists public.clinic_reception_shift_replies(uuid, text, jsonb, uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
