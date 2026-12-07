# Permanent «Finance module» chat — handover file

> **Owner of this module:** the permanent «الحسابات» chat, started by main chat 7 (`session_01UqVZHYF9MtEwcAjb4un9MQ`).
>
> **Scope:**
> - everything under `assets/js/finance/` and all `clinic_finance.*` SQL;
> - treasuries and shifts;
> - «الوارد والمنصرف» movements (print, Excel and PDF);
> - doctor contracts, dues and payouts, including the partial payout (#1111);
> - account statements;
> - insurance contracts and claims;
> - ads and cards debts («مصروفات ومطالبات»);
> - the Zamzam branches in finance (#1097).
>
> **Sources:** handover notes sent on 2026-12-04 by the «الوارد والمنصرف», «زمزم الخطوة 1», «فصل الأرقام المالية», «مصروفات ومطالبات» and «مصدر الحجز / عقود الأطباء» chats, plus the repository. Last updated 2026-12-04.

## 0. Hard rules (copy them into any sub-chat)
- **Every reply to the owner (Mohamed) is in Egyptian Arabic only, never English.** Code, commits, PRs and messages between chats may stay in English.
- The main chat assigns each chat's model. Never change your model without the main chat's agreement.
- Read these first:
  - `CLAUDE.md` (rules 1–13)
  - `docs/OWNER-DECISIONS.md`
  - **New owner decision = a NEW file** `docs/owner-decisions/<NN>-<section>/YYYY-MM-DD-<slug>.md` (one «- …» bullet). Never edit `docs/OWNER-DECISIONS.md`: it is generated after merge (owner 2026-12-04, `docs/NO-MERGE-CONFLICTS.md` phase 3).
  - **Help article = a NEW file** `assets/help/articles/<id>.json` (edit an existing one in its own file); never commit `assets/js/dashboard-help-data.js` — it is generated (CLAUDE.md rules 6 and 13, `docs/DASHBOARD-HELP.md`).
  - `docs/CLINIC-CASH-CONTROL.md` (the reference for the whole finance cycle)
  - `docs/NO-MERGE-CONFLICTS.md`
  - `docs/MODULES-MAP.md`
  - `docs/EXPENSES-CLAIMS.md` (for «مصروفات ومطالبات»)
- **Never write to the live DB and never merge.** Main chat 7 does every live dry-run, apply, merge and release, and only with the owner's exact words.
  - What we deliver: a PR + a migration + a rollback in `supabase/rollbacks/` + a live dry-run file that rolls back.
  - Live reads go through `scripts/claude-db.sh`, never through Supabase MCP (the old project is closed).
- **Accuracy first.** Every money or permission change needs a `tests/*-live-rollback.sql` and a rule-9 table (button + role + RPC that was proven).
  - The dry-run is one transaction that ends in `ROLLBACK`.
  - It runs every statement of the migration (the body goes between `-- >>> body >>>` and `-- <<< body <<<`).
  - It uses the real roles: reception Mazen, financial_manager Mahmoud, general_manager Shorouk, and super_admin.
- Read fixtures as `postgres`. Open `authenticated` windows for RPC calls only.
- No patient names or phones in the repo or in PRs.
- Every new file goes inside `assets/js/finance/`. Reception is in `assets/js/reception/` and contracts are in `assets/js/contracts/`.
- New `<script>` tags use `?v=1`. **Never change an existing `?v=`** or the help `"version"` (rule 2). Stamps are computed after merge.
- New script/stylesheet (since 2026-12-07): add ONE file `assets/index/<file name>.json` with `src` and `after` — never edit `index.html` or `tests/index-assets.txt` (generated; `docs/NO-MERGE-CONFLICTS.md` phase 4).
- The help article is mandatory in the same PR. Put it right after the last article with the same `"tab"` (rules 6 and 13).
- Every PR has a section «اللي اتشال» (rule 11). Update PRs with a merge commit only; force-push is refused.

## 1. What's live
| Item | PR | Short summary |
|---|---|---|
| Finance files moved into a folder | #1110 | 52 files moved to `assets/js/finance/`. Paths only. |
| «الوارد والمنصرف»: period summary + department | #1087 | Migration `20261204100000_movement_people_department` (`clinic_finance.movement_people`, `doctor_names`). Print «الوارد والمنصرف». |
| «الوارد والمنصرف» Excel + doctor + payer | #1106 | Card «كل الحركات بالتفصيل». See details below. |
| «الوارد والمنصرف» PDF | #1109 | UI only. See details below. |
| Partial doctor payout «صرف جزء» | #1111 | Merged on `main` and approved by the owner («طبّق وانشر الصرف الجزئي للدكاترة»). See details below. |
| Hotfix: cash payout references not unique | #1113 (**PR still open**) | Applied live 2026-12-04 18:42Z. See §4. |
| Zamzam step 1: branches in finance | #1097 | Migration `20261204230000_branches_foundation` (md5 `7f597fef…`). See §2. |
| Doctor contracts per the owner + merge of Lina's records | #1093 | Applied live 2026-12-04 03:09Z. See §3. |
| «مريض الدكتور نفسه» / internal referral 10% / «تحويل من دكتور» | #1079 / #1080 / #1078 | A second rate in the doctor's contract, an automatic referral commission, and a booking source. |
| Expenses and claims, foundation | #1042 | See §5. |
| Money separation, merged parts | #1043, #1045 (+#1055), #1059, #1056, #1076, #1077 | See §6. |

**#1106 details**
- UI in `finance-shift-movements.js`:
  - New button «⬇ تصدير الوارد والمنصرف Excel» (`data-mv-export="ioxlsx"`).
  - It is built from the same `ioModel` the print uses, so it has the same columns, totals and filters.
  - The doctor column «الطبيب» appears on the print, both Excel files and the screen.
  - The «جهة التعاقد» column: `payerOf(r)` = `payer_names` || `insurance.payer` || «سونو», for patient rows only.
- Migration `20261205010000_movement_payer_name`:
  - Read-only `create or replace` of `movement_people`.
  - The old body is saved in `movement_people_saved_defs`.
- Live dry-run: 44/44.

**#1109 details**
- Button «⬇ تصدير الوارد والمنصرف PDF» (`data-mv-export="iopdf"`).
- `exportIOPdf` renders with html2canvas 1.4.1 + jsPDF 2.5.1, loaded from cdnjs with pinned versions.
- `pdfLayout` adds spacer rows so a page never breaks through a row.
- Every page has a footer «صفحة x من y».
- If the libraries fail to load, it falls back to print.

**#1111 details**
- Where: الحسابات ← الأطباء ← «اصرف» ← new field «المبلغ اللي هيتصرف دلوقتي».
- Migration `20261205200000_doctor_partial_payout` (md5 `6c6c04c4…`) adds 4 functions:
  - `clinic_finance.payout_cash(shift)` = `cash_limit(shift)` minus the NET of pending cash doctor payouts on that shift.
  - `public.clinic_finance_doctor_payout_cash`: read-only.
  - `public.clinic_finance_doctor_payout_partial`.
  - `public.clinic_finance_doctor_payout_receipt`: read-only.
- How the amount is spread:
  - Finance invoices are paid whole only.
  - Reception invoices are paid by date. The invoice where the money runs out is cut (`desk_payout_rx`).
  - The rest stays payable through `rx_dues` / `desk_payable`.
- Cash check: NET ≤ the available cash. It runs before `check_shift`.
- After that, `clinic_finance_doctor_command('payout')` applies its existing rules: role `create`, the payable-now cap, tax, own open shift, and the reference.
- Maker-checker:
  - The person who creates a payout can never review it.
  - `payout_review` is for the financial manager. GM/SA review only when there is no active FM (mig `20261108260000`).
- The full amount still goes through the unchanged `financePayoutInvoices` path.
- «🖨 إيصال الصرف» prints on `swnw-print`.
- Live dry-run `tests/doctor-partial-payout-live-rollback.sql`: v1 and v2 stopped because of fixture bugs. v3 PASSED 19/19.
- Status: applied (COMMIT 18:43Z), merged as 2f7b2a97, and released live as 87400260 at 18:57Z.

## 2. Zamzam — branches (#1097)
**Model:** it reuses what is already live and adds no parallel table.
- Branches live in `public.inventory_branches`:
  - Hadayek (default) `00000000-0000-4000-8000-000000000002`
  - «زمزم» `b0000000-0000-4000-8000-000000000002`
  - «إدارة المجموعة» `b0000000-0000-4000-8000-000000000003`
  - Kazan mall is untouched and has no finance setup. Owner: «سيبك من كازان دلوقتي».
- `public.branch_settings`:
  - Columns: `kind`, `license_label`, `doc_prefix`, `is_default`, `sort`.
  - Rows exist for Hadayek (no prefix), Zamzam (ZM) and Group (GR). **Adding a branch to finance = one row.**
  - It is read through the private view `clinic_finance.branch_list`.
- Helpers: `default_branch_id`, `sees_all_branches` (SA/GM), `my_branch_ids`, `can_see_branch`, `active_branch_id`, `write_branch_id`.
  - `admin_branches`: an admin with no row belongs to Hadayek.
  - `admin_active_branch` holds the owner/GM's choice in the selector.
- RPCs: `branches_context`, `set_active_branch`, `branches_admin` (`set_admin_branches` / `move_register`), `clinic_finance_branch_report`, `clinic_finance_interbranch`.

**`branch_id` on money tables**
- `branch_id` is NOT NULL on registers, shifts, entries, lines, invoices, payments, requests and treasury_transfers. Existing rows were backfilled to Hadayek.
- The trigger `aa_stamp_branch` stamps the branch; the client never sends it.
  - A payment must match the branch of the shift's register («الفاتورة تخص فرع تاني»).
  - A transfer stays inside one branch.
  - The branch is immutable after insert (except `move_register` on an unused register).
- `treasury_one_main` is now unique **per branch**.

**Numbering**
- `public.branch_doc_no`: Hadayek keeps the old INV/RC numbering. Zamzam gets `ZM-INV-YYYY-NNNNNN`.
- **It is not wired into the reception triggers yet.**

**Inter-branch account 1180**
- A request, then approval by another person who can see both branches.
- On approval: one entry with 4 lines, and the company total is 0.
- 1111 and 1180 are not allowed as the from or to account.

**UI**
- `assets/js/branch-selector.js` (still in the shared folder): a bar above «الخزينة والدورة المالية».
- The `swnw-print.js` facts band appears only when `org_company.cr_number` is filled in.
- Help article: `branches-selector`.

**Not done yet (needed before any Zamzam staff get finance access)**
1. The finance read RPCs (snapshot, treasury lists, statements, overview, reports, tax_report…) are **not filtered by branch**. They show everything, and today everything is Hadayek.
2. The reception triggers don't call `branch_doc_no`, and there is no live Zamzam reception workspace. The reception code assumes one live workspace in about 71 `mode='live'` places, plus `unique(owner_id,mode)`.
3. No request/approve screen for the inter-branch account.
4. No screen for assigning staff to branches (the `set_admin_branches` RPC exists).

**Company data**
- Our papers use «شركة دار النقاهة الطبية», tax number 758-688-423 (confirmed by the owner).
- **The commercial register (CR) number is missing.** `org_company.cr_number` and `tax_card_number` are empty on live. The main chat is getting it from the owner.
- Licence numbers are empty on live.
- 588-656-917 / 481552839 belong to Zamzam company and are for the lease contract only, never `org_company`.
- The Zamzam letterhead and stamp will come from the owner.

**Tests:** `branches-foundation-sql.cjs`, `branch-selector-dom.cjs`, `branches-foundation-live-rollback.sql`. The rollback refuses once non-Hadayek data exists.

**Docs:** `docs/hospital-zamzam/step1-branches/`, plus the vision v4 §16.

## 3. Doctor contracts (from «مصدر الحجز»)
**Owner's rates**
- The platform share comes from the consultation only.
- Psychiatry: 60% for a centre consultation, 70% for the doctor's own patient.
- Other specialties: 50% / 60%.
- The «doctor's own patient» increase applies to the consultation only.
- Physiotherapy: 40% for services and sessions, 50% for the consultation.
- Dental: 30% for services.
- Dental and physiotherapy get **no** «doctor's own patient» increase.

**Pending owner decision on the dental consultation:** the dental consultation contract at 50% is active on contract 0001394. The owner then said «the doctor takes 30% only» but hasn't decided yet. If he decides 30%, raise an end or revise request for contracts 0001394.

**#1093 (applied live 2026-12-04 03:09Z)**
- Lina's records were merged: `20261204130000_merge_lina_records.sql`, with a backup in `clinic_reception.merge_lina_20261204`.
  - EMP-000010 stays.
  - EMP-000057 is inactive, not deleted.
- The script `scripts/sql/doctor-contracts-owner-2026-12-04.sql` is idempotent.
- Two more scripts:
  - `doctor-contracts-own-patient-report.sql` (read-only)
  - `…-revise.sql`
- Final state:
  - Lina's 60% requests were rejected.
  - The test doctor contract and Lina's duplicate contracts were closed (14:36Z).

**Maker-checker**
- Every contract, revise or end is a request through the RPC from the maker's account:
  - `clinic_finance_doctor_command` with `contract` / `contract_revise`
  - `clinic_finance_doctor_contract_end` with `request`
- A second account approves it (`contract_review`).
- There is no withdraw action: a pending request is approved or rejected.
- Dates:
  - `contract_revise` takes effect from tomorrow only.
  - A new contract may start on a past date.
  - An end date is today or later.
- A contract on a specific service beats the department contract (`doctor_contract_for_service`).

**Traps**
- The «خدمات الكشف» department holds consultations from every specialty, so classifying «نفسي» by department is wrong for consultations (e.g. contract 0001380).
- An end request on a contract that has a pending revise fails with an error.

## 4. Known traps
**`clinic_finance.shift_assignment_guard`** (`20261019001000_treasury_shift_handover.sql`)
- You can't insert directly into `clinic_finance.shifts` / `registers` in a test:
  - An unconfigured register gives «استكمل ربط خزينة التحصيل أولًا».
  - The main register is for the FM or the authorised management only (`main_custodian()`).
  - A collection register belongs to its assigned person.
  - `register_guard` needs an asset account, an assignee and a parent main register.
- **Use an existing open shift.** To get «no cash», reserve it with a pending fixture `doctor_payouts` row inside the transaction (see `tests/doctor-partial-payout-live-rollback.sql`).
- The same guard also blocks changing a shift's status while it has a pending handover, and closing a collection register whose balance is not zero.

**Temp-table grants in live tests**
- Calls made under `set local role authenticated` can't read temp tables created as `postgres`.
  - Either `grant select on <temp> to authenticated` (it rolls back with the transaction),
  - or, better, read the values into plpgsql locals **before** `pg_temp.pp_as()`.
- Always `reset role` after each call, inside `exception` too.
- Error «permission denied for table td_people»: read `money_scope()` into a variable, then `reset role` before the update.

**A refusal check must assert the real cause**
- `sqlstate = '42501'` for role checks (`require_access`), or the exact message.
- Never count any exception as a pass.
- `check_shift(p_own default true)`: a cash payout needs the requester's own open shift.

**Cash payout references**
- The «مرجع السداد» field prefills «نقدي-DD-MM-YYYY», so every cash payout of the day gets the same reference. The second approval hit a duplicate key.
- Fix #1113 (`20261204235500_cash_payout_reference_not_unique.sql`, applied live 18:42Z) recreates `doctor_paid_reference` and `finance_doctor_bank_reference` with `and method <> 'cash'`.
- Bank and InstaPay references are still unique and share one namespace.
- Uniqueness only bites at **approval**.
- The rollback fails while duplicate approved cash references exist.
- Test: `cash-payout-reference-sql.cjs`.
- Main chat 7 confirmed on live: both indexes are there, and 10 cash payouts were approved in one day. The PR is in its merge queue (no migration re-run).

**Two doctor payout paths: don't mix them**
- The reception desk path (mig `20261127140000`) allows a lower gross with a note, but keeps the `desk_payout_rx` lines at full fee.
- #1111 cuts the line itself.

**Doctor dues flow**
- `clinic_finance_doctor_dues` gives each invoice a `dues_status`: payable / requested / paid_out / waiting_*.
- Reception lines come from `desk_rx_fees` / `rx_dues` (journal 2120 by `provider.doctor_key`). `left_fee` = fee − pending/approved `desk_payout_rx`.
- Finance invoices come from `doctor_accruals` + `doctor_payout_invoices`, linked whole.

**No automatic salary deduction**, whatever the cash difference or the doctor's negative balance.

**Help conflicts**
- The old chats used to bump the version on every conflict. **That is wrong after 2026-12-04:** take `main`'s line for `?v=` and `"version"` (rule 2).
- Resolve conflicts in the article text by hand, then run `python3 scripts/build-dashboard-help.py` if field files changed.

**PDF in contracts (unverified)**
- The html2pdf.js 0.10.1 bundle does not expose `window.html2canvas` / `window.jspdf`.
- `assets/js/contracts/contracting-partnership-pdf.js` checks exactly those globals, so its fast path probably always falls back. Worth a check.

**Old Playwright tests** that use `chromium.launch({args})` must run with `executablePath:'/opt/pw-browsers/chromium'`.

## 5. «مصروفات ومطالبات» — ads, cards and claims (reference `docs/EXPENSES-CLAIMS.md`, help 424)
- Permissions: financial_manager and super_admin only.
- **#1042 merged and live:**
  - migration `20261201150000_finance_expenses_claims.sql` (md5 `35ee6b7d…`)
  - the cron `20261201150100`, reading the vault secret `swnw_ec_sync_cron_v1`, schedule `'7 * * * *'`
  - edge function `ec-sync`

**Source**
- One Google Sheet, `1iWLoprZNt-F2GTEhpTs6JiOYV5mq7YfIbN7ugAfx_ik`.
- Read every hour through the existing ads-expenses Apps Script bridge (same secrets, no new secret).
- The new `doPost` writes waits in `ec_sheet_outbox` until the new bridge version is deployed.
- Raw rows go to `clinic_finance.ec_source_rows`.
  - `row_key` has no card digits.
  - `match_key` = date|amount|CODE.

**Owner's decisions on cards**
- Card 4650 is a centre expense from account 0102010304 «الفيزا».
- The other cards are Mohamed's money: the expense posts with credit 3312.
  - The sheet balance must equal 55,441.11 (verified).
- Accounts:
  - ads: 05050801
  - subscriptions: 050502 (created live)
  - Uber: 05051001
- An unknown vendor shows «محتاج تصنيف».
- `ec_expense_ok` refuses posting to a non-expense or archived account.
- **Posting starts 2026-12-06.** The opening 3312 balance is a note for the accountant only, not an entry.
- «سدّد لمحمد» goes through `pay_partner` → `pay_partner_review`. Posting is request → review (`post_request` / `post_review`).

**Company claims review**
- It uses the existing platform review and settlement path (2112/5233).
- Matching is by name + doctor + day, with the «first visit» rule.
- «سدّد المستحق» works on green rows only; the others are marked «محل اعتراض».
- There is a claims Excel and the tab «تفاصيل المطالبات».
- Commands inside `public.clinic_finance_expenses_claims`: `claim_audit`, `claim_confirm`, `claim_unconfirm`, `claim_pay_request`, `claim_pay_review`.
- The marketing «الإعلانات» tab is not touched.

**Not merged and not dry-run on live yet (stacked)**
- **#1044** «إضافة سحبة من رسالة»:
  - head `db1bcfb7`
  - its base is still the merged `claude/ads-claims-20261201` → **change the base to main before merging**
  - Haiku 5.5 reads the message
  - the original image goes to the private bucket `ec-message-originals` and is deleted after 180 days
  - dry-run `finance-expenses-messages-live-rollback.sql`
- **#1046** Gmail:
  - head `23f9bbab`, base #1044
  - read-only, two mailboxes
  - **needs `GOOGLE_OAUTH_CLIENT_ID/SECRET`, owner approval first**
  - dry-run `finance-expenses-gmail-live-rollback.sql`
- **#1048** daily report:
  - head `6d35a82f`, base #1046
  - 9 am Cairo time, for the owner + SA
  - `ec_inbox_merge` wraps `personal_home_inbox`; the original is in `clinic_finance.home_inbox_before_ec_report`
  - dry-run `finance-expenses-daily-report-live-rollback.sql`
- **Update 2026-12-04:** all three are rebuilt on main.
  - Each branch got one merge commit. The tree is main + only that PR's own diff (#1042 was squash-merged, so a normal merge conflicted on every file).
  - #1044's base is now main.
  - Heads: #1044 `1ab6a14c`, #1046 `0ba93479`, #1048 `13669d69`.
  - Migration md5s: messages `c8a4e887…`, gmail `9c695ffa…`, daily report `21b33283…`.
  - The heads were sent to main chat 7 for the live dry-runs.
  - Still waiting: the dry-run results and the first `ec-sync` run report.
- After #1048, `public.personal_home_inbox()` is a wrapper around `clinic_finance.home_inbox_before_ec_report()`. Any change to the home inbox goes to the saved function.

**Tests:** `expenses-claims-dom.cjs`, `ec-sync-normalize.cjs`, `ec-message-edge.cjs`, `ec-gmail-edge.cjs`, `ec-daily-report-edge.cjs`. `digital-team-server.cjs` sometimes fails, unrelated to us.

## 6. «فصل الأرقام المالية» (money separation)
**Merged**
- #1043: inventory cost locked.
- #1045: `money_scope()` returns `all` / `reception` / `none`, plus counts only in leads; help `money-separation`.
- #1055: a CI step.
- #1059: treasury statement details, and «تحصيلات غير نقدية» kept out of the balance. Mig `20261201230000` is live.
- #1056: full Excel for the treasury statement and the general ledger.
- #1076: «طلب صرف من الدرج» opens from any screen.
- #1077: review of the «درجي» buttons (`tests/drawer-every-tile-ui.cjs`, 20 buttons as reception).

**Open (rebuilt on main 2026-12-04; new migration numbers in the table below)**
- **#1049** PR2: the reception tab without amounts. dry-run `money-scope-reception-live-rollback.sql`.
- **#1050** PR2b: base #1049 (move it to main after #1049 merges). It removes doctor and platform shares from reception. Its dry-run needs PR2 first.
- **#1051** PR3: ads spend and cost for money roles only.
- **#1053** PR4: the contracts manager sees rates only, plus flags for inventory, HR and price lists.
  - It wraps the functions and saves the originals in `public.money_scope_contracts_saved`.
  - RPC `contracting_hub_rows`.
- Live check by main chat 7 (2026-12-04 19:07Z): **only PR1 is live.**
- Rebuilt on main on 2026-12-04 (merge commits). Each migration got a new version to avoid collisions:

  | PR | Head | New migration | Was |
  |---|---|---|---|
  | #1049 PR2 | `7fabe966` | `20261205210000_money_scope_reception` | 20261201150000 |
  | #1050 PR2b | `d4c1fa04` | `20261205220500_money_scope_reception_shares` | 20261201160000 |
  | #1051 PR3 | `b4c96aa6` | `20261205220000_money_scope_ads` | 20261201170000 |
  | #1053 PR4 | `7545e80b` | `20261205230000_money_scope_contracts_flags` | 20261201180000 |

  - Waiting for main chat 7's live dry-runs.
  - PR2b's dry-run needs PR2 first.
- **⚠ After they are applied, every wrapped function keeps its real body in a saved copy:**
  - `clinic_reception.snapshot_before_money_scope`
  - `clinic_reception.invoice_print_before_money_scope`
  - `clinic_finance.doctor_payout_before_money_scope`
  - `clinic_finance.day_movements_before_money_scope`
  - `ads_*_before_money_scope`
  - `contract_entity_financial_rows_before_money_scope`
  - `contracting_create_settlement_before_money_scope`
  - `public.money_scope_contracts_saved`

  Any future change goes to the saved copy. A `create or replace` on the public name drops the money hiding.
- **Open owner question:** `clinic_reception_owed` (12-03) and `clinic_reception_arrival` (12-04) return amounts to customer service with view access, and they are not wrapped. Customer service follows «الباقي يتأجل». Should they see the amount?

## 7. Open items and pending owner decisions
1. ~~#1111~~ done (PASS 19/19, live 18:57Z).
2. #1113 is in main chat 7's merge queue.
3. Dental consultation 50% or 30% (contract 0001394): owner decision.
4. The company CR number + licence numbers + Zamzam letterhead and stamp: from the owner.
5. Zamzam before finance access: the four items in §2.
6. «مصروفات ومطالبات»: the dry-runs of #1044/#1046/#1048, the Google OAuth secrets (owner approval), deploying the new bridge, and the first `ec-sync` run.
7. Money separation: the state of #1049/#1050/#1051/#1053 on live, then update them.
8. #911 (shift count and close follow the blind-count setting): waiting. Blind counting is postponed in the trial period.
9. #995 (Sehha One 200/200/50) and #382 (10% referral commission for the external lab and radiology): drafts waiting for the owner.
10. Check the contracts PDF fast path (§4).

## 8. The owner's standing finance decisions (summary; the source is `docs/OWNER-DECISIONS.md`)
**Before money moves**
- **Review and edit before money moves.** Every collection or payout shows all its details and is editable through the same paths and the same approval. No edit skips an approval or raises a computed amount.
- **Doctor payout:** reception may drop a case or ask a lower amount with a written reason. **Drawer request:** if less than the approved amount is paid out, the rest is cancelled.
- **Employee debt:** approved by the financial manager or the owner, not the requester.

**Rates and discounts**
- Platforms take 25% of the consultation only. «فيزيتا شامل» = a 40% patient discount.
- Any discount, platform share or commission comes off first, and the rest is split.
- The platform review discount goes to 4122.

**Who sees what**
- Reception sees the doctor's share and its own shift's money only.
- Cost and purchase price are for money roles only and are never sent from the server to any other role.

**Day and counting**
- Blind counting is postponed in the trial period.
- The business day closes at 4 am, and the hour can be changed in settings.
- The clean start day is **6 December 2026**.

**Treasuries**
- **One main treasury per branch** (2026-12-04, Zamzam step 1).
- Its custody is handed over by counting each note denomination (owner / GM / SA), with a «سجل العهدة».
- The owner's collection treasury has limits that he sets himself.
- Cash differences are settled through a request plus review, with **no automatic salary deduction**.

**Collection**
- Payment before or after the service.
- Collection at arrival, with a mandatory reason for «هيدفع بعدين».
- «حصّل» collects all of a visit's invoices on one receipt.

**Printing and numbers**
- Invoices and receipts print with `swnw-print.js` on the official paper, with no centre name in the title (rule 7).
- Numbers are always 0-9 (rule 8).

## 9. Tests
- Everything: `npm test`. Fast: `node scripts/run-fast-tests.mjs`. Syntax: `node scripts/check-js-syntax.mjs`.
- Each section of `docs/CLINIC-CASH-CONTROL.md` names its own tests.

**Whole cycle**
- `clinic-finance-sql.cjs`, `clinic-finance-ui.cjs`, `clinic-finance-end-to-end.cjs`, `clinic-finance-navigation.cjs`, `clinic-finance-controls-sql.cjs`
- Live: `clinic-finance-live-rollback.sql`, `clinic-finance-expanded-live-rollback.sql`

**«الوارد والمنصرف»**
- `finance-shift-movements-dom.cjs`, `finance-shift-movements-sql.cjs`, `movements-io-print-dom.cjs`, `movements-excel-payer-dom.cjs`, `movements-io-pdf-dom.cjs`, `movement-payer-name-sql.cjs`, `movement-people-department-sql.cjs`, `treasury-statement-summary-dom.cjs`
- Live: `movement-payer-name-live-rollback.sql`, `movement-people-department-live-rollback.sql`

**Doctor dues and payouts**
- `clinic-doctor-finance.cjs`, `doctor-partial-payout-sql.cjs`, `doctor-partial-payout-dom.cjs` (it evaluates the real `modal()` to click ✕), `doctor-payout-invoices-*`, `doctor-dues-reception-sql.cjs`, `doctor-statement-*`, `doctor-accounts-*`, `cash-payout-reference-sql.cjs`
- Live: `doctor-partial-payout-live-rollback.sql`

**Doctor contracts:** `doctor-contracts-*`, `doctor-contract-end-*`, `doctor-fixed-fee-*`, `doctor-grade-*`

**Branches:** `branches-foundation-sql.cjs`, `branch-selector-dom.cjs`, `branches-foundation-live-rollback.sql`

**Cash differences and counts:** `cash-case-settlement-*`, `cash-case-settle-cap-*`, `main-treasury-count-*`, `day-movements-*`, `drawer-every-tile-ui.cjs`

**Statements and claims:** `account-statements-*`, `entity-claims-*`, `entity-service-claims-*`, `expenses-claims-dom.cjs`, `ec-*.cjs`, `finance-expenses-*-live-rollback.sql`

## 10. Live dry-run status (2026-12-04 ~19:47Z, main chat 7; every run rolled back)
| PR | Head | Result |
|---|---|---|
| #1044 messages | `271b59bf` | all steps t |
| #1046 gmail | `a6c6e36d` | all steps t |
| #1048 daily report | `3d221845` | all steps t; inbox kept |
| #1049 money PR2 | `16418cef` | re-run queued (customer-service fixture added) |
| #1050 money PR2b | `653f423b` | 20/20 |
| #1051 money ads | `b4c96aa6` | 129/129 |
| #1053 money contracts | `797f96b0` | 45/45 |

- **Don't push to these heads.** Any new commit restarts the approval.
- Waiting for the owner's apply words.
- The Haiku edge functions and the Google OAuth secrets need separate approval.

**Live-test fixture lessons**
- **`guard_admin_changes()` refuses any role change unless `is_super()`.** To borrow a role inside the transaction, set `request.jwt.claim.sub` and `request.jwt.claims` to the first active primary super admin for that one update, then clear them. Never touch `session_replication_role`.
- **Live has no accountant or customer-service login without a finance or reception role.** Tests must borrow one inside the transaction, not report false.
- **`delete from storage.buckets` is refused** (`storage.protect_delete`). Rollbacks leave the empty bucket; the Storage API removes it.
