# Finance branch scoping — PR C (migration `20261210430000_finance_branch_scope_c`)

Same owner orders as PR A and PR B. Read paths only. It needs PR A and PR B; the migration refuses to run otherwise.

Rollback: `supabase/rollbacks/20261210430000_finance_branch_scope_c.rollback.sql` restores 7 exact bodies, including the PR A snapshot body, and drops the 4 helpers. Run it before the B and A rollbacks.

## The rule
These reads carry money or people with no branch of their own: payroll, employees, suppliers, bank, claim tracking, month-end parties, the partner's expenses file, and the tax / social insurance months. Today all of that is Sono's, and by PR A's rule a row with no branch counts as Sono.

- `clinic_finance.sees_default_branch()` is true for cron, for «كل الفروع» and for Sono people. For them nothing changes: the patched code returns before touching anything (byte-identical).
- A viewer who does not see Sono gets these reads empty. Whole screens that are Sono's (month-end, the partner's expenses file) come back as an **empty view**: the same keys, every list `[]`, every number 0, every id null (`clinic_finance.branch_blank`), so the screen opens empty instead of refusing. This is a Zamzam-only person, or the owner / FM with «زمزم» picked.
- Insurance / entity claims have a branch (their finance invoice). They are filtered for **every** scoped viewer, Sono people included (`clinic_finance.branch_scope_claims`): the snapshot's `insurance_claims`, `claim_tracking` (claim id only, no invoice id) and `insurance_actions` (claim_id) lose the claims of an invisible branch, and `insurance_aging` (a sum per insurer and lateness) is summed again without them. When there is no such claim the value is returned unchanged (byte-identical).

## Every function body changed, and why
| Function | What changed for a non-Sono viewer |
|---|---|
| `public.clinic_finance_snapshot` | PR A body + `clinic_finance.branch_scope_company`: payroll, suppliers, bank, journals, assets, channels and doctor_allocations lists become `[]`; `financial_reports` is removed (as for a person without the books); `audit` and `disbursements` keep only rows pointing to a visible branch row. For every scoped viewer: the claim lists and the insurer aging without other branches' claims |
| `clinic_finance.tax_month` | the month with 0, no lines (employee names), no payments |
| `clinic_finance.insurance_month` | the same |
| `public.clinic_finance_month_end` (statement / lines / platforms / audits / audit_preview) | the empty view: the function answers itself once (a transaction-local flag `clinic_finance.branch_blank` stops the second turn; an error rolls it back with its subtransaction) and the answer is blanked. The permission checks inside still refuse whoever was refused before. Writes and `my_items` untouched |
| `public.clinic_finance_expenses_claims` (overview / claim_audit) | the empty view, same way (only owners / FM reach it at all); writes untouched |
| `public.entity_claims_workspace` | for everybody: totals, invoices (patient names) and batches only for claims whose finance invoice is on a visible branch |
| `public.insurance_claims_workspace` | for everybody: claims whose invoice is on a visible branch |

## Not here
- Zamzam's own payroll, tax and insurance: this needs an employee → branch link (`clinic_people.people.branch` is free text today). It belongs to HR.
- Doctor balances: `claude/doctor-balance-per-branch`.
- Reception visits: the Reception chat.
- `insurance_workspace`: contracts and price lists are company master data, with no patient or money rows.

## Timing
The live dry-run times the accountant's snapshot. For a Sono viewer the new code is one function call that returns at once.

## The leak the first live dry-run found (120/127)
With a temp Zamzam claim present, the GM and the owner on Sono saw it in the snapshot: `claim_tracking` and `insurance_actions` rows carry the claim id, not the invoice id, so PR A's JSON filter could not tell they were Zamzam's, and `insurance_aging` added its amount to the insurer's sum. Fixed by `clinic_finance.branch_scope_claims` (above). The live test now also inserts a temp claim action, checks no temp reference / insurer reaches a Sono screen, and prints the differing keys of any failing A / B step.
