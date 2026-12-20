-- D1 of the 2026-12-18 finance audit (docs/audits/2026-12-18-finance-audit.md #7, C-doctors-suppliers-payroll.md D1): a doctor payout whose
-- amount was LOWERED (the desk approver's «عدّل المبلغ», 20261117230000; the reception's lower request, 20261127140000) kept every linked
-- case at its FULL fee. desk_payable / rx_dues then treated those cases as paid in full while legacy_doctor_balance subtracts only the
-- lower gross, so the difference stayed on the doctor's balance with no screen able to pay it.
--   * At approval (BEFORE UPDATE OF status → 'approved', whichever function approves), when the linked fees exceed the payout's gross, the
--     links are fitted to the gross exactly like «صرف جزئي» (20261205200000): accounting invoices whole first, then reception cases by
--     date; the reception case reached last keeps only the part covered; an accounting invoice bigger than what is left and every case
--     after the amount runs out are UNLINKED (they stay payable). An amount that cannot be split that way (accounting invoices are paid
--     whole only) refuses the approval (hint 'desk_payout_split') — the approver lowers it to a reachable amount or rejects.
--   * Audit row 'desk_payout_fit' with what was cut / unlinked. Payouts whose links already add up to the gross are untouched.
-- Trigger only; no function body rewritten. Already-approved payouts are not touched (the live dry-run lists them for a manual fix).
-- Rollback: supabase/rollbacks/20261218250000_desk_payout_fit.rollback.sql — live dry-run: tests/desk-payout-fit-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.desk_payout_fit()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.doctor_payouts') is null or to_regclass('clinic_finance.doctor_payout_invoices') is null
     or to_regclass('clinic_finance.desk_payout_rx') is null or to_regclass('clinic_finance.audit') is null then
    raise exception 'طبّق صرف الدكتور بالفواتير (20261109100000) وحالات الاستقبال (20261119010000) الأول'; end if;
end $$;

create function clinic_finance.desk_payout_fit() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_total numeric; v_left numeric; l record; cut jsonb := '[]'::jsonb; dropped jsonb := '[]'::jsonb;
begin
  v_total := coalesce((select sum(k.fee) from clinic_finance.doctor_payout_invoices k where k.payout_id = new.id), 0)
           + coalesce((select sum(k.fee) from clinic_finance.desk_payout_rx k where k.payout_id = new.id), 0);
  if v_total = 0 or v_total <= new.gross then return new; end if;
  v_left := new.gross;
  for l in
    select x.kind, x.id, x.fee from (
      select 'fin'::text kind, k.invoice_id id, k.fee, coalesce(fi.created_at, k.created_at) at
        from clinic_finance.doctor_payout_invoices k left join clinic_finance.invoices fi on fi.id = k.invoice_id where k.payout_id = new.id
      union all
      select 'rx', k.rx_invoice_id, k.fee, coalesce(ri.created_at, k.created_at)
        from clinic_finance.desk_payout_rx k left join clinic_reception.invoices ri on ri.id = k.rx_invoice_id where k.payout_id = new.id) x
     order by (x.kind = 'rx'), x.at, x.id
  loop
    if v_left > 0 and l.fee <= v_left then
      v_left := v_left - l.fee;
    elsif v_left > 0 and l.kind = 'rx' then
      update clinic_finance.desk_payout_rx set fee = v_left where payout_id = new.id and rx_invoice_id = l.id;
      cut := cut || jsonb_build_object('id', l.id, 'from', l.fee, 'to', v_left); v_left := 0;
    else   -- nothing left, or an accounting invoice bigger than what is left: it leaves this payout and stays payable
      if l.kind = 'rx' then delete from clinic_finance.desk_payout_rx where payout_id = new.id and rx_invoice_id = l.id;
      else delete from clinic_finance.doctor_payout_invoices where payout_id = new.id and invoice_id = l.id; end if;
      dropped := dropped || jsonb_build_object('id', l.id, 'kind', l.kind, 'fee', l.fee);
    end if;
  end loop;
  if v_left > 0 then
    raise exception 'المبلغ المعدّل مينفعش يتقسم على الحالات — فواتير الحسابات بتتصرف كاملة بس. عدّل المبلغ أو ارفض الطلب'
      using hint = 'desk_payout_split'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (public.my_admin_id(), 'desk_payout_fit', new.id, jsonb_build_object('gross', new.gross, 'linked', v_total, 'cut', cut, 'unlinked', dropped));
  return new;
end $$;
revoke all on function clinic_finance.desk_payout_fit() from public, anon, authenticated;

create trigger ab_desk_payout_fit before update of status on clinic_finance.doctor_payouts
  for each row when (new.status = 'approved' and old.status is distinct from 'approved') execute function clinic_finance.desk_payout_fit();
commit;
