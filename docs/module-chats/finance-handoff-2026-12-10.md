# «شات الحسابات الدائم» 1 → 2: handoff (2026-12-10)

From: Finance chat 1 (`session_01UqVZHZa2C69NVLaYXwdwR9`).
To: «شات الحسابات الدائم 2».
Main chat: **main chat 8** (`session_01UqVZHWDsu2Gdy2sGzXNYVm`). Report to it. Main chat 7 is closed.

Read `docs/module-chats/finance.md` for the module's long-standing scope and history. This file adds **what happened 12-08 → 12-10** and **what is still open**.

## 0. Standing instructions (keep verbatim intent; copy into any sub-agent prompt)

### Talking to the owner
- **Every reply to the owner is in Egyptian Arabic only.** Code, commits, PRs and messages between chats may stay in English.
- Models are assigned by the main chat. Don't change model without its agreement.
- **Succession rule (owner 2026-12-08).**
  - A new chat inherits the standing instructions and the DONE / WAITING lists.
  - Approval phrases («نزّل …») are typed by the owner in the main chat only.
  - We prepare; main executes (dry-run, apply, merge, release).

### Live access
- **Never write live.** Never merge or deploy.
- **Live reads go through the mailbox only:**
  1. `bash scripts/claude-db.sh request sql "<q1>" "<q2>" …` (≤25 queries).
  2. Run EXACTLY the printed `insert into public.ops_mailbox…` with the Supabase MCP `execute_sql` on `uuijfbpgvtdxgaosqpxo`. Each request mints a new key, so always use the latest printed statement.
  3. `bash scripts/claude-db.sh wait <id>`.
  - That MCP may be used only for the mailbox insert, nothing else (`docs/claude-server-access.md`).

### What a money / permission change must ship with
- A migration + a rollback that restores the **exact** previous bodies. Pattern: a saved-defs table + exact-once anchor patches + an md5 guard on the bodies you build on.
- A self-contained `tests/*-live-rollback.sql`:
  - the migration body verbatim between `-- >>> body >>>` / `-- <<< body <<<`;
  - PASS/FAIL per step and real roles (the `docs/LIVE-TESTS.md` plain-admin snippet);
  - ends in `ROLLBACK`;
  - passes `node tests/live-rollback-fixtures.mjs`.
- A PGlite test. Point node_modules at `../pcu/node_modules` via a symlink in your worktree, then remove the symlink before commit.
- A help article (one file) and a decision file in `docs/owner-decisions/02-work-and-accounts/`.
- Send the md5s to main.

### Live-test gotchas learned the hard way
- **GENERATED ALWAYS identity columns on live:**
  - `clinic_finance.cash_vouchers.voucher_no`
  - `clinic_finance.entries.event_no`
  - `clinic_reception.invoices.invoice_no`

  Temp inserts need `overriding system value`.
- **`main_custody_log_check`** = `from_admin <> to_admin`.
- **`clinic_finance.booking_access()`** refuses when there is no admin. So `treasury_booking_snapshot_base` / `handover_booking_base` / `clinic_booking_snapshot` need a signed-in jwt (`set_config('request.jwt.claims', …)`). This dates from October; no cron calls them.
- **PL/pgSQL variables must not share names with columns** (`code` → `v_code`).
- **Read live check constraints and NOT NULLs** for every temp-row table before writing fixtures. Mirror them in PGlite.
- **The session_replication_role=replica bypass** works on the live test bridge.

### Repo rules (CLAUDE.md 1–13)
- Never edit generated files. After `node scripts/build-generated.mjs`, `git checkout --`:
  - `assets/js/dashboard-help-data.js`
  - `assets/js/dashboard-help-fields.js`
  - `docs/OWNER-DECISIONS.md`
  - `docs/dashboard-help-fields.json`
- Never change an existing `?v=`. New scripts/styles go in ONE file `assets/index/<file>.json` (`src`, `after`).
- File names must follow `tests/modules-map.cjs`: `assets/js/<folder>/<folder>-*.js`.
- Rule 11: nothing removed without the owner's order. Every PR has «اللي اتشال».
- No patient names or phones in the repo / PRs.

### Commit and PR trailers
- Commits end with:
  - `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  - `Claude-Session: <your session link>`
- PR bodies end with «🤖 Generated with [Claude Code](https://claude.com/claude-code)» + your session link.

### Guides
**Every guide must show the dashboard on a phone screen, with numbers on the steps — like the booking guide** (owner 2026-12-09; `docs/guides/README.md`). Tooling: `docs/guides/_lib/guide-kit.cjs`. Rendered pages go on `claude/guide-pages-*` branches, and main publishes them with `scripts/publish-guide.mjs`.

## 1. Owner decisions in this period (all have decision files)
- **Lenos beauty supplies:**
  - Paid 3,855 from November platform money.
  - Booked Dr 2111 / Cr 2112 as a one-time exception, «موافق على الاستثناء».
  - Items finished inside services, «ما قالت مفيش يا سيدي».
  - `docs/finance/platform-settlement-notes.md`: **the November platform audit must NOT accrue these 3,855 again.**
- **Expenses guide:** must show phone screens (v1 text-only was rejected). Live as v4, 37 pages.
- **Recurring monthly expense** «اعمل المصروف الشهري المتكرر»:
  - Live (#1325). Cron job 55, `ssmpd-recurring-expenses-daily`, `17 5 * * *`.
  - Bank / InstaPay only.
  - The requester is the template owner; approval is maker≠checker.
- **Contracts per SWNW_Contracts.xlsx** «حدث التعاقادات علي الملف»; detailed answers are in #1331.
  - «خصم الكمية» = a **yearly cashback paid to the insurer**, not a discount.
  - Press has two arrangements:
    - cash: Sono −30%;
    - deferred: syndicate 2026 + 5% admin, referral letter + valid card, from 2026-10-01.
  - Physio by organ count:
    - new services «— عضوين» / «— 3 أعضاء أو أكثر», Sono 2× / 3×;
    - per-contract prices;
    - a Limitless own list.
  - SehaOne psychiatry 200.
  - Mednet / MedRight start 2026-09-01.
- **Zamzam / branches:**
  - «سونو وزمزم كيانين منفصلين تماما».
  - **See all branches = owners (super_admin) + financial_manager ONLY.** The GM is branch-scoped (explicit owner order, rule 11 noted).
  - ZM-INV-YYYY-NNNNNN numbering (same pattern as Sono, yearly reset).
  - Inter-branch internal price: fixed per service, set by the FM, both directions.
  - Zamzam: one main treasury + sub-registers («خزنة رئيسية وخزن فرعية»).
  - **Doctor balance: separate per branch** «حساب كل فرع لوحده»:
    - debts are settled only in their branch;
    - offboarding settlement per branch;
    - the statement follows the top-bar picker.
  - **Total finance separation, enforced on the server:** «عايز فصل تام…», «الفصل يبقي آمن تماما». The safety requirements:
    - Sono byte-identical;
    - no silent drops;
    - deny on direct calls;
    - cron unchanged;
    - small PRs with exact rollbacks;
    - no write changes mixed in.
  - **Patient archive per branch.** Zamzam staff never see Sono patients.
  - Zamzam rent: 350,000/month, 6 months grace, +10%/yr, as an auto monthly expense. **NOT built yet** (see §4).
  - org_company CR 34421 / tax 758688423: written live by main.

## 2. DONE (live, merged)
- **#1301:** cash_limit post-close.
- **#1302 + #1326:** approval window «راجع هنا قبل ما تقرر», plus FM read of doctor-payout detail.
- **#1314 / #1317 / #1318:** expenses guide v1 → v2 → v4 (37 pages); HR «حساب مرتب» table at 390px.
- **#1316:** lenos ops scripts applied + Dr. Khuloud card «خامات التجميل». Verified live: balances 0, 5123 +3,855, 2112 +3,855.
- **#1323:** platform settlement notes (docs). *Check that it merged.*
- **#1325:** recurring monthly expenses (cron job 55).
- **#1327:** branch doc numbering (ZM-RC / ZM-INV).
- **#1328:** report branch source (report_gl from entries.branch_id; dept_net_month(p_branch); consolidated with 1180 eliminated).
- **#1330:** top-bar branch picker + see-all = SA + FM.
- **#1332:** branch-scoped main-treasury lookups (13 functions).
- **Zamzam main treasury created live:** «الخزينة الرئيسية — زمزم», account 0102010203. Script `scripts/sql/zamzam-main-treasury-2026-12-10.sql` at e0bfe1ae, branch `claude/zamzam-main-script-verify`.
- **#1334 (PR A):** finance branch scoping for treasury / shifts / handover / custody / counts / badges / overview.
  - Helpers: `visible_branches`, `branch_visible`, `branch_foreign_ids`, `json_list_scope`, `branch_scope_json`.
  - Live 155/155; timing ≤ 1.06×.
- **#1335:** doctor balance per branch.
  - `payout_branch_guard` trigger.
  - `doctor_payouts` / `desk_payouts.branch_id`.
  - 2-arg / 4-arg overloads.
  - Statement follows the picker.
- **#1336 (PR B):** account / register statements (patient names), cash vouchers, entry origin/people, tax report scoped.
- **#1331 partially:**
  - Migration 20261210010000 (yearly tiers `period_basis`): applied.
  - Ops dry-run 87/87 OK.
  - **Check with main** whether the ops apply + migration 20261210200000 (claim_admin_fee from the used contract) were applied.

## 3. WAITING / OPEN
| Item | State | Next step |
|---|---|---|
| **#1340 PR C:** payroll / suppliers / bank / claims / month-end / partner expenses / tax & insurance months | Live dry-run 120/127 with a **REAL LEAK**: a temp Zamzam claim reaches Sono viewers (snapshot for gm / sa_sono; entity_claims for accountant / gm / sa_sono). The worker was fixing it and was blocked on a mailbox permission prompt. | Find the leak path (Zamzam main now exists live, so the short-circuit is off for scoped users). Fix without weakening the test. **Main's ask:** under «زمزم», month-end and expenses-claims show an EMPTY view, not a refusal. Rebase on main (B merged). Send md5s. Worktree `/tmp/…/wt-c` is session-local and won't survive; use branch `claude/finance-branch-scoping-c`. |
| **#1344 PR D:** Accounts home tiles per branch («مستحقات الأطباء» on Zamzam) | Live dry-run 8/8 OK | Waits for the owner's words in main |
| **Ops reset:** the 2 super_admins with «زمزم» picked → Sono (`supabase/ops/20261210_active_branch_reset_sono*.sql`, apply 9922c813 / dry-run e8b849b7) | Not run; the owner is asking | Main / owner decides |
| **Zamzam rent auto-expense:** 350k, 6-month grace, +10%/yr | Not built | Extend #1325 templates: an explicit branch FK + start_date + grace_months + yearly_step_pct. Migration + live test + UI + guide pages |
| **HR branch link for payroll** | Not built | `clinic_people.people.branch` is free text, so Zamzam payroll / tax / insurance stay empty after PR C. Needs a real branch FK on people (HR chat) and then the finance reads use it |
| **admin_branches rows for Zamzam staff** | Data step for main | Anyone with no row defaults to Sono |
| **clinic_finance_snapshot remaining nested embeds / reception reads** | Reception chat (#1333, #1339 done for clinic_booking_snapshot) | Coordinate |
| **Physio doctor contracts** for the new codes (عضوين / 3+) | Not done (money / permission rows) | If physio providers are paid per exact code: doctor_contracts via the doctor-contracts screen (maker-checker) + provider_service_scopes + service_specialties after sync |
| **SehaOne lab = Cairo Curative 2021 +10%** | Waiting for the list | Add a rule when the list arrives |
| **period_basis column comment** says "discount" | Cosmetic | One-line COMMENT in the next contracts migration |
| **Reception payer dropdown:** two contracts of one entity look identical; rule-only contracts (Press, MediConsult) don't appear in reception | Known limitation | UI / RPC follow-up (clinic_reception_payer_options) |
| **Inter-branch automation:** lab/radiology internal prices, stock transfers at cost, salary split via 1180 | Not built (step-1 P4) | After C / D |
| **Older open owner questions:** #1265 (past-day cases ticked by default? «اتصرف النهارده» by workday?); whether a pocket refund repayment (custody 2135) needs approval | Unanswered | Ask via main if still relevant |

## 4. Useful pointers
- Gap analysis + mockups: branch `claude/zamzam-step1-mockups`, folder `zamzam-step1/` (gap.md has the single-workspace function list and the numbering answer).
- Scoping design docs: `docs/finance/branch-scoping-pr-a.md`, `-pr-b.md` (and C's when merged).
- Timing script pattern: `scripts/sql/finance-branch-scope-a-timing.sql`. Gate: the scoped user's median ≤ 1.5× with a Zamzam row present.
- Coordinating chats:
  - Reception chat `session_01UqVZHYL8W34thQiTksT1Wj` (non-finance branch scoping, labels, archive).
  - Zamzam design chat `session_01UqVZHXJVFG4MV8G968iYnM`.
- Branch API for the UI: `window.SSMPDBranches.load()/.context()` (`active_branch_id`, `branches`, `can_switch`) and the event `'ssmpd:branch-change'`. Keep the names and shapes stable (Reception depends on them).
