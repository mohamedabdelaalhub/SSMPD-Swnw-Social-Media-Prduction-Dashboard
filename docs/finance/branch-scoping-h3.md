# Finance branch scoping — H3 (migration `20261210800000_finance_branch_scope_h3`)

Owner 2026-12-10: «موافق على خطة H3»; Zamzam's tax and insurance are paid separately in Zamzam's name; Zamzam has no bank account of its own → the same bank GL (1112), every movement tagged with its branch. Needs H2 (and through it PR C + H1). Write paths + the reads H2 left on Sono.

## The rule
- `clinic_finance.business_requests.branch_id` (→ `public.inventory_branches`), NOT NULL, default the default branch. Every existing request is Sono (column default, no UPDATE).
- A BEFORE INSERT trigger (`business_requests_aa_branch_stamp`, sorts before `offboarding_guard_business_request`) fixes the branch once:
  - employment / payroll / advance / salary_payment → the subject's person's primary branch (finance_subject first, then the HR code; no person → Sono);
  - depreciation → its asset request's branch; tax_payment → its tax request's branch;
  - asset / tax / statutory_payment → the maker's `write_branch_id()` (the top-bar picker); no signed-in admin → Sono.
- A plain UPDATE of `branch_id` is refused («فرع الطلب ثابت ولا يتغير»).
- A NEW (pending) request for a branch the maker is not a member of is refused («الطلب ده تابع لفرع مش من فروعك») — also on direct calls.
- A cash request (`payload.method = 'cash'` with a `shift_id`) must name a shift of a register of the SAME branch («الصرف الكاش لازم يكون من خزنة نفس الفرع»). This also covers the drawer's approved advance insert (cashier's shift) for an employee of another branch.
- Review: the public wrapper `clinic_finance_business_command` refuses a reviewer who is not a member of the request's branch, sets the transaction-local `clinic_finance.entry_branch` to the request's branch around the review, then clears it. `stamp_branch`'s «entries» arm reads it (shift branch first, then an explicit branch, then this setting, then the poster's `write_branch_id()`), so every entry and line a review posts carries the request's branch — even when the reviewer picked another branch. Unset → exactly as before.
- statutory_payment cap: «not above the recorded liability» sums the 2141 / 2142 / 2143 lines of the request's branch only.
- Reads: `tax_month` / `insurance_month` paid amounts and payments = the visible branches' requests (H2 had «only for a viewer who sees Sono»). The snapshot's business_requests / employment_contracts / audit / disbursements follow the request's own branch (employee_balances stay per person, as H2).

## Sono today
Every request is Sono and nobody is outside Sono, so tax / insurance months are byte-identical for every viewer. The snapshot is identical except ONE additive key: its `business_requests` list is a `select *`, so each row now carries `"branch_id"` (Sono everywhere). The screens ignore unknown keys.

## Every function body changed (exact anchors + md5 guards on the live text, saved for the rollback)
| Function | Live md5 prefix | Change |
|---|---|---|
| `public.clinic_finance_business_command` | `be7c1d3f` | review: branch membership check + `clinic_finance.entry_branch` set / cleared around the inner command |
| `clinic_people.finance_business_v1` | `5ad2caa5` | statutory cap per request branch |
| `clinic_finance.stamp_branch` | `90259491` | entries arm reads `clinic_finance.entry_branch` |
| `clinic_finance.tax_month` | `2358019f` | payments by request branch (2 anchors) |
| `clinic_finance.insurance_month` | `21561563` | the same |
| `clinic_finance.branch_scope_company` | `fe9550fa` | a non-Sono viewer's audit / disbursements: requests of its branches |
| `clinic_finance.branch_scope_people` | `93812e0d` | replaced whole: request rows by the request's branch |

New: `clinic_finance.business_request_branch_stamp()` (trigger), `clinic_finance.request_row_hidden(...)`, table `clinic_finance.branch_scope_h3_saved_defs`.

## Tests
- `tests/finance-branch-scope-h3-sql.cjs` (PGlite): the live bodies (`tests/fixtures/finance-branch-scope-h3-functions-live.sql`) hash to the live prefixes, so the migration runs unchanged; guards, byte-identical outputs, the Zamzam request flow through the real wrapper, cash / membership / cap refusals, per-branch reads, exact rollback.
- `tests/finance-branch-scope-h3-live-rollback.sql`: the same on the server in one transaction ending in ROLLBACK.

Rollback: `supabase/rollbacks/20261210800000_finance_branch_scope_h3.rollback.sql` restores the 7 bodies exactly and drops the trigger, helper and column. Run it before the H2 rollback.

## Not here
- Splitting one employee's salary between two branches (owner: later).
- Bank reconciliation per branch (the bank stays on the main branch's screens).
- HR's own payroll screens (HR chat).
