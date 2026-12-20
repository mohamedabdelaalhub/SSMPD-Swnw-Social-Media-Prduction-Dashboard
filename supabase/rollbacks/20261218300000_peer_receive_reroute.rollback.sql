-- Exact rollback of 20261218300000_peer_receive_reroute.sql: the saved body gets its public name and grants back. Handovers already moved
-- to the receiver's new shift stay where they were received (audit 'peer_handover_rerouted' lists them).
begin;
set local lock_timeout = '5s';
drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_reroute(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_reroute(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
commit;
