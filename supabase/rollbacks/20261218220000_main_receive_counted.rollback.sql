-- Rollback of 20261218220000_main_receive_counted.sql — exact for the functions (the four wrapped RPCs get their saved bodies back under
-- their public names and grants; has_pending_shift gets its saved definition). The amount check goes back to the saved one: it fails if a
-- «استلمت 0» (amount 0) was recorded meanwhile — those rows are then listed and must be decided first. sent_amount / receiver_note /
-- receipt_diff_id are dropped (what the receiver counted stays as the amount; the ledger and the handover differences are not touched).
begin;
set local lock_timeout = '5s';
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_receipt() set schema public;
alter function public.review_inbox_before_receipt() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_main_count_status();
alter function clinic_finance.main_count_status_before_receipt() set schema public;
alter function public.main_count_status_before_receipt() rename to clinic_finance_main_count_status;
revoke all on function public.clinic_finance_main_count_status() from public, anon;
grant execute on function public.clinic_finance_main_count_status() to authenticated;
drop function public.clinic_finance_main_custody(text, jsonb, uuid);
alter function clinic_finance.main_custody_before_receipt(text, jsonb, uuid) set schema public;
alter function public.main_custody_before_receipt(text, jsonb, uuid) rename to clinic_finance_main_custody;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;
drop function public.clinic_finance_treasury_command(text, jsonb, uuid);
alter function clinic_finance.treasury_command_before_receipt(text, jsonb, uuid) set schema public;
alter function public.treasury_command_before_receipt(text, jsonb, uuid) rename to clinic_finance_treasury_command;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;
drop function clinic_finance.main_receiver_shift(uuid);
do $$ begin execute (select def from clinic_finance.main_receive_saved where name = 'has_pending_shift'); end $$;
do $$ begin
  if exists (select 1 from clinic_finance.treasury_transfers where amount <= 0) then
    raise exception 'فيه تسليمات اتسجّلت «استلمت 0» — مش هينفع ترجع القيد القديم (المبلغ > 0) غير بعد قرار فيها'; end if;
  alter table clinic_finance.treasury_transfers drop constraint treasury_transfers_amount_check;
  execute 'alter table clinic_finance.treasury_transfers add constraint treasury_transfers_amount_check '
    || (select def from clinic_finance.main_receive_saved where name = 'treasury_transfers_amount_check');
end $$;
alter table clinic_finance.treasury_transfers drop column sent_amount, drop column receiver_note, drop column receipt_diff_id;
drop table clinic_finance.main_receive_saved;
commit;
