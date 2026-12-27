# Proposal: one number per concept (finance audit 2026-12-18 #8: F2 + T9 + R8)

Status: **proposal only. Nothing is built.** It waits for the owner's decision in the main chat.
Author: Finance 6.

## The problem in one line
Staff see different numbers for the same thing, act on the wrong one, and the guards refuse with different texts:
- the same shift has 4 "difference" formulas;
- the same drawer has 5 "cash" figures;
- the same visit has 6 "owed" figures.

## The proposal: three read functions, and every screen and guard reads them

| Concept | Function (new, read-only) | Returns | Replaces |
|---|---|---|---|
| Shift difference (F2) | `clinic_finance.shift_difference(shift)` | `{counted, expected, difference, per_handover[]}`. Each handover has its own count and difference, plus one total (owner 2026-12-18). | cash case `shift_own_difference`; list/review `counted − shift_cash`; end_shift reply `total − shift_cash`; reception mirror `sh.difference` |
| Drawer cash (T9) | `clinic_finance.drawer_cash(shift)` | `{book, spendable, reserved, in_transit_out}`. `spendable` = the existing `shift_available` (20261218160000), floored at 0. `reserved` = payout requests still pending (P3). | `cash_limit` on screens; `shift_cash` on the open-drawers card; peer "available"; the expense cap (`shift_cash`) vs the post cap (`cash_limit`); the cash-case «رصيد الخزنة دلوقتي» (`treasury_balance`) vs the settle cap |
| Visit owed (R8) | `clinic_reception.visit_owed_view(visit)` | `{invoiced_due, estimate_due, held, credit, to_collect}`. The estimate leaves out package lines and applies contract/insurance coverage (as `visit_to_collect` does). `held` comes from R4 (#1573). `to_collect` = max(0, invoiced + estimate − held − credit). | `visit_to_collect`, `visit_owed`, the today-board `patient_due`, the JS `owes()` in got-money.js, the JS `prepayAmount` in reception-owed.js, the cross-shift cap (20261217600000) |

Rules that stay as they are:
- **Blind count.** Anyone who counts never sees expected or difference: both are passed through `clinic_finance.blind_mask` for the counter's role, exactly as today.
- Maker ≠ checker.
- No salary deduction from a cash difference.
- Every guard keeps its own refusal. Only the number it compares to becomes the shared one, and its text names that number («المتاح للصرف», «المطلوب على الزيارة»).

## Order: four small PRs, each with a rollback and a live dry-run
1. **Read functions only** (no caller changes). The live dry-run lists, for every open shift and today's visits, the old numbers next to the new one, so the owner can see where they disagree **before** anything switches.
2. **Screens.** The shift list/review, the open-drawers card, the intermediate tile, the cash-case card and «استلمت فلوس» / «دفع مقدّم» read the new numbers. The JS `owes()` / `prepayAmount` become a call to the server value. Each label states what the number is.
3. **Guards.** The expense cap and the post cap both use `drawer_cash.spendable`. The cross-shift cap and the collect path use `visit_owed_view.to_collect`. Wrappers by rename, old bodies kept.
4. **Cleanup** only if the owner orders it (rule 11): the old functions stay, delegating to the new ones.

## What changes for staff
One figure per question, and the same figure on every screen and in every refusal:
- «المتاح للصرف» for a drawer;
- «الفرق» for a shift;
- «المطلوب على الزيارة» for a visit.

Over-collection into credit on package or contract visits (R8) stops, because «استلمت فلوس» stops asking for lines the package or contract already covers.

## Risk and how it is contained
- Step 1 changes nothing for staff. Its dry-run shows every disagreement, so the owner can decide which old number was right before step 2.
- Steps 2 and 3 are separate PRs, so a wrong number on one screen does not change a guard.
- Each PR has an exact rollback.

## Owner decisions needed
1. Approve the three concepts and their names as staff will see them («المتاح للصرف» / «الفرق» / «المطلوب على الزيارة»).
2. Approve doing step 1 (read-only, with the comparison dry-run) first.
