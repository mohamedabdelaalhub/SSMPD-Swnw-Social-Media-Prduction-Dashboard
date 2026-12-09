# Zamzam step 1 «الفرع» — gap analysis (live read 2026-12-09, read-only)

## What is already live (migration 20261204230000_branches_foundation)
- **Branches** = `public.inventory_branches`. Finance settings live in `public.branch_settings`:
  - Hadayek `00000000-…0002`: kind `branch`, `is_default`.
  - زمزم `b0000000-…0002`: prefix `ZM`.
  - إدارة المجموعة `b0000000-…0003`: kind `group_office`, prefix `GR`.
  - Kazan exists but has no settings row, so it is excluded from finance (owner's choice).
- **`branch_id`, NOT NULL, FK to inventory_branches**, on `clinic_finance` `entries`, `lines`, `invoices`, `payments`, `registers`, `shifts`, `requests` and `treasury_transfers`. Also `clinic_reception.workspaces.branch_id` (nullable; only the live workspace is set, to Hadayek). `inventory_locations.branch_id` is nullable: 4 stores on Hadayek, 1 store with no branch.
- **Stamping:** a BEFORE INSERT trigger `aa_stamp_branch` runs `clinic_finance.stamp_branch()` on those 8 tables:
  - `shifts`, `entries` and `payments` take the branch of their register. A payment from another branch's cash box is refused.
  - `lines` take the branch of their entry: 2,004 lines, 0 mismatches.
  - `registers`, entries without a shift, `invoices` and `requests` fall back to `write_branch_id()`. That is the person's active branch, else their default.
  - A row's branch cannot be changed afterwards.
- **Scoping functions** (`public`): `my_branch_ids`, `can_see_branch`, `sees_all_branches` (super_admin / general_manager only), `active_branch_id`, `set_active_branch`, `branches_context`.
  - Tables: `admin_branches` has **0 rows**, so every non-manager is on Sono. `admin_active_branch` has 1 row.
- **Numbering:** `public.branch_doc_no(branch, kind)` gives `PREFIX-kind-YYYY-000001` from `branch_doc_counters` (0 rows). It is called from **nowhere**.
  - Sono keeps `clinic_reception.doc_counters` (columns kind / year / last; no branch).
- **Inter-branch current account:** account **1180 «الحساب الجاري بين الفروع»** (asset), table `clinic_finance.interbranch_moves`, and RPC `public.clinic_finance_interbranch` (request plus approval by a different person; the entry carries lines on both branches).
- **Reports:**
  - `public.clinic_finance_branch_report(from, to, branch)` — income / expense / profit / 1180 balance per branch, from `lines.branch_id`.
  - `public.report_branch_pnl`, `report_balance_sheet`, `report_service_profit` and `report_entity_profitability` take a branch, **but they go through `report_gl()`**. `report_gl` finds the branch through reception journal → workspace, not through `entries.branch_id`.
  - `clinic_finance.dept_net_month(p_month)` has **no branch** parameter.
- **UI:** `assets/js/branch-selector.js` — pills plus «تقرير الفروع». It sits **above «الخزينة والدورة المالية» only**, not in the app top bar. Staff see a locked badge.
- **Paper:** `swnw-print.js` has `branchBand()` (branch, CR, tax number, licence). It only shows once the CR is filled.
  - `org_company`: name «دار النقاهة الطبية», **CR and tax number empty**.
  - `org_documents`: licence rows exist for Hadayek only, with **empty numbers**.
- **Recurring expenses** (#1325, open, not live): `clinic_finance.recurring_expenses.branch_id` is nullable with no FK. It is copied from the creator's `write_branch_id()` and passed to `requests.branch_id`. There is no grace period or yearly step.

## Gap table (owner items 2–9)

| # | Item | Status | Live pieces | Proposed change | Size |
|---|---|---|---|---|---|
| 2a | A branch on every movement | **Partial** | 8 finance tables stamped | Add `branch_id` plus a stamp rule to `bank_rows`, `transfer_accounts`, `supplier_receipts` / `supplier_actions`, `doctor_payouts`, `business_requests` (payroll / advances), `drawer_requests`, `month_end_settlements`, inventory moves (from their location) and `clinic_reception` invoices / payments / journal / registers / shifts (from their workspace or register). Entries without a shift currently take the **actor's** branch: make the source decide instead. | L |
| 2b | Separate invoice numbering (ZM-INV-…) | **Partial** | `branch_doc_no` + `branch_settings.doc_prefix` | Wire `branch_doc_no` into reception invoice / receipt numbering for non-default branches. Format: the owner wants `ZM-INV-…`, today's format is `ZM-INV-2026-000001` — confirm. Uniqueness is per branch / kind / year. | M |
| 2c | Separate cash boxes | **Live** | `registers.branch_id`, one main treasury per branch | Only the setup is left: create Zamzam's registers. Check the stamp: a new register takes the creator's active branch. | S |
| 2d | P&L per branch | **Partial** | `clinic_finance_branch_report` (lines.branch_id) and `report_branch_pnl` (report_gl) | **Two branch sources disagree.** Switch `report_gl` to `e.branch_id` (fall back to the workspace for old rows). Add a branch to `dept_net_month`. | M |
| 3 | One chart, per-branch + consolidated, net = Sono + Zamzam − office, no manual close | **Partial** | One accounts table; the branch report with branch = null gives the consolidated view | Add a consolidated view that eliminates 1180 (should net to 0) and adds the «صافي المجموعة» line. No month-end close is needed (reports are live). | S–M |
| 4 | One tax return + per-branch report; no tax on inter-branch moves | **Partial** | The branch report has a tax breakdown; 1180 moves post no tax | Add a per-branch tax section (output / input VAT per branch). Guard: an interbranch entry must not touch tax accounts. | S |
| 5 | Inter-branch current account 1180 and its four flows | **Partial** | 1180 + `interbranch_moves` (manual request / approve only) | **Missing:**<br>• Referral: a link only, no money.<br>• Sono lab / radiology for a Zamzam patient: an internal price list plus an automatic 1180 entry when the order is executed (Zamzam bills the patient).<br>• Stock transfer between branches: `inventory_transfers` across branches posts at cost Dr 1180 / Cr 1131 on one side and the mirror on the other.<br>• Shared staff: a salary split per person (percent per branch) used by payroll posting. | L |
| 6 | Zamzam's own lab, radiology and pharmacy (prices and stores) | **Missing** | `inventory_locations.branch_id` exists | Zamzam stores need `branch_id`. Price lists and lab/radiology catalogues need a branch (or branch-specific lists). A Zamzam reception workspace is needed: `workspaces.branch_id` exists, but **many functions assume a single live workspace**. | L |
| 7 | Zamzam rent as an automatic monthly expense | **Partial** | #1325 recurring templates (not live) | Merge #1325. Give the template an **explicit branch picker** with an FK, plus `start_date`, `grace_months` and `yearly_step_pct`, so the amount is computed each month. Settings: 350,000, 6-month grace, +10 %/yr. | S–M |
| 8 | Group paper: logo, CR, tax, licence, branch name, hospital stamp | **Partial** | `branchBand()` + `org_company` / `org_documents` | **Data:** fill CR 34421 and tax number 758688423 in `org_company`, and the licence numbers once they arrive.<br>**Code:** add a per-branch stamp image (placeholder for now), the hospital stamp on Zamzam documents, and the group name «مجموعة سونو الطبية — Swnw healthcare group» in the header. | S |
| 9 | Branch picker at the top; employees see their branch only, managers all | **Partial** | Selector RPCs + `branch-selector.js` (accounting screen only) | Move the picker into the app top bar. Fill `admin_branches` for Zamzam staff. Decide whether FM and accountant see all (today only SA / GM do). **Reads are not branch-filtered**: snapshots, statements and reception data — add `can_see_branch` filters in the read RPCs. | M–L |
| 10 | One patient file | **Live** | `patients` is group-wide | — | — |

## Suggested build order
1. **P0 — data and quick wins (S):**
   - Fill `org_company` CR / tax.
   - Decide who "sees all".
   - Create Zamzam registers.
   - Merge #1325 with a branch FK and the rent schedule (item 7).
2. **P1 — one source of truth for branch (M):**
   - `report_gl` uses `entries.branch_id`.
   - Branch on `dept_net_month`.
   - Consolidated + net view (items 2d, 3, 4).
3. **P2 — stamp the remaining money tables (L):**
   - Branch column + stamp rule + backfill to Hadayek (item 2a).
   - Per-branch tax section (item 4).
4. **P3 — Zamzam operations (L):**
   - Zamzam reception workspace, numbering (item 2b), stores / prices / lab / pharmacy (item 6).
   - Top-bar picker + read scoping (item 9).
5. **P4 — inter-branch automation (L):**
   - Internal lab / radiology prices, stock transfers at cost and the salary split, all through 1180 (item 5).
   - Hospital stamp (item 8).

## Risks
- **Backfill:** new `branch_id` columns on old tables can take Hadayek as a constant default (as 20261204230000 did). It is metadata-only and safe because every existing row is Sono. The nullable `inventory_locations` row (1 store, no branch) and `recurring_expenses.branch_id` need a decision.
- **Actor fallback:** an entry without a shift, or an invoice, gets the **actor's** active branch. A manager filing a Zamzam expense while their selector is on Sono would book it to Sono. Make the source (register, location, workspace) decide, or require an explicit branch.
- **Two report paths can differ:** `report_gl` (via workspace) vs `clinic_finance_branch_report` (via `lines.branch_id`). Today they match only because everything is Sono.
- **Numbering:** Sono uses `clinic_reception.doc_counters` (no branch). Zamzam would use `branch_doc_counters`. Invoice references must stay unique across the group, so add a unique index across both, or always prefix. `finance invoices` / `supplier_receipts` uniqueness is `(supplier, reference)`; check that per-branch duplicates are acceptable.
- **Single live workspace:** many reception functions use `where mode = 'live' limit 1` or rely on one live workspace. A second live workspace for Zamzam is the biggest refactor risk.
- **Scoping today:** with `admin_branches` empty, every employee is on Sono. As soon as Zamzam staff exist they must have rows there, or they will write to Sono. FM / accountant are not "see all" yet.
