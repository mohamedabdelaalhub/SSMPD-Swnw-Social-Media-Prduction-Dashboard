-- 20261218270000 — finance audit 2026-12-18 item 10 (T4 + T5): nothing pending may be orphaned by a shift end.
-- clinic_finance.has_pending_shift gates every way a drawer shift ends or changes hands (close_shift, end_shift handover, peer end handover,
-- main count, main custody). It ignored two kinds of request that are approved ON that shift and need it still open at approval:
--   * a pending CASH month-end settlement (platform / partner «حسابات آخر الشهر»): settle_review requires the shift open and not ended;
--   * a pending cash voucher (سند صرف / قبض): voucher review re-checks check_shift(shift, false).
-- Once the shift ended they could only be rejected. Now the shift cannot end while one waits (same refusal staff already know:
-- «توجد طلبات معلقة على الوردية» / «راجع طلبات الوردية المعلقة أولًا»): approve or reject it first.
-- Wrapper by rename: the old body is kept as clinic_finance.has_pending_shift_before_vouchers and still called. No data is touched;
-- requests already orphaned are untouched (they can still be rejected) — the live dry-run lists how many exist.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.has_pending_shift_before_vouchers(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.month_end_settlements') is null or to_regclass('clinic_finance.cash_vouchers') is null then
    raise exception 'طبّق حسابات آخر الشهر (20261126110000) وسندات الصرف (20261020205554) الأول'; end if;
end $$;

alter function clinic_finance.has_pending_shift(uuid) rename to has_pending_shift_before_vouchers;

create function clinic_finance.has_pending_shift(p_shift uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.has_pending_shift_before_vouchers(p_shift)
      or exists (select 1 from clinic_finance.month_end_settlements where shift_id = p_shift and status = 'pending' and method = 'cash')
      or exists (select 1 from clinic_finance.cash_vouchers where shift_id = p_shift and status = 'pending') $$;

revoke all on function clinic_finance.has_pending_shift(uuid), clinic_finance.has_pending_shift_before_vouchers(uuid) from public, anon, authenticated;
commit;
