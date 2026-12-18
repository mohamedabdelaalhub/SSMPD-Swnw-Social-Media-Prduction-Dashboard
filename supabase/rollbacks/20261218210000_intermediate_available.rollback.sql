-- Rollback of 20261218210000_intermediate_available.sql — exact: the status RPC gets its saved body back under its public name and grants,
-- intermediate_week gets its saved definition back, every trigger / function this file added is dropped. No data is touched.
begin;
set local lock_timeout = '5s';
drop function public.clinic_finance_intermediate(text, jsonb, uuid);
alter function clinic_finance.intermediate_before_available(text, jsonb, uuid) set schema public;
alter function public.intermediate_before_available(text, jsonb, uuid) rename to clinic_finance_intermediate;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;
do $$ begin execute (select def from clinic_finance.intermediate_available_saved where name = 'intermediate_week'); end $$;
drop trigger zz_intermediate_end_guard on clinic_finance.shifts;
drop trigger ab_intermediate_reserve on clinic_finance.peer_handovers;
drop trigger ab_intermediate_reserve on clinic_finance.treasury_transfers;
drop trigger zz_intermediate_reserve on clinic_finance.lines;
drop trigger zz_intermediate_reserve on clinic_finance.doctor_payouts;
drop trigger zz_intermediate_reserve on clinic_finance.requests;
drop trigger zz_intermediate_reserve on clinic_finance.supplier_actions;
drop trigger zz_intermediate_reserve on clinic_finance.month_end_settlements;
drop trigger zz_intermediate_reserve on clinic_finance.partner_moves;
drop trigger zz_intermediate_reserve on clinic_finance.asset_classifications;
drop function clinic_finance.intermediate_end_guard();
drop function clinic_finance.intermediate_reserve_handover();
drop function clinic_finance.intermediate_reserve_line();
drop function clinic_finance.intermediate_reserve_request();
drop function clinic_finance.intermediate_available(uuid);
drop function clinic_finance.intermediate_pending(uuid, uuid);
drop function clinic_finance.intermediate_out(text, jsonb);
drop table clinic_finance.intermediate_available_saved;
commit;
