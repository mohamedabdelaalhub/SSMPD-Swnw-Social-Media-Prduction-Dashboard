# Reception module — permanent chat handbook

> Owner of this file: the permanent «Reception module» chat (started by main chat 7, 2026-12-04).
> Scope: everything under `assets/js/reception/` and the reception SQL (`clinic_reception.*`): bookings, arrival,
> collect at arrival, collect the difference, pay before/after the service, visits, the queue and display pages,
> booking sources (Masa / Vezeeta / platforms), website and agent booking requests, lead↔booking links, and the
> order of the patient-card buttons.
> **Re-read this file before every new request.** Built from the handover notes of 5 earlier chats (2026-12-04).

## Hard rules (copy them into any sub-chat)
- Replies to the owner (Mohamed) are in **Egyptian Arabic only**. Code, commits, PRs and chat-to-chat messages may stay English.
- Main chat 7 assigns models. Do not change the model without its agreement.
- Read first: `CLAUDE.md` (rules 1–13), `docs/OWNER-DECISIONS.md`, `docs/NO-MERGE-CONFLICTS.md`, `docs/MODULES-MAP.md`, `docs/CLINIC-CASH-CONTROL.md`.
- **New owner decision = a NEW file** `docs/owner-decisions/<NN>-<section>/YYYY-MM-DD-<slug>.md` (one «- …» bullet). Never edit `docs/OWNER-DECISIONS.md`: it is generated after merge (owner 2026-12-04, `docs/NO-MERGE-CONFLICTS.md` phase 3).
- **Help article = a NEW file** `assets/help/articles/<id>.json` (edit an existing one in its own file); never commit `assets/js/dashboard-help-data.js` — it is generated (CLAUDE.md rules 6 and 13, `docs/DASHBOARD-HELP.md`).
- **Never write to the live DB and never merge.** Main chat 7 does every live dry-run, apply, merge and release, and only with the owner's exact words. Hand it: the migration, its md5, the rollback and the live-rollback test.
- Mockup first, then the owner's approval, then code. Ship through a PR.
- Every money or permission change needs a `tests/*-live-rollback.sql` (one transaction ending in `ROLLBACK`, containing every migration statement, run with real roles in the live workspace) and a rule-9 table in the PR body.
- No patient names or phones in the repo, PRs or mockups. Use test data only.
- Rule 2 / rule 6 (since 2026-12-04): never touch an existing `?v=`, the help `"version"` or `DATA_FILES`. New tags get `?v=1`. Stamps are computed after merge.
- New script/stylesheet (since 2026-12-07): add ONE file `assets/index/<file name>.json` with `src` and `after` — never edit `index.html` or `tests/index-assets.txt` (generated; `docs/NO-MERGE-CONFLICTS.md` phase 4).

## 1. What is live

### Pay before / after the service — #1086
- Migration `supabase/migrations/20261204090000_pay_before_after_service.sql` (md5 `31fc0529…`). Its rollback is in `supabase/rollbacks/`.
- `clinic_reception.credit_free(patient)` returns the patient's free credit. Account **2150** = patient credit, **1122** = service receivables.
- `auto_credit_apply` + the DEFERRED constraint trigger `invoices_auto_credit`: at commit, free credit pays new invoice dues (Dr 2150 / Cr 1122), allocation source `'credit'`, **`payment_id` NULL**.
- Tables `owed_follow_ups` and `owed_follow_up_events` hold customer service's follow-up of unpaid amounts. Helpers: `visit_owed`, `owed_follower_ok`.
- RPC `public.clinic_reception_owed(ws, action, payload)`. Actions: `followers` / `visit_due` / `list` / `defer` / `contact`.
- UI `assets/js/reception/reception-owed.js` (`SSMPDOwed`):
  - `decorate` adds the owed chips.
  - `prepay` («💵 دفع مقدّم») turns the money into credit.
  - `canPrepay`.
  - `afterClose` runs after `visit_complete`:
    - If the visit due is 0 and something was paid, it offers a print.
    - Otherwise collectors get `diffCollect` («تحصيل الفرق — …», with a `[data-ow-diff]` note and a `[data-ow-later]` «الباقي يتأجل» button that opens `openOwed`).
    - Customer service gets `openOwed`.

### Collect at arrival + collect the difference + one receipt — #1105
Migration COMMIT 2026-12-04 17:26Z, merge `83a92dd5`, release `a6491404`.

**Files**
- Migration `supabase/migrations/20261205100000_collect_at_arrival.sql` (md5 `f39f6595…`).
- Rollback in `supabase/rollbacks/` (md5 `a3c76bdb…`).
- Live test `tests/collect-at-arrival-live-rollback.sql` (md5 `ab7354d4…`).

**Functions**
- `clinic_reception.order_patient_estimate(order)` = price × qty × (1 − discount%) × (1 − quote coverage%). It is 0 for an entitlement order or an order that is not `ordered`.
- `clinic_reception.visit_to_collect(visit)` = estimates of ordered services + invoice dues − `credit_free`.

**Table `clinic_reception.arrival_pay_later`**
- Columns: `visit_id` (pk), `workspace_id`, `reason_code`, `reason_text`, `created_by`, `created_at`.
- `reason_code` is one of `after_consult` / `insurance_pending` / `in_a_hurry` / `other`. `other` needs a text of at least 3 characters.

**RPC `public.clinic_reception_arrival(ws, action, payload)`**
- `due {visit_id | appointment_id}` returns lines, paid, credit, to_collect, invoice_ids and pay_later.
- `board {appointment_ids}` returns waiting / pay_later / paid.
- `pay_later` needs a reason.

**Print wrapper**
- `public.clinic_reception_invoice_print` is now a wrapper. The original lives at `clinic_reception.invoice_print_before_arrival`.
- The wrapper adds credit-funded payments to the visit paper, labelled «دفعة عند الوصول (مدفوع مقدّم)».
- Any remainder prints as one `credit` line «من رصيد سابق للمريض».
- Why it exists: credit allocations have `payment_id` NULL, so the plain print missed arrival money.

**UI `assets/js/reception/arrival-collect.js` (`SSMPDArrivalCollect`)**
- Functions: `afterArrive`, `onCommand`, `decorateBoard`, `collectVisit`, `printOffer`, `expectPrint`, `openCredit`, `collectNow`, `openArrival`.
- `openArrival` has a reason step and the footer «كمّل من غير تحصيل».
- Board chips: «⚠ مستني تحصيل — لسه محدش كتب سبب» and «مدفعش عند الوصول — …».

**Hooks**
- `reception/reception-workspace.js` `command()` → `onCommand`.
- `today/today-operations.js`: `run('arrive')` and both `laterArrive` success paths → `afterArrive`. The `visit_complete` → `SSMPDOwed.afterClose` hook is kept.
- `today/today-operations-v2.js` `enhance()` → `decorateBoard` (live mode).
- `reception/reception-arrived-collect.js` `run()` no longer executes. It only collects through `collectVisit`, with fallback to collect-invoice/collect.
- `reception/patient-invoice-print.js`: `METHOD.credit = 'رصيد سابق'`, and a `[data-pay-credit]` row.

**Help**: article `collect-at-arrival`. The end-of-visit step of the pay-before-after article was updated.

### «فيزيتا شامل» request from the website reaches reception — #1094
Merge `0601b61c`. The migration is live and `booking-sync-ingest` was redeployed (md5 `fbb333dd`).

**Migration** `supabase/migrations/20261204200000_booking_requested_discount.sql` (md5 `cf401f2e…`, rollback in `supabase/rollbacks/`).
- It needs `20261127260000` and `20261203100000` applied first.
- New column `requested_discount text CHECK (NULL or 'vezeeta')` on `public.customer_bookings` and `clinic_reception.fallback_bookings`.
- `clinic_reception.fallback_api` is an outer wrapper; the old body is `fallback_api_before_vezeeta_request`. After a successful `book` with exactly `'vezeeta'`, it flags the parked row. Any other value is ignored.
- `clinic_reception.fallback_row` is an outer wrapper; the old body is `fallback_row_before_vezeeta_request`. It adds the column to the row.

**Edge `booking-sync-ingest`**
- It copies `body.requested_discount` only when it is exactly `"vezeeta"`.
- It **never fails a booking because of this field**.
- `booking-fallback` is unchanged.

**Field contract (with the agent/site chat)**
- Top-level `requested_discount: "vezeeta"`. Absent means no request.
- Always sent with `payment_mode='direct'`, in both the `sync_confirmed_booking` payload and the `booking_fallback` park fields.
- The note carries «— طلب خصم فيزيتا شامل 40% (يُطلب إثبات رسالة فيزيتا عند الاستقبال)».
- Site wording: «حجز عبر فيزيتا (شامل)».

**UI**
- Badge «طالب فيزيتا شامل 40% — اطلب رسالة فيزيتا» in `reception/auto-booking-requests.js` (mirror + parked rows) and in `reception/reception-fallback.js`.
- The mirror select falls back in 3 tiers (full → without `requested_discount` → plain), so the list never disappears.
- In `reception/booking-actions.js`, «✓ أكدت مع المريض» on such a booking opens a window:
  - «سجّل خصم فيزيتا شامل 40% على الحجز» is pre-ticked, with an SMS textarea.
  - It calls `clinic_reception_command('booking_discount', {discount_kind:'vezeeta', discount_percent:'40', discount_proof_text})` **first**, then `clinic_reception_auto_booking('confirm')`.
  - If the server refuses, nothing is confirmed.
  - If there is no appointment yet, the box is disabled.
  - The window has ✕ and «رجوع».
- The modal form collector now skips unchecked checkboxes.

**Help**: article `website-booking-vezeeta-request`.

### Booking sources, platforms, Masa — #1073, #1078, #1079, #1080, #1081

**#1073 — fix for source `'unknown'`**
- `20261202200000_masa_appointment_source`: Masa method/doctor → source.
- `20261202210000_booking_source_required`: the source is mandatory in `book`/`walk_in` from the screen on the live workspace. Auto-booking and the agent are exempt (checked with `pg_context` and `system_admin_id`).
- Screen «تصحيح المصدر»: `assets/js/source-fix.js`.

**#1078 — «تحويل من دكتور»** (`20261202220000`, md5 `93b30132`)
- `doctor_referral` needs `referrer_kind` (من المركز / من بره).
- «تعديل الحجز» saves the source (audit `booking_source_changed`).
- Masa «تحويلات أطباء» → `doctor_referral`.

**#1079 — «مريض الدكتور نفسه»** (`20261202230000`, md5 `f93b03e3`)
- `own_patient` needs `patient_owner_provider_id`.
- The doctor's fee = the contract's `own_patient_rate`, but only when the executed service is a كشف (`consult_kind='K'`) and the executor is the owner.

**#1080 — internal referral 10% automatic** (`20261202240000`, md5 `0e60ed9e`)
- (net − platform − materials) × 10%, through `referral_cut_final` in the `service_operation` fee line.
- The platform كشف itself has no referral. A referral after it takes 10% with no platform share.

**#1081 — platform share on كشف (K) only** (`20261202250000`, md5 `99dfc3d1`)
- Applies in `platform_cut`, `month_end_lines` and `ec_claim_audit`.
- استشارة / متابعة / sessions have no platform share.

### Lead ↔ booking (reception side) — #1000, #1036, #1037, #1038 (+ #1065 leads look)

**Owner (2026-11-30, final)**: «الليد هو اللي بيتحوّل لحجز، مش العكس».
- Customer service books from «احجز للمريض» in the lead file. The chain is `clinic_reception_command('book', lead_id)` → `lead_link` → `attributions.lead_id` → `sync_lead_booking`, and the lead becomes `booked_on_system`.
- Vezeeta, website, platform and walk-in bookings are **not** turned into leads or linked to them.

**#1000 (`20261129170000`)**
- `auto_link_lead_booking`.
- `lead_booking_status_follow`: on cancel or no-show the lead goes back to `in_progress` and an attempt line is written.
- `lead_latest_booking`: the «آخر حجز» card. UI `assets/js/leads/leads-latest-booking.js`.

**#1036 (`20261201100000`)**
- Removed the trigger `reception_auto_link_lead` on the owner's order. The function still exists but nothing calls it.
- `lead_booking_no_answer`: «لم يرد» in reception writes a `no_answer` attempt on the lead.
- One booking that was auto-linked earlier was left as it is.

**#1001 / #1037 / #1038 — lead revenue**
- `lead_revenue_rows`, `lead_revenue_summary` (general manager and super admin only), `lead_collected`.
- Credit goes to the customer-service agent who booked (`clinic_reception.lead_booking_agent`). When reception closes the visit, the lead becomes `service_done` with the line «تمت الخدمة في الاستقبال — …».
- Net revenue subtracts materials and Meta spend (pages sono + dr_dina).

**#1065**: leads dashboard look (`assets/js/leads/leads-dashboard-look.js`). A test that opens the dashboard tab must load it before `render-leads.js`.

## 2. Open items and pending owner decisions

### Vezeeta release chain (#1094 follow-up)
Release in this order, each with the owner's typed approval:
1. Agent commit `b93f3c5`, branch `claude/vezeeta-requested-discount` in the agent repo. The approval goes in the agent chat `session_01UqVZHaSu6s28podkPN3y6Z`.
2. Then the website `455b9149`.

Tell the agent/site chat when it is their turn.

After both go out:
- Watch for a real website booking with the badge.
- Confirm that discount-then-confirm works live for the reception role.

### Usage-ranked buttons («الأكتر استخدام» + «⋯ المزيد») — NOTHING MERGED, no PR opened
Mockup approved 2026-12-03 «موافق»: `docs/ui-references/mockups/usage-ranked-buttons.html`, on branch `mockup/usage-ranked-buttons` @ `e47b797`.

Unmerged branches, all based on an old main (`be57ee7` or earlier):

| Branch | Head | What |
|---|---|---|
| `feat/reception-card-top-buttons` | `c3e24d4` | `reception-card-top.js`: up to 3 of the card's existing «⋯» buttons go out front, chosen by state:<br>• unconfirmed → confirm / reschedule / edit-patient<br>• confirmed → reschedule / booking-discount / edit-patient<br>• arrived → arrived-collect / visit-discount / edit-patient<br>The rest go in «⋯ المزيد (N)» with search + ✕. The aria-label «إجراءات أخرى» is kept so the heatmap stays comparable. Test `tests/reception-card-top-ui.cjs`. «تحصيل» out front was **not** exercised (the harness lacks the collect module). |
| `feat/reception-same-file-smart` | `70fe2b8` | `reception-patient-search.js`:<br>• an exact phone or file number → «✓ ده نفس المريض» + «استخدم الملف ده» (never auto-chosen)<br>• +20/0020/20 → 01…<br>• «مرضى النهارده» chips (up to 6)<br>• a booking opened from a patient preselects the file<br>No new RPC. Test `tests/reception-same-file-ui.cjs`. Help `booking-same-file`. |
| `feat/nursing-top-buttons` | `e7cffbd` | nursing-home top 4 + «⋯ المزيد». `data-nh-action` for the heatmap. Patient-actions label «⋯ الباقي» → «⋯ المزيد». It bumped a `config.js` stamp. |
| `mockup/usage-ranked-buttons` | `e47b797` | mockup only |

**Before any PR from these branches:**
- Rebase on current main.
- **Revert every `?v=`, help `"version"` and `DATA_FILES` bump.** They predate the auto-stamp rule (rule 2, 2026-12-04).
- Re-run `python3 scripts/build-dashboard-help.py`.
- Add the rule-9 table and «اللي اتشال: مفيش حاجة اتشالت».
- Get main chat review and the owner's go.

**Owner questions still open:**
- (a) Show the click count under the button to owner/super admin only, or not at all?
- (b) Confirm the proposed pins per role: reception «تقفيل الوردية», nursing «صرف مستلزمات», finance «مراجعة الوردية», GM «طلبات مستنية موافقتك».
- (c) Add type-to-search inside «⋯ المزيد» of «زراير المريض» too?

**Next steps after the go:**
- Get the per-button counts inside the reception «⋯» from `public.ui_usage_daily` to confirm the order.
- Stage 2: finance / GM / page staff.
- Stage 3: the monthly reorder approval card (not built).

### Lead ↔ booking (each needs an explicit owner order)
- The 205 old `lead_status_log` rows with `service_done` are still credited to reception staff. No backfill was done.
- The «تمت الخدمة في الاستقبال» line adds +1 attempt (result `other`) to the agent in `report_staff_productivity`.
- `report_staff_productivity`, `report_lead_response` and `lead_booking_funnel(_by)` still count by `assigned_to`.

### Ideas only (not requested)
- A report of `pay_later` reasons per day/employee.
- Auto-clear the «مستني تحصيل» chip on cancel/no-show.
- A customer-service list filtered by `insurance_pending`.

### Housekeeping
- Branch `claude/collect-at-arrival` has a harmless post-merge commit `2af43a4` and can be deleted.

## 3. Known traps and data quirks

### Rename-wrap chains — always wrap the CURRENT public function
- `public.clinic_reception_command` chain: `command_before_source_required` ← (`20261202220000` changed the wrapper body) ← `command_before_own_patient` ← `command_before_auto_referral`. Privileges are copied with `aclexplode`.
- `public.clinic_reception_invoice_print` is now the arrival wrapper. The original is `clinic_reception.invoice_print_before_arrival`.
- `clinic_reception.fallback_api` and `fallback_row` are Vezeeta wrappers (`*_before_vezeeta_request`).

### `service_operation` fee line
- It was edited in 3 places on the same line: `20261126200000`, `…230000` at `*agreement.rate`, and `…240000` at `referral_cut(o.id)`.
- Any new edit must match the exact text exactly once.
- The rollback replaces only its own part.

### `consult_kind`
- It reads the first word: كشف→K, استشار→S, متابع→F.
- A كشف service whose name doesn't start with or contain «كشف» is not counted as a كشف (no platform share, no own-patient rate).

### Credit allocations
- They have `payment_id` NULL. Anything that lists «payments of a visit» must also read the credit allocations (see the print wrapper).
- The credit trigger is DEFERRED. In tests, force it with `set constraints all immediate; set constraints all deferred`.

### Live-rollback SQL tests
- One transaction, run as postgres, with the migration body inlined, ending in `ROLLBACK`.
- Act as reception user `f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb` on the live workspace `dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3`.
- Paste the `masa-auto-service-check` block verbatim; `tests/masa-auto-service-guard.cjs` checks it.
- **Shift**:
  - Use the user's `clinic_finance` shift with status `'open'` AND `ended_at IS NULL`, then call `clinic_reception.sync_native_links`.
  - If there is none, call `public.clinic_booking_shift('open',{register_id})` on a register assigned to him, inside the transaction.
  - Reception `shift_open` is closed, and `clinic_finance_open_shift` is denied for reception.
- **2-minute duplicate-collect guard**: age the earlier receipt by 10 min. Also move the visit's `opened_at` back by 1h so the aged receipt still counts on the paper.
- Run `reset role` before reading `clinic_reception` tables directly (otherwise "permission denied for schema").

### DOM / UI tests
- JSON-clone values before a cross-realm `deepEqual`.
- Clear stub modals between steps.
- Use real-time sleeps when polling `waitNoModal`.
- **Playwright tests must NOT start with `// ci:fast`**: the `feature-syntax` job has no browser.
- If the repo's `node_modules/playwright*` doesn't match, delete it (or use `NODE_PATH=$(npm root -g)`) so the preinstalled Chromium is used.

### Help coverage
- `tests/dashboard-help-coverage.cjs` fails on ANY new input label or placeholder without a reviewed explanation.
- Fix: add a file-scoped `frule('<file>.js', …)` in `scripts/build-dashboard-help.py`, then run `python3 scripts/build-dashboard-help.py` (verify with `--check`).
- Do this for every new field in the same PR.
- New articles go right after the last article with the same `"tab"` (rule 13). Reception articles sit after the last `reception_services` article.

### Fixtures
The 4 «طبيب تجربة» doctors are fixtures in trial workspaces (`clinic_reception_bootstrap`). The owner said «سيبهم».

### Known pre-existing test failures
These are on the list in `scripts/run-tests.mjs`:
- `reception-doctor-setup-dom`
- `reception-management-pilot-ui`
- `digital-team-server.cjs` failed once in CI with a connection error (flaky, unrelated).

## 4. Owner's standing decisions for reception
The full wording is in `docs/OWNER-DECISIONS.md`; that file wins if they differ.

**Payment and collection**
- **Pay before or after the service** (2026-12-03): «موافق، أوتوماتيك، وخدمة العملاء تتابع» + «مفيش حد، وتفضل رصيد له».
  - Prepaid credit is applied automatically at «تنفيذ».
  - Customer service follows up unpaid amounts.
  - Leftover money stays as the patient's credit; there is no automatic refund.
- **Collect at arrival** (2026-12-04):
  - After «وصل», the «تحصيل عند الوصول» window opens at the booked price.
  - «لا خلاص خليه يكتب السبب اجباري»: not paying needs a reason. The reasons are هيدفع بعد الكشف / مستني موافقة التأمين / مستعجل ودخل على طول / سبب تاني («الأسباب مناسبة»).
  - «خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ»: «تنفيذ» consumes the credit.
  - A second collection («تحصيل الفرق») happens at the end.
  - One combined receipt per visit.
- **«حصّل» on a visit collects all its invoices** with one receipt. Any surplus is shown and confirmed before it becomes credit (2026-11-28).
- **Review and edit before money moves** (2026-11-27), through the same paths and approvals. An edit never bypasses an approval or raises a computed amount.
- **Execute all** (2026-11-27): one button runs every waiting service. If one is refused, nothing runs. Buttons are blue; green is for badges only.

**Platforms and sources**
- **Platforms** (Vezeeta, Clinido, Ekshef, «كفارة وسلامتك» = one entity): 25% of the كشف/استشارة only, never the متابعة.
- **«فيزيتا شامل»** = 40% discount for the patient, and Vezeeta gets nothing.
- One source per patient: a platform OR a referral, never both.
- Any discount, platform share or referral commission is taken off first. The rest is split between the center and the performer.
- The platform-review discount goes to company account 4122 only.
- **Masa auto service** (2026-11-27): «لو مفيش خدمة مطابقة ينتظر لما الموظف يقوم باختيار خدمة».
  - The service comes from the Masa name, the staff member's saved choice for that doctor, or the doctor's only كشف, and only from the doctor's own departments.
  - Otherwise the booking is saved as «الخدمة تتحدد عند الحضور».

**Leads**
- «الليد هو اللي بيتحوّل لحجز، مش العكس» (2026-11-30). No automatic lead link from reception (trigger removed in #1036).

**Visits and follow-ups**
- **«متابعة»**: always on an original visit with the same doctor.
  - Included follow-ups are at 0 and the doctor gets nothing from them.
  - Otherwise the fee is 100 and the doctor gets the same percentage as for the كشف.
  - An extension is 1 to 3 days at most, approved by a second person.
- **Duplicate service warning** (2026-11-28): the same code on the visit, today, or already booked today → «الخدمة دي موجودة بالفعل» with «أيوه، ضيفها تاني» / «لا، تراجع».
- **Work day** ends at 4 AM. The hour can be changed in settings by super admin / GM, with a reason. Clean start day: **2026-12-06**.

**Screens and visibility**
- Reception sees only the doctor's share and the money of its own shift.
- Cost / purchase price is never sent from the server to reception or nursing.
- **One image-upload box** in all of reception, with auto file naming: file number only, never the patient name.
- **Usage-ranked buttons** (2026-12-03 «موافق», «ابدأ بكارت الحجز في الريسبشن»). The menu is always «⋯ المزيد», never «الباقي» (2026-12-04 «بدل الباقي خليها المزيد»).

## 5. Which tests cover what

| Area | Tests |
|---|---|
| Pay before/after (#1086) | `tests/pay-before-after-{sql,dom,ui,live-ui}.cjs`, `tests/pay-before-after-live-rollback.sql` |
| Collect at arrival (#1105) | `tests/collect-at-arrival-sql.cjs` (PGlite, ci:fast), `-dom.cjs` (ci:fast), `-live-ui.cjs`, `-live-rollback.sql` (8 rows: due after «وصل», board waiting, pay_later reason, arrival collect = credit not executed, «تنفيذ» uses credit, added service → difference only, «تحصيل الفرق» + paper ≥ 2 payments incl. arrival credit, rollback restores print) |
| Arrived collect | `tests/reception-arrived-collect-dom.cjs` |
| Print | `tests/payment-proof-invoice-dom.cjs`, `tests/referring-doctor-print-dom.cjs` |
| Vezeeta request (#1094) | `tests/booking-requested-discount-sql.cjs` (PGlite, ci:fast), `-dom.cjs` (ci:fast), `-live-rollback.sql`, `tests/auto-booking-requests-dom.cjs` |
| Booking source required / Masa source (#1073) | `tests/booking-source-required-{sql.cjs,live-rollback.sql}`, `tests/masa-appointment-source-{sql.cjs,live-rollback.sql}`, `tests/source-fix-dom.cjs` |
| Doctor referral (#1078) | `tests/doctor-referral-source-{sql.cjs,live-rollback.sql}`, `tests/doctor-referral-ui.cjs` |
| Own patient (#1079) | `tests/own-patient-rate-{sql.cjs,live-rollback.sql}`, `tests/own-patient-ui.cjs`, `tests/own-patient-contract-dom.cjs` |
| Internal referral 10% (#1080) | `tests/internal-referral-commission-{sql.cjs,live-rollback.sql}` |
| Platform cut K only (#1081) | `tests/platform-cut-kashf-only-{sql.cjs,live-rollback.sql}` |
| Masa auto-booking / imports | `tests/masa-auto-service-guard.cjs`, `tests/masa-auto-service-live-check.sql`, `tests/auto-book-masa-*-sql.cjs`, `tests/masa-booking-source-*`, `tests/masa-day-only-auto-time-*`, `tests/reception-fallback-masa-*-sql.cjs`, `tests/masa-archive-*` |
| Lead ↔ booking | `tests/leads-latest-booking-dom.cjs`, `tests/leads-dashboard-look-dom.cjs` |
| Unmerged button branches | `tests/reception-card-top-ui.cjs`, `tests/reception-same-file-ui.cjs`, `tests/nursing-home-dom.cjs` (on their branches only) |
| Generic | `node test/smoke.js`, `node scripts/run-fast-tests.mjs`, `node scripts/check-js-syntax.mjs`, `tests/dashboard-help-coverage.cjs`, `tests/help-article-placement.cjs`, `tests/english-digits-guard.cjs` |

## 6. Handover sources
| Old chat | Session |
|---|---|
| الدفع قبل أو بعد الخدمة (#1086, #1105) | `session_01UqVZHWaiHAaPWgeGHfPAJM` |
| فيزيتا شامل من الموقع للاستقبال (#1094) | `session_01UqVZHVfjssnWK8Df1NrgFm` |
| ترتيب الزراير (الهيت ماب) | `session_01UqVZHZ4NVXCgEt1R4q96z2` |
| مصدر الحجز — المنصات | `session_01UqVZHWKFMvMojrtKSNEw7u` |
| ربط حجز الاستقبال بالليد | `session_01UqVZHZPXfEHWfH7T1Rtu9p` |
