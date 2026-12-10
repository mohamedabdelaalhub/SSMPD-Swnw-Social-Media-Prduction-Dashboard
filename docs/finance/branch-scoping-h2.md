# Finance branch scoping — H2 (migration `20261210700000_finance_branch_scope_h2`)

Owner 2026-12-10: one primary branch per person («مرتبه كله عليه»); Zamzam tax and insurance are paid separately in Zamzam's name. Needs PR C and H1 (`clinic_people.people.branch_id`). Read paths only.

## The rule
- A row of a person belongs to that person's primary branch. A row with no person (its subject matches nobody) stays the default branch's (Sono).
- Every scoped viewer, Sono people included, sees only the visible branches' people. «كل الفروع» and cron see everything.
- Statutory payments carry no branch until H3, so they stay Sono's: a non-Sono viewer sees none and 0 paid.
- The liability balance (2142 / 2143) is summed over the visible branches' entries only.
- Today nobody is outside Sono, so every Sono output is byte-identical.

## Every function body changed
| Function | Change |
|---|---|
| `clinic_finance.tax_month` | PR C's «0 for a non-Sono viewer» block removed. Due and lines by person branch; payroll_withheld by the payroll subject's person; payments only for a viewer who sees Sono; liability from visible entries |
| `clinic_finance.insurance_month` | the same |
| `clinic_finance.branch_scope_company` | replaced whole: business_requests / employee_balances / employment_contracts no longer emptied for a non-Sono viewer; `branch_scope_people` filters them; a non-Sono viewer's audit / disbursements keep its own people's requests |

New: `clinic_finance.person_visible`, `clinic_finance.subject_visible`, `clinic_finance.subject_hidden`, `clinic_finance.branch_scope_people`.

Rollback: `supabase/rollbacks/20261210700000_finance_branch_scope_h2.rollback.sql` restores PR C's 3 bodies exactly. Run it before the PR C rollback.

## Not here
- H3: payroll / statutory payments stamped and paid per branch (`business_requests.branch_id`).
- HR's own payroll screens (HR chat).
