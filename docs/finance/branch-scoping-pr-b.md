# Finance branch scoping — PR B (migration `20261210160000_finance_branch_scope_b`)

Same owner orders as PR A (`docs/finance/branch-scoping-pr-a.md`). There is one addition from 2026-12-10: the patient archive is per branch, so another branch's patient-linked money is never shown either.

PR B is read paths only, and it needs PR A's helpers. Its rollback (`supabase/rollbacks/20261210160000_finance_branch_scope_b.rollback.sql`) restores the 7 saved bodies exactly. Run it before the PR A rollback.

## Every function body changed, and why

| Function | What changed | Why |
|---|---|---|
| `clinic_finance.account_statement_before_details(...)` | `bv := visible_branches()`; the opening balance, the movements and the «as of» cutoff count only visible-branch entries; a register of another branch is not found («الخزينة غير مربوطة بحساب») | «كشف حساب» and «كشف الخزينة» summed every branch's lines on the same account |
| `public.clinic_finance_account_statement(...)` | the non-cash receipts of a register (patient names) need a visible register | another branch's patient names |
| `public.clinic_finance_cash_vouchers(date,date,integer)` | vouchers of visible-branch shifts only | «سندات القبض والصرف» listed every branch |
| `public.clinic_finance_entry_origin(uuid)` | the voucher of another branch's entry is not shown | direct call with an entry id |
| `clinic_finance.statement_origin_base(uuid)` | another branch's entry is «القيد غير موجود» | direct call with an entry id |
| `public.clinic_finance_entry_people(uuid[])` | visible-branch entries only | who made / approved another branch's lines |
| `public.clinic_finance_tax_report(date,date)` | finance-desk invoices (patient-linked) of visible branches only | another branch's patient invoices |

Not changed here:

- The reception visits in the tax report, and `account_breakdown` (wallet / bank / doctors): these read `clinic_reception`, which belongs to the Reception chat. Doctor balances belong to `claude/doctor-balance-per-branch`.
- `expenses_reports`: super_admin only, company-level Gmail reports.
- Expenses, suppliers, payroll and month-end: the next PR.
