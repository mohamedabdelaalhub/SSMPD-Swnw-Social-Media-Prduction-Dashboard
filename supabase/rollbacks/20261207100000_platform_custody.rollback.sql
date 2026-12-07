-- Rollback of 20261207100000_platform_custody («عهدة المنصات»). Restores post / cash_line_guard / clinic_finance_month_end from the saved
-- definitions and the three wrapped end-of-shift functions; drops the custody tables and functions. Postings already made (platform_share_out /
-- platform_share_in / custody payments) stay: they are normal entries — settle any amount still in transit (1119) by hand before rolling back.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.platform_custody_saved_defs') is null then raise exception '20261207100000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.platform_handovers where status = 'in_transit') then raise exception 'فيه تسليمات لعهدة المنصات لسه في الطريق — استلمها الأول'; end if;
end $$;

drop function public.clinic_finance_platform_custody(text, jsonb, uuid);

drop function public.clinic_finance_close_shift(uuid, jsonb, text);
alter function clinic_finance.close_shift_before_platform(uuid, jsonb, text) set schema public;
alter function public.close_shift_before_platform(uuid, jsonb, text) rename to clinic_finance_close_shift;
revoke all on function public.clinic_finance_close_shift(uuid, jsonb, text) from public, anon;
grant execute on function public.clinic_finance_close_shift(uuid, jsonb, text) to authenticated;

drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_platform(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_platform(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;

drop function public.clinic_finance_treasury_command(text, jsonb, uuid);
alter function clinic_finance.treasury_command_before_platform(text, jsonb, uuid) set schema public;
alter function public.treasury_command_before_platform(text, jsonb, uuid) rename to clinic_finance_treasury_command;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

drop function clinic_finance.platform_share_out(uuid);
drop trigger platform_custody_settle_check on clinic_finance.month_end_settlements;
drop function clinic_finance.platform_custody_settle_check();

do $$ declare d text; begin
  for d in select def from clinic_finance.platform_custody_saved_defs where name in ('post', 'cash_line_guard', 'clinic_finance_month_end') loop execute d; end loop;
end $$;
revoke all on function clinic_finance.post(text, uuid, text, uuid, text, text, numeric) from public, anon, authenticated;
revoke all on function clinic_finance.cash_line_guard() from public, anon, authenticated;
revoke all on function public.clinic_finance_month_end(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_month_end(text, jsonb) to authenticated;

drop function clinic_finance.platform_custody_pay_ok(text, uuid, uuid, numeric);
drop function clinic_finance.platform_custody_held();
drop function clinic_finance.platform_share_due(uuid);
drop function clinic_finance.platform_share_rows(uuid, date);
drop function clinic_finance.platform_custody_approver();
drop function clinic_finance.platform_custody_shift();
drop function clinic_finance.platform_custody_own_shift(uuid);
drop function clinic_finance.platform_custody_open_shift(uuid);
drop function clinic_finance.platform_custody_register();
drop table clinic_finance.platform_custody_returns;
drop table clinic_finance.platform_handover_lines;
drop table clinic_finance.platform_handovers;
drop table clinic_finance.platform_custody;
drop table clinic_finance.platform_custody_saved_defs;
commit;
