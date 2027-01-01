-- Rollback of 20261223140000_simple_shifts_pending.sql. Requests already moved stay on the shift they moved to (that shift is real and valid);
-- the list of moves is dropped only when it is empty, otherwise this file refuses: switch the feature off instead.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.moved_requests') is null then raise exception 'ملف الطلبات المستنية (20261223140000) مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.moved_requests) then raise exception 'فيه طلبات اتنقلت لورديات جديدة — اقفل المفتاح بدل الرجوع'; end if;
end $$;
drop trigger zz_requests_follow_shift on clinic_finance.shifts;
drop function clinic_finance.requests_follow_shift();
drop table clinic_finance.moved_requests;
drop function clinic_finance.check_shift(uuid, boolean);
alter function clinic_finance.check_shift_before_simple(uuid, boolean) rename to check_shift;
create or replace function clinic_finance.hand_in_clear(p_shift uuid) returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if clinic_finance.has_pending_shift(p_shift) then raise exception 'فيه طلبات على الوردية مستنية رد — راجعها الأول' using hint = 'pending'; end if;
  if exists (select 1 from clinic_finance.peer_handovers q where (q.from_shift = p_shift or q.to_shift = p_shift) and q.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers q where q.from_shift = p_shift and q.status = 'pending') then
    raise exception 'فيه تسليم لسه ما اتستلمش على الوردية — خلّصه الأول' using hint = 'in_transit'; end if;
end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
