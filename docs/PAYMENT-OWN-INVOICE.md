# كل دفعة لفاتورتها (20261224340000)

Draft. Nothing is applied. Item 2 of the readiness report.

## What was wrong on main (each one reproduced by `tests/payment-own-invoice-sql.cjs` before the file)

| Case | Old answer | New answer |
|---|---|---|
| Paid 600 for visit A; visit B (1,000) is performed first | the 600 paid B, A owes 600 again | A is paid, B owes 1,000 |
| Cancel the unpaid visit B | offers A's 600 in cash | offers 0 |
| Collect again on a paid invoice | taken, becomes credit | refused (`invoice_paid`), also from a second session |
| Collect again for a paid visit before it is performed | taken | refused (`visit_paid`) when the screen names the visit |
| Refund a receipt whose invoice still stands | paid out of the patient's other money | refused until the invoice's service is cancelled |
| «استخدام رصيد» by hand | takes another open visit's money | refused with the amount available for this visit |
| Free follow-up moved to another service | stays 0 | the price of the new service |

## How

- `clinic_reception.payment_visits`: the visit of each new payment. From the invoice; else from the screen (`visit_id`); else the patient's one
  open visit that owes; else the one that owes exactly this amount. If none fits and several owe: a row without a visit (nobody's money).
- `clinic_reception.credit_uses`: which payment each use of credit took. The `allocations` rows keep their shape, so no report changes.
- `credit_for_visit` = the patient's credit minus what was paid for his other visits and they still need. When the other visit needs nothing
  more, its money is free again.
- Paying more than an invoice owes is still accepted, and the extra stays the patient's credit. Not decided here.

## Payments taken before the file: proposal only, nothing is written

They keep the old rule (a payment since the visit opened counts for the visit). To name their visits later, in this order:

1. The payment has `allocations.payment_id` rows on one visit only → that visit. Certain.
2. No allocation, and the patient had exactly one visit that day → that visit. Certain enough to write, listed for the accounts first.
3. A «credit» allocation without a payment, and the patient's payments before it add up to it exactly → those payments, oldest first. Listed.
4. Everything else → stays without a visit. No guess.

Only money still sitting as credit matters: a payment that is fully used changes nothing by being named. So the list to decide on is the patients
whose account 2150 is not zero. Read-only, counts only:

```sql
with left_ as (
  select j.dimensions->>'patient_id' patient, sum(l.credit - l.debit) credit
    from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
    join clinic_reception.workspaces w on w.id = j.workspace_id and w.mode = 'live'
   where l.account = '2150' group by 1 having sum(l.credit - l.debit) > 0)
select count(*) patients, sum(x.credit) credit,
       count(*) filter (where x.open_visits = 0) no_open_visit, count(*) filter (where x.open_visits = 1) one_open_visit,
       count(*) filter (where x.open_visits > 1) several_open_visits
  from (select z.*, (select count(*) from clinic_reception.visits v where v.patient_id::text = z.patient and v.status = 'open') open_visits from left_ z) x;
```

`one_open_visit` can be named by rule 2, `several_open_visits` needs a person, `no_open_visit` is a free advance and needs nothing.
