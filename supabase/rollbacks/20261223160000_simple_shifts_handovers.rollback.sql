-- Rollback of 20261223160000_simple_shifts_handovers.sql. Only while it was never used: once an item «في الطريق» exists its ledger entries need
-- its row, so this file refuses. Turning the switch off is the way back then (waiting items can still be received or taken back while OFF).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.hand_in_parts') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.hand_in_parts) then raise exception 'فيه فلوس اتسجّلت في الطريق — اقفل المفتاح بدل الرجوع'; end if;
end $$;
drop trigger zz_remainders_follow_shift on clinic_finance.shifts;
drop function public.clinic_finance_hand_in(text, jsonb, uuid);
alter function clinic_finance.clinic_finance_hand_in_before_parts(text, jsonb, uuid) set schema public;
alter function public.clinic_finance_hand_in_before_parts(text, jsonb, uuid) rename to clinic_finance_hand_in;
revoke all on function public.clinic_finance_hand_in(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_hand_in(text, jsonb, uuid) to authenticated;
drop function clinic_finance.hand_in_part_decide(text, jsonb);
drop function clinic_finance.hand_in_part_register(clinic_finance.hand_in_parts, uuid);
drop function clinic_finance.remainders_follow_shift();
drop function clinic_finance.hand_in_remainders(uuid, uuid);
drop function clinic_finance.hand_in_part_release(text, uuid, uuid, uuid, uuid, numeric);
drop function clinic_finance.hand_in_part_post(uuid, uuid, text, numeric);
create or replace function clinic_finance.hand_in_clear(p_shift uuid) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.requests where shift_id = p_shift and status = 'pending' and kind = 'opening') then
    raise exception 'رصيد أول الوردية لسه مستني اعتماد — راجعه الأول' using hint = 'pending'; end if;
  if exists (select 1 from clinic_finance.peer_handovers q where (q.from_shift = p_shift or q.to_shift = p_shift) and q.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers q where q.from_shift = p_shift and q.status = 'pending') then
    raise exception 'فيه تسليم لسه ما اتستلمش على الوردية — خلّصه الأول' using hint = 'in_transit'; end if;
end $$;
drop function clinic_finance.hand_in_main_holder(uuid, uuid);
revoke all on function clinic_finance.hand_in_clear(uuid) from public, anon, authenticated;
drop table clinic_finance.hand_in_parts;
notify pgrst, 'reload schema';
commit;
