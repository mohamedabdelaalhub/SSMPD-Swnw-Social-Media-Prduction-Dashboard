> **Update 2026-12-04 (after the live dry-run):** live already has a branch model. The build therefore reuses `public.inventory_branches` (Hadayek `00000000-…0002` = default, plus Zamzam and Group office added as rows, with Kazan mall kept as it is). It also reuses `clinic_reception.workspaces.branch_id` and the existing «بيانات الشركة والفروع» tab (`org_company` CR/tax and `org_documents` licences). No parallel `public.branches` or `company_profile` is created. Finance-only attributes live in `public.branch_settings`. The rest of this proposal stands.

# Zamzam step 1: branches in finance, invoices, treasuries and reports (proposal, nothing built yet)

Source: `docs/hospital-zamzam/vision/zamzam-inpatient-vision-v4.md` §2, §3 and §16 item 1. Mockups are in this folder. `layout-check` PASSES at 1440/1024/390 for `branch-selector.html` and `treasuries.html`, and at 1024 for `invoice-header.html`.

## 1. Where the branch dimension goes (schema survey)

`clinic_finance` and `clinic_reception` are private schemas. Clients never touch them, so every read and write goes through a `public.*` SECURITY DEFINER RPC: 103 `clinic_finance_*` and 102 `clinic_reception_*`. "RLS scoping" for branches therefore means a branch filter inside those RPCs. Policies on the private tables would add nothing.

**Finance roots. Branch is a real column here:**
| Table | Defined at | Why |
|---|---|---|
| `clinic_finance.registers` (treasuries) | `20261017003349_clinic_cash_control.sql:9`; kind/account at `20261018205000_accountant_chart_treasury.sql:34-38` | Each branch has its own treasuries |
| ↳ `treasury_one_main` unique index | `20261018205000_accountant_chart_treasury.sql:39` | Must become one main treasury **per branch** (owner decision 2026-11-30 says "one main treasury", see risk R1) |
| `clinic_finance.shifts` | `20261017003349_clinic_cash_control.sql:10` | Derived from register (no client input) |
| `clinic_finance.entries` (journal header) | `20261017003349_clinic_cash_control.sql:16` | **The P&L key.** 14 insert sites in 12 files, main helper `clinic_finance.post(...)`. One BEFORE INSERT trigger stamps the branch from shift→register, else the default. No function body changes |
| `clinic_finance.invoices` / `payments` / `requests` | same file lines 13/14/15 | Branch of the document (per-branch lists and numbering) |
| `clinic_finance.treasury_transfers` | `20261018205000_accountant_chart_treasury.sql:66` | Cross-branch transfer = inter-branch current account |
| `desk_payouts`, `drawer_requests`, `cash_vouchers`, `peer_handovers`, `main_custody_log`, `employee_debts`, `ec_*` expenses | see `create table` list (e.g. `20261117230000…:40`, `20261126100000…:38`, `20261020205554…:2`) | Get the branch through shift/register; a column only where there is no shift |
| `clinic_finance.tax_settings` (single row) | `20261122280000_tax_invoices_portal.sql:30` | Stays company-level (one tax return). Licence number goes on the branch row |

**Reception:** every table already carries `workspace_id` (`20261017041224_reception_workspace.sql:4-22`), and there is exactly one live workspace (`20261017141121_reception_native_cutover.sql:17,21`). Proposal: put `branch_id` on `clinic_reception.workspaces` only, and 100+ tables inherit it. Zamzam gets its own live workspace in a later step (when Zamzam outpatient goes live). Blockers to fix then: `unique(owner_id,mode)` (line 4) and 6 "the one live workspace" lookups (`grep "select id into w from clinic_reception.workspaces where mode='live'"`). Step 1 only adds the column and backfills it, so there is no behaviour change.

**Numbering:** `clinic_reception.next_doc_no(kind)` + `doc_counters(kind,year)` at `20261119030000_reception_invoice_receipt_numbers.sql:19-30`, used at :88 (RC) and :120 (INV). Sono keeps `INV-/RC-YYYY-NNNNNN` on the same counter row, so numbering continues unbroken. Zamzam uses its own kinds `ZM-INV` / `ZM-RC` on the same table (new rows, so no PK change).

**Reports:** `public.clinic_finance_reports(p_from,p_to)` builds profit_loss and balance_sheet from `lines`/`entries` (`20261017013144_clinic_opening_reports.sql:70-74`). Also `clinic_finance_overview()` (`20261118050000_finance_overview.sql`), `clinic_finance_tax_report(p_from,p_to)` (`20261122280000…`) and `clinic_finance_account_statement(...)` (`20261201230000_treasury_statement_details.sql`). They are filtered by the caller's visible or selected branches. The tax report gets a company total plus a per-branch breakdown.

**JS:** treasury and report screens are `assets/js/finance-treasury.js`, `finance-reports.js`, `finance-cash.js` and `treasury-accordion.js`. Print header is `assets/js/swnw-print.js:45-46` (`page()`/`flow()`). The selector is a new small `assets/js/branch-selector.js` in the shell, plus a help article (rule 6).

## 2. Migration plan (zero behaviour change for today's users)

1. `public.branches(id, code, name_ar, name_en, kind 'branch'|'group_office', license_no, doc_prefix, is_default, active)` and `public.company_profile` (single row: group name «مجموعة سونو الطبية» / Swnw healthcare group, legal name «شركة دار النقاهة الطبية», CR, tax no, logo). Seeded with 3 rows using **fixed UUID literals**: Sono Hadayek El-Ahram (default, `doc_prefix=''`), Zamzam (`ZM`), and Group management (group_office).
2. `public.admin_branches(admin_id, branch_id)`, backfilled so **every current admin → Sono**. Helpers (SECURITY DEFINER): `public.my_branch_ids()`, `public.can_see_branch(uuid)`. super_admin and general_manager see all.
3. `alter table … add column branch_id uuid not null default '<sono-uuid>' references public.branches`. A constant default is a metadata-only change in PG ≥11: no table rewrite, no triggers fire, and existing rows read as Sono in place.
4. BEFORE INSERT triggers on `entries`, `shifts`, `invoices`, `payments` and `requests` derive the branch from register/shift. The client never sends it. **No existing RPC signature changes** (see R3).
5. `treasury_one_main` becomes `unique(branch_id) where treasury_kind='main'`. For Sono this is identical to today.
6. Read RPCs add `and public.can_see_branch(x.branch_id)`. Owner and GM get an optional "active branch" filter stored per user (`public.set_active_branch(uuid|null)`). Reads use it; writes never do.
7. New accounts: `1180 جاري الفروع` (asset, per-branch sub-ledger) and a `group_office` branch for group overhead. Inter-branch moves post one balanced entry whose lines carry the branch at line level (`lines.branch_id`, defaulting to the entry's branch), so company total = 0. Company P&L = Sono + Zamzam − group.
8. Print: `swnw-print.js` gets a facts band (branch, CR, tax no, licence) from `company_profile` + `branches`, plus a per-branch letterhead image (Sono's stays the current PNG).
9. Tests: PGlite SQL test (default backfill, per-branch numbering, Sono counter continuity, staff isolation, inter-branch nets to zero), DOM test of the selector with the real roles, and a `tests/branches-live-rollback.sql` live dry-run that rolls back (run by main chat 7). Rollback file in `supabase/rollbacks/`.

## 3. Risks
- **R1. Owner decision conflict:** "the main treasury is only one" (OWNER-DECISIONS 2026-11-30). This must become "one main treasury per branch". **Needs the owner's explicit OK.**
- **R2. Money paths:** branch is derived in triggers from register/shift, never from the client, so a Sono shift cannot post into Zamzam. Transfers between registers in different branches are refused unless they go through the inter-branch route (two-person approval as today). The cash-cap guard (`post`) stays per register, unchanged.
- **R3. RPC signatures:** adding a defaulted param via `create or replace` creates an overload and PostgREST "could not choose candidate" errors. So no signature changes: the branch comes from triggers plus the per-user active-branch setting.
- **R4. Numbering continuity:** Sono keeps the same `doc_counters` rows (`INV`,`RC`,year). Only new kinds are added. Test: the next Sono number after migration = last + 1.
- **R5. Reception single-live assumptions:** 71 `mode='live'` uses. Step 1 does not add a second live workspace. That waits for the Zamzam outpatient step, with a fix list.
- **R6. Letterhead:** the current paper footer carries the Hadayek El-Ahram address and phones. Zamzam needs a group/branch letterhead plus a hospital stamp (assets from the owner). The CR number and licence numbers are missing (tax no 758-688-423 comes from the current letterhead).
- **R7. Reports performance:** the branch filter on `entries` needs an index `(branch_id, business_date)`.

## Removed
Nothing is removed. Everything is additive.
