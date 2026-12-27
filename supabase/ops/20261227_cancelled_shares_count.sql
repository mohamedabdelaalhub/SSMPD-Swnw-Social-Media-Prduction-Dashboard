-- READ ONLY. Cancelled services that still hold a share for somebody (20261227145000 corrects nothing old). Counts and sums by party: no names, no patients.
-- referrer / nurse / performer: what the reception ledger still holds on the order (2120 less 1194). staff: instalments not cut from a salary yet.
-- A performer row can be right: an approved settlement may have said that the centre bears the fee («المركز يتحمّل»); those are in centre_bears.
with gone as (
  select o.id, o.workspace_id, i.id invoice_id from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
    join clinic_reception.invoices i on i.order_id = o.id and i.kind = 'service' where o.status = 'cancelled'),
moves as (
  select coalesce(g1.id, g2.id, g3.id) order_id, nullif(j.dimensions->>'provider_id', '') provider,
         case when j.source like 'referral%' then 'referrer' when j.source like 'home_nurse%' or j.source like 'home_unit_nurse%' then 'nurse' else 'performer' end party, l.credit - l.debit amount
    from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
    left join gone g1 on g1.id::text = j.dimensions->>'order_id'
    left join gone g2 on g1.id is null and g2.invoice_id::text = j.dimensions->>'invoice_id'
    left join gone g3 on g1.id is null and g2.id is null and g3.id = j.source_id and j.source in ('doctor_fee', 'referral_fee', 'home_nurse_fee', 'home_unit_nurse_fee', 'home_nurse_retro')
   where j.source not in ('doctor_payout', 'doctor_receivable_offset')),
held as (
  select party, order_id, provider, round(sum(amount), 2) amount from moves where order_id is not null and provider is not null group by 1, 2, 3 having round(sum(amount), 2) <> 0
  union all
  select 'staff', g.id, d.id::text, sum(n.amount) from gone g join clinic_finance.employee_debts d on d.invoice_id = g.invoice_id and d.status = 'approved'
    join clinic_finance.employee_debt_installments n on n.debt_id = d.id and n.payroll_id is null group by 1, 2, 3)
select h.party, count(distinct h.order_id) orders, sum(h.amount) amount, sum(h.amount) filter (where h.amount > 0) still_owed, sum(h.amount) filter (where h.amount < 0) below_zero,
       count(distinct h.order_id) filter (where h.party = 'performer' and exists (select 1 from clinic_reception.refund_settlements s join gone g on g.invoice_id = s.invoice_id
                                           where g.id = h.order_id and s.status = 'approved' and s.fee_policy = 'center')) centre_bears
  from held h group by h.party order by h.party;
