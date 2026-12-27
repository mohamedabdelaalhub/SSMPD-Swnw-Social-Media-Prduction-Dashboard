# Cash-case settlement reversal — design only (no build)

Status: **design, waiting for the owner's word.** No migration in this PR.

## Problem
Two cash cases were settled as `shortage_expense` (Dr 5227 / Cr 1111 drawer) although the
reviewers wrote `process_error` / `correct_records`:

| case | amount | settled as |
|---|---|---|
| B `d48c5b43` | 48,962.50 | shortage_expense |
| A `c9bbab9d` | 8,160.00 | shortage_expense |

The "counts" entered were the displayed expected amounts, not physical counts. The cash is most
likely still in the drawer, so the book is understated by up to 57,122.50 and 5227 is overstated.

A **surplus settlement is the wrong fix**: it would book 57,122.50 as income 4119 on top of the
5227 expense, inflating both sides of the P&L.

## Fix: a narrow maker-checker «عكس التسوية»
Add two actions to the existing RPC `public.clinic_finance_case_settle(p_action, p_payload, p_token)`
(same rename-wrapper pattern; the current body is saved and called for every other action):

| action | who | effect |
|---|---|---|
| `reverse_request` `{id, note, count_ref}` | `create` access, not the shift cashier | `settle_status` stays `approved`; new `reverse_status='pending'`, `reverse_by`, `reverse_note`, `reverse_count_ref` |
| `reverse_review` `{id, approve, note}` | `review` access, ≠ requester, ≠ shift cashier | approve → posts the mirror entry, `settle_status='reversed'`; reject → `reverse_status='rejected'` |

Refusals (Arabic messages, all server-side):
- only `settle_status='approved'` and `settle_kind in ('shortage_expense','surplus_income')`
  (`shortage_employee` reverses through the employee-advance path, not here);
- `count_ref` is required: the id of a **later two-person count** of the same register
  (a `cash_count`/shift-close row after `settle_reviewed_at`) whose physical total covers the amount —
  no count, no reversal;
- one reversal per case (`reverse_status in ('pending','approved')` → refused);
- maker ≠ checker ≠ shift cashier; idempotent through `journal_operations`; audited in `clinic_finance.audit`.

### The mirror entry
- `source = 'cash_case_settlement_reversal'`, `source_id = case id`, posted on the **original case shift**
  so the drawer balance and the 5227 line cancel in the same day/period.
  - shortage_expense: Dr 1111 (drawer) / Cr 5227
  - surplus_income: Dr 4119 / Cr 1111
- If the original day is already closed by period-close, the call is refused with
  «اليوم مقفول — محتاج قرار المالك»; no silent re-dating.
- `cash_line_guard` and `ended_shift_entry_guard` get the same narrow exception they already have for
  `'cash_case_settlement'` (saved defs in `clinic_finance.case_settle_saved_defs`, extended).
- `20261218210000_intermediate_available.sql` treats `'cash_case_settlement'` specially — add the
  reversal source beside it so «المتاح» is restored correctly.

### Schema (additive only)
`clinic_finance.cash_cases`: widen the `settle_status` check to add `'reversed'`; add nullable columns
`reverse_status`, `reverse_by`, `reverse_at`, `reverse_note`, `reverse_count_ref`, `reverse_reviewed_by`,
`reverse_reviewed_at`, `reverse_entry_id`. Nothing removed.

### UI
- Cash-case file: a «طلب عكس التسوية» button, visible only to `create` holders on an approved,
  reversible case (hidden when the server would refuse, per rule 9).
- The checker sees it in the orange inbox (`cash_case_reverse`, rpc `clinic_finance_case_settle`,
  action `reverse_review`, amount = |difference|, `note_required`).
- Help article `cash-case-reversal.json`.

### Order of use
1. Real two-person count of the register (records the count id).
2. Reverse **B first** (48,962.50), recount, then **A** (8,160).
3. Then each case can be re-settled properly (or closed as `correct_records` with no entry).

### Tests (when built)
PGlite: request/review happy path, maker=checker refused, cashier refused, no count refused,
double reversal refused, closed day refused, balances (1111 restored, 5227 net 0). Live rollback
file on throwaway rows only; never on cases A/B until the owner approves.

### Rollback
Drop the new actions (restore the saved RPC body), restore saved guard defs; columns stay (nullable).
