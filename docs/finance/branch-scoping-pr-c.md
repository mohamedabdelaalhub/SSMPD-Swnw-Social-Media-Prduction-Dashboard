# Finance branch scoping — PR C (migration `20261210170000_finance_branch_scope_c`)

Same owner orders as PR A and PR B. Read paths only. It needs PR A and PR B; the migration refuses to run otherwise.

Rollback: `supabase/rollbacks/20261210170000_finance_branch_scope_c.rollback.sql` restores 7 exact bodies, including the PR A snapshot body. Run it before the B and A rollbacks.

## The rule
These reads carry money or people with no branch of their own: payroll, employees, suppliers, bank, claim tracking, month-end parties, the partner's expenses file, and the tax / social insurance months. Today all of that is Sono's, and by PR A's rule a row with no branch counts as Sono.

- `clinic_finance.sees_default_branch()` is true for cron, for «كل الفروع» and for Sono people. For them nothing changes: the patched code returns before touching anything (byte-identical).
- A viewer who does not see Sono gets these reads empty, or a clear refusal for whole screens. This is a Zamzam-only person, or the owner / FM with «زمزم» picked.

## Every function body changed, and why
| Function | What changed for a non-Sono viewer |
|---|---|
| `public.clinic_finance_snapshot` | PR A body + `clinic_finance.branch_scope_company`: payroll, suppliers, bank, claims, journals, assets, channels and doctor_allocations lists become `[]`; `financial_reports` is removed (as for a person without the books); `audit` and `disbursements` keep only rows pointing to a visible branch row |
| `clinic_finance.tax_month` | the month with 0, no lines (employee names), no payments |
| `clinic_finance.insurance_month` | the same |
| `public.clinic_finance_month_end` (statement / lines / platforms / audits / audit_preview) | refused with «… بتاعة الفرع الرئيسي — اختار «كل الفروع» …»; writes and `my_items` untouched |
| `public.clinic_finance_expenses_claims` (overview / claim_audit) | refused, same message; writes untouched |
| `public.entity_claims_workspace` | for everybody: totals, invoices (patient names) and batches only for claims whose finance invoice is on a visible branch |
| `public.insurance_claims_workspace` | for everybody: claims whose invoice is on a visible branch |

## Not here
- Zamzam's own payroll, tax and insurance: this needs an employee → branch link (`clinic_people.people.branch` is free text today). It belongs to HR.
- Doctor balances: `claude/doctor-balance-per-branch`.
- Reception visits: the Reception chat.
- `insurance_workspace`: contracts and price lists are company master data, with no patient or money rows.

## Timing
The live dry-run times the accountant's snapshot. For a Sono viewer the new code is one function call that returns at once.
