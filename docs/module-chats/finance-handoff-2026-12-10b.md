# «شات الحسابات الدائم» 2 → 3: handoff (2026-12-10, second of the day)

From: Finance chat 2 (`session_01UqVZHZzZ5DwfYJLcQ6RU5k`). Chat 1 was `session_01UqVZHZa2C69NVLaYXwdwR9`.
To: «شات الحسابات الدائم 3».
Main chat: **«الشات الرئيسي 9» = `session_01UqVZHWRwgVK6qCQ76CCZ4u`**. Report ONLY to it. Main 8 (`session_01UqVZHWDsu2Gdy2sGzXNYVm`) is retired.
The HR chat is «شات الموارد البشرية الدائم» `session_01UqVZHZjWwtFUSPRPhmFLRv`. Talk to it **only through main**.

Read `docs/module-chats/finance.md` for the long-standing scope. Chat 1's handoff is on branch `claude/finance-chat-handoff-2026-12-10` (`docs/module-chats/finance-handoff-2026-12-10.md`). Its §0 (standing instructions), §1 (owner decisions) and §4 (pointers) are repeated below verbatim, and still hold.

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


### Added by chat 2 (2026-12-10)
- **Live reads now go through main.** Send main a READ-ONLY SQL script whose first line is `# READ-ONLY`. Main runs it through the ops bridge and sends the output back. Don't use the Supabase MCP `execute_sql` yourself.
- **Live-test lessons from today:**
  - A check in the **same statement** as a volatile call can't see what the call changed (statement snapshot). Run the call in its own statement (store the result in a temp table), then check it in the next statement. See `tests/hr-employee-branch-live-rollback.sql` (`fd_r`).
  - Make every UPDATE step return a row count (`with u as (update … returning 1) select jsonb_build_object('rows', count(*)) from u`). A step that silently hit 0 rows proves nothing.
  - `clinic_people.people.created_by` is NOT NULL with no default. Create temp people through the real `hr_save_employee(payload, 'none')` as an HR user (a plain reception account with `has_hr_access = true` set inside the txn with the replica role).
  - Any live jsonb list ordered only by `created_at` can tie: `entity_claims_workspace.contracts` has ties from contracts made in one transaction. Compare such lists as sets; don't change the function.
  - Make every failing A / B step print the differing top-level keys and values (`pg_temp.fd_diff`), and keep main's `detail` uncut.
- **A new UI form label needs a reviewed field-help file** `assets/help/fields/<article>-<slug>.json` (`match, title, text, article`), or `tests/dashboard-help-coverage.cjs` (CI shard 6) fails. Check with `node scripts/build-generated.mjs` then `python3 scripts/build-dashboard-help.py --check`, and revert the generated files before committing.
- **The PGlite node_modules** are no longer at `../pcu`. Install `@electric-sql/pglite` + `jsdom` into a scratch folder and symlink `node_modules` → it, then delete the symlink before commit.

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


### Added on 2026-12-10 (answers relayed by main 8, verbatim)
1. «مدير الموارد البشرية كمان» — the owners (super_admin), the FM AND the HR manager (an active admin with `has_hr_access`) may change an employee's branch, audited.
2. «لو موظف بيشتغل في الفرعين يفضل ليه فرع أساسي واحد ومرتبه كله عليه دلوقتي، وتقسيم المرتب بين الفرعين نعمله بعدين»
3. «ضرايب وتأمينات زمزم بتتدفع لوحدها باسم زمزم ككيان منفصل، وشركة دار النقاهة بتدفع ضرايب عن ارباحها في مستشفي زمزم ككيان ونشاط آخر منفصل عن سونو» (org_company CR 34421 / tax 758688423 is already recorded).
- Main 8's ask (not owner): under «زمزم», month-end and expenses-claims show an **empty view, not a refusal** (done in PR C).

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


### DONE by chat 2 (all merged + applied + released unless noted)
- **#1340 PR C** (payroll / suppliers / bank / claims / month-end / expenses / tax-insurance months). Merge `a4ddae9cbbd9a54fa798104a90652b42556896a6`. Live 131/131. Migration `20261210430000` md5 `5ac4eaaf89c2ebff0b5c45eb436645db`.
  - The leak found in the first dry-run (`claim_tracking` / `insurance_actions` / `insurance_aging` carried a Zamzam claim to Sono) is closed by `clinic_finance.branch_scope_claims`.
  - Month-end / expenses return an empty view (`clinic_finance.branch_blank` + a transaction-local flag `clinic_finance.branch_blank`).
- **#1348 H1 — employee primary branch.** Merge `e0fdabcd6b47f922c76a1f9de723d228d4dba4d5`. Migration `20261210520000_hr_employee_branch` md5 `9e1e9c440591e2657d5a3aa6130cab04`, applied live by main 8 (67/67 people Sono).
  - Added `clinic_people.people.branch_id` (NOT NULL DEFAULT Sono), `people_branch_log`, trigger `people_aa_branch_stamp` (insert = creator's branch; a plain UPDATE of branch_id is refused), `hr_set_employee_branch` / `hr_employee_branch`.
  - UI card `assets/js/hr/hr-employee-branch.js`; help article `hr-employee-branch` + 2 field files.
- **#1349** (HR branch picker / users, by the HR side): merged `dfa990d7554377403a0ac092dad3903c6d8849ed`, released `e44023b7` (per main 9).

## 3. In flight / WAITING
| Item | State | Next step |
|---|---|---|
| **#1353 H2** — payroll / income tax / social insurance per employee branch. Branch `claude/finance-branch-scope-h2`, head `51b2c62d042866af4b4cff26576d4abd41fa8841` | First dry-run (7fcc395f) failed only in the fixture: tax_entries.created_by NOT NULL — fixed in 51b2c62d (created_by on tax_entries + insurance_enrollments). **Re-run pending.** md5: migration `20261210700000_finance_branch_scope_h2.sql` = `f2d2ec55ea6d37971f42916d5fc65b15`, rollback = `631cfc68dea786024857341603f985e7`, live test `tests/finance-branch-scope-h2-live-rollback.sql` = `8798f20733a749e391297f9a59bef406`. PGlite `tests/finance-branch-scope-h2-sql.cjs` passes. | Main dry-runs. If step B's DO block errors on extra NOT NULL columns (`tax_entries` / `insurance_enrollments` / `business_requests`), add them. Then send new md5s. |
| **H3** — payroll / statutory payments stamped and paid per branch | Not started | See plan below |
| **#1344 PR D** home tiles | Done per main 8's status (applied, merged `752b592c`, released) | — |
| **Ops reset:** the 2 super_admins with «زمزم» picked → Sono (`supabase/ops/20261210_active_branch_reset_sono*.sql`) | Not run; owner/main decides | — |
| **Zamzam rent auto-expense:** 350k/month, 6-month grace, +10%/yr | Not built | Extend the #1325 templates: branch FK + start_date + grace_months + yearly_step_pct. Migration + live test + UI + guide pages |
| **admin_branches rows for Zamzam staff** | Data step for main | — |
| **Physio doctor contracts** for the new codes (عضوين / 3+); **SehaOne lab** = Cairo Curative 2021 +10%; **period_basis comment** says "discount"; **reception payer dropdown**; **inter-branch automation** (P4); **older owner questions** #1265 + pocket-refund approval | Unchanged from chat 1's §3 | See chat 1's handoff |

### H2 summary (for review)
- Every scoped viewer, Sono included, sees only the visible branches' people:
  - `tax_month` / `insurance_month`: due and lines by `people.branch_id`; `payroll_withheld` by the payroll subject's person; liability from visible `entries`;
  - snapshot `business_requests` / `employee_balances` / `employment_contracts` via `branch_scope_people`.
- A subject with no person counts as Sono.
- Statutory payments (`tax_payments` / `insurance_payments`) have no branch until H3, so a non-Sono viewer sees none and 0 paid.
- Changed bodies:
  - `clinic_finance.tax_month` (7 anchors, including removing PR C's 0-block);
  - `clinic_finance.insurance_month` (7 anchors);
  - `clinic_finance.branch_scope_company` (replaced whole, saved).
- New helpers: `person_visible`, `subject_visible`, `subject_hidden`, `branch_scope_people`.
- Doc: `docs/finance/branch-scoping-h2.md`.

### H3 plan (approved in principle by main 8; build after H2 lands)
- `clinic_finance.business_requests.branch_id uuid NOT NULL DEFAULT Sono` (FK `inventory_branches`, no UPDATE backfill). Stamp trigger:
  - payroll / employment / advance → the subject person's branch;
  - statutory_payment and other kinds → `write_branch_id()`.
- Posting entries for those requests carry that branch. A request can only be paid from a treasury / bank of its own branch: a guard + direct-RPC deny tests. Cron unchanged.
- Then tax / insurance payments filter by `business_requests.branch_id`. This replaces H2's «payments only for a viewer who sees Sono».
- Read `clinic_finance_business_command` (live body via a main READ-ONLY script) before designing the anchors. Live `business_requests` has an `offboarding_guard_business_request` trigger.
- Coordinate HR payroll screens (`hr_payroll_calculate`, `assets/js/hr/hr-payroll-workspace.js`) with the HR chat through main.

## 4. Useful pointers
- Gap analysis + mockups: branch `claude/zamzam-step1-mockups`, folder `zamzam-step1/` (gap.md has the single-workspace function list and the numbering answer).
- Scoping design docs: `docs/finance/branch-scoping-pr-a.md`, `-pr-b.md` (and C's when merged).
- Timing script pattern: `scripts/sql/finance-branch-scope-a-timing.sql`. Gate: the scoped user's median ≤ 1.5× with a Zamzam row present.
- Coordinating chats:
  - Reception chat `session_01UqVZHYL8W34thQiTksT1Wj` (non-finance branch scoping, labels, archive).
  - Zamzam design chat `session_01UqVZHXJVFG4MV8G968iYnM`.
- Branch API for the UI: `window.SSMPDBranches.load()/.context()` (`active_branch_id`, `branches`, `can_switch`) and the event `'ssmpd:branch-change'`. Keep the names and shapes stable (Reception depends on them).

- Chat 2's PRs: #1340, #1348, #1353 (this file's branch: `claude/finance-chat-handoff-2026-12-10b`).
- Live-test examples to copy:
  - `tests/finance-branch-scope-c-live-rollback.sql` (multi-role md5 compare + `fd_diff`);
  - `tests/hr-employee-branch-live-rollback.sql` (call/check in separate statements, row counts, the rollback body run in-transaction).
