-- Rollback of 20261218160000_handover_available.sql — exact for the functions (both wrapped RPCs get their saved bodies back under their
-- public names and grants). The three new columns are dropped: the per-handover counts / differences recorded meanwhile are lost (the
-- ledger, the handovers themselves and the cash cases are not touched).
begin;
set local lock_timeout = '5s';
drop function public.clinic_finance_end_empty(uuid, text);
drop trigger zy_end_on_transfer_receipt on clinic_finance.treasury_transfers;
drop function clinic_finance.end_on_transfer_receipt();
drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_counts(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_counts(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
drop function public.clinic_finance_treasury_command(text, jsonb, uuid);
alter function clinic_finance.treasury_command_before_counts(text, jsonb, uuid) set schema public;
alter function public.treasury_command_before_counts(text, jsonb, uuid) rename to clinic_finance_treasury_command;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;
drop trigger aa_handover_expected on clinic_finance.peer_handovers;
drop trigger aa_handover_expected on clinic_finance.treasury_transfers;
drop function clinic_finance.handover_expected();
drop function public.clinic_finance_shift_available(uuid);
drop function clinic_finance.blind_mask(jsonb);
drop function clinic_finance.shift_available(uuid);
drop function clinic_finance.shift_handover_diff(uuid);
drop function clinic_finance.shift_in_transit(uuid);
drop function clinic_finance.counts_total(jsonb);
alter table clinic_finance.peer_handovers drop column counts, drop column expected_amount, drop column difference;
alter table clinic_finance.treasury_transfers drop column counts, drop column expected_amount, drop column difference;
commit;
