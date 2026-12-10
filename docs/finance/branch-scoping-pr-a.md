# Finance branch scoping — PR A (migration `20261210150000_finance_branch_scope_a`)

Owner 2026-12-10: «وحتي الحسابات فيها خلط برضه، عايز فصل تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني» and, approving
the plan, «مش عايز اي لخبطة او عك في الفصل، عايز الفصل يبقي آمن تماما».

Read paths only. No write path changes. Rollback: `supabase/rollbacks/20261210150000_finance_branch_scope_a.rollback.sql` restores the
8 saved bodies (`clinic_finance.branch_scope_a_saved_defs`) exactly, then drops the 6 helpers.

## The rule

`clinic_finance.visible_branches()`:

| Who | Result | Effect |
|---|---|---|
| no signed-in person (cron, service) | `null` | sees everything, unchanged |
| super_admin / financial_manager on «كل الفروع» | `null` | sees everything, unchanged |
| anyone with a branch picked in the top bar | `[picked]` | `active_branch_id()` only accepts a branch of the person |
| a one-branch person (accountant, reception…) | `[their branch]` | today everyone without `admin_branches` = Sono |

- `clinic_finance.in_branches(branch, vis)`: a row with no branch counts as the default branch (Sono), so old data stays with Sono and never shows on Zamzam.
- `clinic_finance.branch_visible(branch)`: the same check for the signed-in person.
- `clinic_finance.json_row_branch(x)`: finds the branch of one element of a JSON list. It uses the element's `branch_id`, or else the branch of the first branch-table row its `register_id` / `shift_id` / `from_shift` / … / `id` points to. The branch tables are registers, shifts, requests, invoices, payments, entries, treasury_transfers and recurring_expenses. An element that points to no such row gets `null` and is kept.
- `clinic_finance.branch_scope_json(v)` / `branch_scope_walk`: walks every list and object up to depth 4. It removes list elements that are rows of an invisible branch, and turns a nested object that is such a row into null. With `vis = null`, or when nothing is removed, the value is returned untouched (byte-identical). The first live dry-run found a Zamzam main in the booking snapshot embedded as `advance_data.registers` (no `branch_id` field) for SA on Sono; this is why the walk goes deep.
- `clinic_finance.try_uuid(text)`: a safe uuid cast for the JSON keys.
- Speed. The first live timing was 1.99× slower for the accountant. Two changes fix it:
  - `branch_rows_outside(vis)`: when no registers / shifts / requests / invoices / payments / entries / transfers / recurring row is outside the person's branches (everybody today), the snapshot is returned at once, untouched. The walk could not remove anything in that case either.
  - Otherwise `branch_map(v)` builds ONE id → branch map (the uuids found in the JSON text, one query per table) for the walk, instead of a query per element.
  - PGlite asserts the short-circuit and the walk give the same output.

## Every function body changed, and why

| Function | What changed | Why |
|---|---|---|
| `public.clinic_finance_snapshot(date,date,integer)` | the final JSON goes through `branch_scope_json` | this is where the treasury, shifts, handovers, requests, registers (including another branch's main treasury), drawers and every tab badge (computed in the browser from `requests` / `shifts`) come from; it catches all ~20 snapshot layers in one place |
| `clinic_finance.snapshot_base(date,date,integer)` | `bv := visible_branches()`; `in_branches(...)` in the WHERE of registers, shifts, invoices, payments, requests, entries and my active shifts, and in the join of the trial balance | these lists are paged (200 per page), so filtering inside the query keeps pages full; the trial balance adds up only the visible branch's lines |
| `public.clinic_finance_open_drawers()` | `branch_visible(x.branch_id)` on the open drawers; `branch_visible(r.branch_id)` on «my main shift» | «خزن التحصيل المفتوحة» listed every branch's drawers |
| `public.clinic_finance_main_custody(text,jsonb,uuid)` (status only) | `branch_visible(register branch)` on the custody log and «taken from me»; `branch_visible(g.branch_id)` on «my collection register» | «سجل عهدة الخزينة الرئيسية» listed every branch's custody log |
| `public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)` | `branch_visible(fs.branch_id)` on the shifts it reads | a direct call with another branch's shift is refused («الوردية مش متاحة لك») |
| `public.clinic_finance_count_check(text,jsonb)` (attempts only) | `branch_visible(shift branch)` on the listed cases | count attempts of another branch's case come back empty |
| `public.clinic_finance_count_repeat(uuid,jsonb)` | a reviewer on another branch's shift is refused like a stranger | it compared counts for any shift id |
| `public.clinic_finance_overview()` | `bv`; `in_branches(...)` on cash on hand (registers + lines), collections (reception, finance desk, advances, insurance receipts; insurance actions and claim payments with no branch count as Sono), waiting requests (requests, doctor payouts and supplier payments by shift; salary requests count as Sono), shifts to review, handovers, cash cases, month expenses, overdue insurance (counts as Sono) | «نظرة عامة», «النهارده» and the role landing show these numbers and badges |

Not changed here:

- The main-treasury lookups: #1332 already uses `write_branch_id()`. On «كل الفروع» this means Sono's main for count status, balance and custody status.
- Doctor balances and dues: `claude/doctor-balance-per-branch`.
- PR B: vouchers, statements, expenses, suppliers, payroll, month-end and tax.
- The reception workspace screens: the Reception chat.
- The bank-statement reminder in the overview: bank statements are company-level.

## Proof

- `tests/finance-branch-scope-a-live-rollback.sql`: md5s and row counts before and after, for the accountant, the FM, SA on all, SA on Sono, reception and cron. A temp Zamzam main and Zamzam rows are invisible to the accountant, SA on Sono and reception. SA on Zamzam sees only Zamzam. Direct calls are refused. Everything is rolled back.
- `tests/finance-branch-scope-a-sql.cjs`: PGlite on the live bodies.
- `tests/finance-branch-scope-a-ui.cjs`: Chromium 1280 / 390 picker flow.
