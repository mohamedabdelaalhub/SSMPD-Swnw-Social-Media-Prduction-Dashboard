# One cash book

Owner decision: `docs/owner-decisions/02-work-and-accounts/2026-12-23-one-cash-book.md`. The ledger is the only source. Three questions, one function each:

| Question | Function | Rule |
|---|---|---|
| What should be in the drawer now? | `clinic_finance.drawer_now(shift)` | cash book − on its way + differences counted at hand-overs. A collection drawer starts empty, so its book is the shift's own lines. The main safe and platform custody keep their money, so theirs is the register's ledger. |
| How far off was the count? | `clinic_finance.shift_difference(shift)` | counted − the book at the moment of the count. Nothing posted later changes it. `null` = nobody counted. |
| What does the case wait for, and how much is left? | `clinic_finance.case_state(case)` | its difference − what was posted later on that same shift, never past zero. |

`shift_available(shift)` is `drawer_now(shift).amount`, and `cash_limit(shift)` is the same figure, never below 0. One exception: for a safe that carries its cash (the main and the intermediate one), while the last count is below the book and the difference is open, the limit is the counted cash plus what moved since (`cash_limit_counted`). A caller must not subtract pending hand-overs again. `shift_cash(shift)` is only the shift's book, for counting and closing.

New cash code must use these and must not add another formula. `opening_book` and "the smaller of the book and the last count" are what they replace.

## Steps (each a separate PR, applied only with the owner's own word)

1. The three functions and the nightly check. On its own it changed nothing people see. **(20261224120000, live since 2026-12-25)**
2. Every «في الدرج كام» that decides what can leave the drawer reads `drawer_now`. **(20261224300000, with step 3)**
3. The spending limit, and money on its way cannot be spent until it is received or refused. **(20261224300000)**
4. Differences and cases, after the owner sees which old amounts would change.
5. Screens, and one body for the hand-over.

`tests/cash-full-day-live-rollback.sql` runs before and after steps 2 to 5, after closing time only.

## The nightly check

`clinic_finance.cash_check_run()` runs at 03:37 UTC and saves one row in `clinic_finance.cash_check_runs`: `broken` = how many findings, `findings` = rule + id + figure now + figure it should be, `failed` = the check itself could not run.
Rules 1 to 3 compare today's formulas with the new ones, rule 4 checks hand-overs posted once, and rule 5 is only a hint to look. No names are stored.

```sql
select at, took_ms, broken, failed, findings from clinic_finance.cash_check_runs order by id desc limit 7;
```
