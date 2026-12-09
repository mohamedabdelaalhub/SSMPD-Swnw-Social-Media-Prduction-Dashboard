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

## Sono numbering format (live read 2026-12-09) → Zamzam
- **Function:** `clinic_reception.next_doc_no(kind)` returns `KIND || '-' || YYYY || '-' || lpad(n, 6, '0')`.
  - Counter table: `clinic_reception.doc_counters(kind, year, last)`, primary key (kind, year).
  - So the count **resets every year** (Cairo year), with **6-digit padding**.
- **Callers:**
  - `clinic_reception.payment_numbering` (trigger on payments): `RC` live / `T-RC` trial.
  - `clinic_reception.invoice_print_before_referrer`: `visits.invoice_no` = `INV` / `T-INV`.
- **Live counters:** INV 2026 = 8, RC 2026 = 203. Recent receipts: `RC-2026-000203`, `RC-2026-000202`, `RC-2026-000201`. The printed visit invoice follows the same pattern (`INV-2026-00000x`).
- **Two other numbers:**
  - `clinic_reception.invoices.invoice_no` is a **global identity bigint** (latest 387, 386, 385). It is shared by all workspaces, so it can never collide. It is not shown as a document number.
  - Finance-side invoices are 0 rows.
- **Zamzam:** `public.branch_doc_no(branch, kind)` already produces `prefix-kind-YYYY-NNNNNN` with a yearly reset and 6 digits: **`ZM-INV-2026-000001`** and **`ZM-RC-2026-000001`**. This matches Sono's pattern; no change is needed.
- **Uniqueness:**
  - `visits.invoice_no` (unique, partial) and `payments.receipt_no` (unique, partial) are **global unique indexes**. With the `ZM-` prefix a Zamzam number can never equal a Sono one (`INV-…` / `RC-…`). The trial `T-…` numbers also differ.
  - The two counters are independent: `doc_counters` (kind, year) for Sono, `branch_doc_counters` (branch, kind, year) for Zamzam. The global unique indexes are the cross-check.
  - **Gap:** both callers call `next_doc_no` directly. A Zamzam workspace would get **Sono's INV / RC sequence**. They must call `branch_doc_no(workspace.branch_id, kind)`, which already falls back to `next_doc_no` for the default branch, so Sono is unchanged.

## Functions that assume ONE live workspace (live scan of 119 functions containing `mode = 'live'`)
About 40 of them only *check* that the given `p_workspace` is live (`where id = p_workspace and mode = 'live'`). Those are **fine** and are not listed below. The rest either **pick one** live workspace with no parameter (a hard break) or **aggregate all live workspaces** (they mix branches). No function hard-codes the live workspace UUID (0 hits).

Scoping keys: **P** = add a `p_workspace` parameter, **U** = the user's active branch (`active_branch_id()` → `workspaces.branch_id`), **R** = the register / shift / visit's own workspace.

### Booking / queue / channels — 17
| Function | Pattern | Breaks with a 2nd live workspace | Scope |
|---|---|---|---|
| `clinic_reception.queue_board_agent(date)` | `select id into w … mode='live' order by created_at limit 1` | Queue display shows only the oldest (Sono) workspace | P (screen token → workspace) |
| `public.clinic_reception_bootstrap()` | picks the live workspace + `settings.live_enabled` | Every reception screen opens Sono | U |
| `public.clinic_reception_prepare_lead(lead, …)` | `select id into w … mode='live'` | Lead bookings always go to Sono | P (lead's branch) / U |
| `clinic_reception.bsms_act(v)`, `bsms_match(id)` | `… mode='live' order by id limit 1` | Vezeeta SMS bookings are matched only in one workspace | P (the SMS line's branch) |
| `public.clinic_reception_pbx_event(...)` | `select w.id into ws … mode='live'` | Calls are logged in one workspace | P (the PBX trunk's branch) |
| `public.clinic_reception_call_command_live`, `clinic_reception_calls_snapshot_live` | `order by created_at limit 1` | Call center sees one workspace | U |
| `public.clinic_reception_agent_set_communications`, `_agent_health`, `_agent_context(phone)` | any / all live | WhatsApp agent: one global switch; context mixes branches | P per branch number |
| `public.clinic_reception_checkin_candidates`, `_checkin_candidates_screen`, `_checkin_static` | all live by phone | A patient sees appointments in both branches (geofence is per site) | R (screen / location → workspace) |
| `public.clinic_reception_message_claim`, `_message_validate` | all live outbox | OK as a single outbox; the sender identity must become per branch | R |
| `clinic_reception.enable_management_pilot`, `prepare_cutover` | refuses `count(live) > 1` | One-off setup tools refuse a 2nd workspace | Replace with a per-workspace cutover |
| table `clinic_reception.settings` (one row: `live_enabled`, `business_day_cutoff`, `follow_up_fee`, `communications_enabled`) | global | One cutoff / fee for both branches | Add `workspace_id` / branch to settings |

### Cash / register / shift — 5
| Function | Pattern | Breaks | Scope |
|---|---|---|---|
| `clinic_reception.multi_payments_before_money_scope(p)` | `select id into ws … mode='live' order by id limit 1` | Multi-collect writes to Sono for a Zamzam patient | R (the invoice's workspace) |
| `public.clinic_finance_instapay(...)` | `'workspace_id', (select … mode='live' order by created_at limit 1)` | InstaPay deposits are tagged to Sono | R (shift → register → branch) |
| `public.clinic_reception_refund_settlement(ws, …)` | `if ws is null then select … limit 1` | A refund without ws lands in Sono | P required |
| `public.clinic_finance_corrections(...)` | `select id into ws … limit 1` | Receipt / amount corrections look in Sono only | R (the payment's workspace) |
| `clinic_finance.collect_before_external(...)` | reference check across all live | OK as a global duplicate check (wanted) | keep |

### Numbering — 3
| Function | Pattern | Breaks | Scope |
|---|---|---|---|
| `clinic_reception.next_doc_no(kind)` | counter by (kind, year) only | Zamzam continues Sono's INV / RC numbers | wrap: `branch_doc_no(branch, kind)` |
| `clinic_reception.payment_numbering()` (trigger) | `next_doc_no('RC')` | same | R (`new.workspace_id` → branch) |
| `clinic_reception.invoice_print_before_referrer(ws, visit)` | `next_doc_no('INV')` | same | R |

### Daily / close / management reports (aggregate every live workspace) — 26
`clinic_finance.dept_net_month` · `public.clinic_reception_finance_overview` · `public.clinic_finance_overview` · `public.clinic_finance_account_breakdown` · `public.clinic_finance_account_statement` · `public.clinic_finance_tax_report` · `clinic_finance.tax_doc` · `clinic_finance.month_end_lines` · `clinic_reception.platform_cut` · `public.staff_day_counts` · `public.staff_eval_day` · `public.staff_commitment_scan` · `public.staff_metric_actual_revenue` · `clinic_reception.nursing_kpi_compute` · `clinic_reception.review_inbox_before_source_fix` (picks one) · `public.center_closure_bookings` · `public.hr_day_shift` · `public.lead_revenue_summary` · `public.leads_dashboard_kpis` · `clinic_reception.lead_revenue_rows` · `clinic_reception.lead_supply_rows` · `public.clinic_finance_expenses_claims` · `clinic_finance.ec_claim_audit` · `public.contract_entity_financial_rows_before_money_scope` · `public.clinic_knowledge_feed` · `public.report_doctor_dues` (has `p_branch`, but its journal join is on any live workspace).
- **What breaks:** nothing errors, but every number becomes **group-wide**. Daily close, staff KPIs, nursing KPIs, platform cuts and the month-end statement mix Sono and Zamzam. Platform (Vezeeta) month-end must stay per branch if contracts differ.
- **Scope:** add `p_branch` (default `active_branch_id()`, `null` = group for managers) and filter `w.branch_id`. `report_workspaces(p_branch)` already shows the pattern.

### Doctor payouts — 6
`clinic_finance.doctor_balance` · `clinic_finance.doctor_debts` · `clinic_finance.desk_rx_fees` · `clinic_finance.desk_overpaid_cases` · `clinic_finance.doctor_statement_detail` · `public.clinic_finance_doctor_tax_suggest`.
- They aggregate the doctor's 2120 / 1194 lines over **all** live workspaces.
- That is correct for "what the center owes the doctor" (one company), but a **desk payout from a Zamzam cash box** could pay out Sono-earned fees.
- **Decision needed:** one balance for the group (keep), or per-branch balances with payouts limited to that branch (add `p_branch` / R).

### Others (fallback picks or helpers) — 14
- **Picks one live workspace when ws is null:**
  - `clinic_reception.source_fix_before_age_gate` / `source_fix_before_refee` (`select id into ws … limit 1`)
  - `public.clinic_reception_supplies_mode` (`limit 1`)
  - `public.clinic_reception_service_billing`, `public.clinic_reception_vitals_kit` and `public.clinic_reception_pharmacy_review` (fallback pick)
  - `public.inventory_patient_supply_context` (`select id into w … mode='live'` with no limit: it silently takes the first row)
  - **Fix:** P required, or U.
- **Lookups across all live workspaces:** `clinic_finance.patient_name_for_ref`, `public.patient_reception_visits`, `public.lead_counts_booked` / `_attended`, `public.lead_latest_booking`, `public.lead_service_department`, `clinic_finance.supplier_balance`.
  - These are **fine for a group-wide patient file** (owner item 10). `lead_service_department` needs a branch when the catalogues differ.
- **Triggers** `auto_link_lead_booking`, `sync_lead_booking`, `lead_booking_no_answer` / `_status_follow` and `weekly_generate_all` (loops all): OK.

### Top 5 riskiest
1. **Numbering:** `payment_numbering` + `invoice_print_before_referrer` → `next_doc_no`. Zamzam receipts and invoices would silently continue Sono's RC / INV sequence (a legal / tax document problem).
2. **Money writes to the wrong workspace:** `multi_payments_before_money_scope`, `clinic_finance_instapay`, `clinic_finance_corrections`, and `refund_settlement` / `pharmacy_review` / `service_billing` when ws is null. All silently pick Sono.
3. **Booking entry points:** `clinic_reception_bootstrap`, `prepare_lead`, `bsms_act` / `bsms_match`, `pbx_event`. All Zamzam bookings, leads, SMS and calls would land in Sono.
4. **Global `clinic_reception.settings`:** `live_enabled`, `business_day_cutoff`, `follow_up_fee` and `communications_enabled` are one row for both branches. Different hours or fees, or a separate WhatsApp line, are impossible.
5. **Doctor payout balances across branches:** `doctor_balance` / `desk_rx_fees` / `doctor_debts` can let one branch's cash box pay fees earned in the other, and the cash-box guard can't tell.
