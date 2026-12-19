-- 20261219300000_doctor_dues_opener_shift — LABEL-ONLY change on «حساب الطبيب» (owner 2026-12-19 «موافق», via Main 10).
-- Case seen live: RX-424 arrived 12-10 (visit opened by reception), executed 12-13 by a general manager with no shift; the case was
-- labelled with the latest-opened shift at that moment (an accountant's drawer, unrelated to the case).
--   1. A reception case whose executor had NO shift open at the case time is now labelled with the shift of whoever OPENED THE VISIT
--      (clinic_reception.visits.opened_by), when that person had a shift open at that time — before main / latest.
--      Only when that shift's work day is the same work day as before: work_day stays the execution day, so no case moves between work
--      days, and no total / payable / request / payout / posting changes (the wrapped body still computes every amount).
--   2. Every reception case also gets `arrived_day` = clinic_reception.business_day(visits.opened_at); the screen shows
--      «وصلت يوم … / اتنفذت يوم …» when it differs from work_day.
-- Rename-wrapper: the previous clinic_finance.workday_case(uuid) is kept as clinic_finance.workday_case_before_opener(uuid) and called
-- first; finance invoices (not RX) and every case with an executor shift come back exactly as before (+ arrived_day for RX).
-- No table, no data, no write. Rollback: supabase/rollbacks/20261219300000_doctor_dues_opener_shift.rollback.sql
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
end $$;

alter function clinic_finance.workday_case(uuid) rename to workday_case_before_opener;
revoke all on function clinic_finance.workday_case_before_opener(uuid) from public, anon, authenticated;

create function clinic_finance.workday_case(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare base jsonb; ws uuid; v_at timestamptz; who uuid; opener uuid; arrived timestamptz; cand uuid; info jsonb;
begin
  base := clinic_finance.workday_case_before_opener(p_invoice);
  select i.workspace_id, i.created_at, o.executed_by, v.opened_by, v.opened_at into ws, v_at, who, opener, arrived
    from clinic_reception.invoices i
    left join clinic_reception.orders o on o.id = i.order_id
    left join clinic_reception.visits v on v.id = i.visit_id
   where i.id = p_invoice;
  if not found then return base; end if;   -- a finance invoice: unchanged
  if arrived is not null then base := base || jsonb_build_object('arrived_day', clinic_reception.business_day(arrived)); end if;
  if opener is null or ws is null or v_at is null or opener is not distinct from who then return base; end if;
  -- the executor had a shift open then: unchanged
  if who is not null and exists (select 1 from clinic_reception.shifts s
       where s.workspace_id = ws and s.cashier_id = who and s.opened_at <= v_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= v_at) then
    return base;
  end if;
  select s.id into cand from clinic_reception.shifts s
   where s.workspace_id = ws and s.cashier_id = opener and s.opened_at <= v_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= v_at
   order by s.is_main desc, s.opened_at desc, s.id limit 1;
  if cand is null or cand::text is not distinct from base->>'shift_id' then return base; end if;
  info := clinic_finance.workday_info(v_at, cand, null);
  if info->>'work_day' is distinct from base->>'work_day' then return base; end if;   -- never move a case to another work day
  return base || info;
end $$;
revoke all on function clinic_finance.workday_case(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
