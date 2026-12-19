-- 20261219300000_doctor_dues_opener_shift — «حساب الطبيب»: a case's work day follows the LEDGER rule (owner 2026-12-19 «مشّيها بيوم
-- الوصول زي الدفاتر», via Main 10). DISPLAY ONLY: no amount, payable, request, payout, receipt, entry or ledger row changes.
-- Case seen live: RX-424 arrived 12-10 (visit opened by reception), executed 12-13 by a general manager with no shift; the screen put it on
-- 12-13 under the latest-opened drawer (an accountant's), while the ledger (20261214240000) already books its fee on 12-10.
--   1. A reception case (RX) not yet on a requested / paid payout gets work_day = clinic_finance.work_day(visits.opened_at,
--      invoices.created_at) — the same rule and max_back_days cap the ledger and doctor_settled_through use (arrival day, else done day).
--   2. Its shift = the reception shift open at the moment of that day (the visit's opened_at when the arrival day is used and differs from
--      the done day, else the invoice time): the executor's own shift first, then the shift of whoever opened the visit (visits.opened_by),
--      then the main one, then the latest opened (new clinic_finance.workday_rx_shift(uuid,timestamptz,uuid,uuid); the 3-argument one is
--      kept unchanged); with no shift open, the first payment's shift as before.
--   3. Every RX case gets arrived_day (business_day(visits.opened_at)) and done_day (business_day(invoices.created_at)); the screen shows
--      «وصل يوم … / اتنفذت يوم …» when they differ. after_midnight is false on such a case (that line says it instead).
--   4. A case already on a pending or approved payout (clinic_finance.desk_payout_rx) keeps exactly the work day / shift it shows today
--      (+ arrived_day / done_day) — nothing already requested or paid moves. Finance invoices (not RX) and cases without a visit: unchanged.
-- Rename-wrapper: the previous clinic_finance.workday_case(uuid) is kept as clinic_finance.workday_case_before_opener(uuid) (closed) and
-- still answers for everything left unchanged. No table, no data, no write.
-- Rollback: supabase/rollbacks/20261219300000_doctor_dues_opener_shift.rollback.sql
-- Live dry-run: tests/doctor-dues-opener-shift-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/doctor-dues-opener-shift-live-rollback.sql) >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.workday_case_before_opener(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.workday_case(uuid)') is null or to_regprocedure('clinic_finance.workday_rx_shift(uuid,timestamptz,uuid)') is null
     or to_regprocedure('clinic_finance.workday_info(timestamptz,uuid,uuid)') is null then
    raise exception 'طبّق حساب الطبيب بيوم الشغل (20261207740000) الأول';
  end if;
  if to_regprocedure('clinic_finance.work_day(timestamptz,timestamptz)') is null or to_regclass('clinic_finance.desk_payout_rx') is null then
    raise exception 'طبّق يوم الشغل في الحسابات (20261214240000) الأول';
  end if;
end $$;

-- the reception shift of the workspace open at p_at: executor first, then the visit opener, then the main shift, then the latest opened
create function clinic_finance.workday_rx_shift(p_ws uuid, p_at timestamptz, p_cashier uuid, p_opener uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_reception.shifts s
   where s.workspace_id = p_ws and s.opened_at <= p_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= p_at
   order by (s.cashier_id = p_cashier) desc nulls last, (s.cashier_id = p_opener) desc nulls last, s.is_main desc, s.opened_at desc, s.id
   limit 1
$$;
revoke all on function clinic_finance.workday_rx_shift(uuid, timestamptz, uuid, uuid) from public, anon, authenticated;

alter function clinic_finance.workday_case(uuid) rename to workday_case_before_opener;
revoke all on function clinic_finance.workday_case_before_opener(uuid) from public, anon, authenticated;

create function clinic_finance.workday_case(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare base jsonb; ws uuid; v_at timestamptz; who uuid; opener uuid; arrived timestamptz; ad date; dd date; wd date; at_ timestamptz;
  rs uuid; info jsonb;
begin
  base := clinic_finance.workday_case_before_opener(p_invoice);
  select i.workspace_id, i.created_at, o.executed_by, v.opened_by, v.opened_at into ws, v_at, who, opener, arrived
    from clinic_reception.invoices i
    left join clinic_reception.orders o on o.id = i.order_id
    left join clinic_reception.visits v on v.id = i.visit_id
   where i.id = p_invoice;
  if not found then return base; end if;   -- a finance invoice: unchanged
  if arrived is null or v_at is null then return base; end if;   -- no visit: unchanged
  ad := clinic_reception.business_day(arrived); dd := clinic_reception.business_day(v_at);
  base := base || jsonb_build_object('arrived_day', ad, 'done_day', dd);
  -- already requested or paid: shown exactly as before
  if exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id
              where x.rx_invoice_id = p_invoice and q.status in ('pending', 'approved')) then
    return base;
  end if;
  wd := clinic_finance.work_day(arrived, v_at);
  at_ := case when wd = ad and ad <> dd then arrived else v_at end;
  rs := clinic_finance.workday_rx_shift(ws, at_, who, opener);
  if rs is null then
    select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id
     where l.invoice_id = p_invoice and p.shift_id is not null order by p.created_at, p.id limit 1;
  end if;
  info := clinic_finance.workday_info(at_, rs, null);
  return base || info || jsonb_build_object('work_day', wd,
    'after_midnight', ad = dd and (v_at at time zone 'Africa/Cairo')::date <> wd);
end $$;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
