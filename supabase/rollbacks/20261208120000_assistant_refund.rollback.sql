-- Rollback of 20261208120000_assistant_refund.sql: the previous clinic_reception_assistant; pending refund holds end (nothing was filed for them).
-- A refund already confirmed stays an ordinary «تسوية استرداد» request in the approval chain (it is the screen's own record).
begin;
update clinic_reception.assistant_actions set state = 'cancelled', decided_at = now() where kind = 'refund' and state = 'pending';
drop function if exists public.clinic_reception_assistant(uuid, text, jsonb);
alter function clinic_reception.assistant_before_refund(uuid, text, jsonb) set schema public;
alter function public.assistant_before_refund(uuid, text, jsonb) rename to clinic_reception_assistant;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
drop function if exists clinic_reception.assistant_try_refund(uuid, jsonb);
-- the refund rows stay as history; the kind check keeps allowing them (nothing removed)
commit;
